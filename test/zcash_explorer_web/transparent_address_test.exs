defmodule ZcashExplorerWeb.TransparentAddressTest do
  @moduledoc """
  The transparent address page (the Address board), its CSV and the scan
  behind them, against the production node's recorded answers for a small
  address: 7 transactions, 0.00890319 received, 0.00122246 left in one output.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorer.Addresses.History
  alias ZcashExplorerWeb.StubNode

  @addr "t1Z4xDJeCLG7yf5NWhV6kZeij1nmzNkG4UC"
  @fixture Path.expand("../fixtures/address/#{@addr}.json", __DIR__)
           |> File.read!()
           |> Jason.decode!()
  @tip @fixture["tip"]
  @utxo "b820d3c06b180acab4567e8b4ecb7160c9199bcfdb40c59f3f1968dd5116404c"
  @zcg "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG"
  @subsidy Path.expand("../fixtures/block/getblocksubsidy_3674502.json", __DIR__)
           |> File.read!()
           |> Jason.decode!()

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  # The address's transactions, and the outputs its inputs spend.
  defp txs do
    own = MapSet.new(@fixture["txids"])

    @fixture["txs"] ++
      for {id, vout} <- @fixture["funding"], id not in own, do: %{"txid" => id, "vout" => vout}
  end

  defp serve(tip \\ @tip, blocks \\ []) do
    Cachex.put(:app_cache, "metrics", %{"blocks" => tip})
    StubNode.serve(txs(), blocks, nil, "No such transaction", nil, %{@addr => @fixture})
  end

  defp rpcs(method) do
    receive do
      {:rpc, ^method, params} -> [params | rpcs(method)]
    after
      0 -> []
    end
  end

  defp text(html),
    do: html |> String.replace(~r/<[^>]+>/, " ") |> String.replace(~r/\s+/, " ")

  # A funding-stream address as the node saw it before NU8: one coinbase
  # output per block for the last `n` blocks.
  defp serve_busy(n) do
    tip = 3_674_520
    Cachex.put(:app_cache, "metrics", %{"blocks" => tip})
    Cachex.put(:app_cache, "subsidy", {tip, @subsidy})

    txs =
      for h <- (tip - n + 1)..tip do
        %{
          "txid" => String.pad_leading(Integer.to_string(h, 16), 64, "0") |> String.downcase(),
          "height" => h,
          "confirmations" => tip - h + 1,
          "time" => 1_797_000_000 + h,
          "vin" => [%{"coinbase" => "00", "sequence" => 0}],
          "vout" => [
            %{"n" => 1, "valueZat" => 4_166_666, "scriptPubKey" => %{"addresses" => [@zcg]}}
          ]
        }
      end

    StubNode.serve(txs, [], nil, "No such transaction", nil, %{
      @zcg => %{
        "balance" => %{"balance" => n * 4_166_666, "received" => n * 4_166_666},
        "txids" => Enum.map(txs, & &1["txid"]),
        "utxos" => []
      }
    })
  end

  describe "the scan (History)" do
    defp node_stub do
      heights = Map.new(@fixture["txs"], &{&1["txid"], &1["height"]})
      by_id = Map.new(@fixture["txs"], &{&1["txid"], &1})

      [
        txids: fn @addr, start, stop ->
          {:ok, for(id <- @fixture["txids"], heights[id] in start..stop, do: id)}
        end,
        tx: &{:ok, by_id[&1]},
        outputs: &@fixture["funding"][&1]
      ]
    end

    test "on a small real address, the net amounts over all pages add up to the balance" do
      rows =
        Stream.unfold(@tip + 1, fn
          nil ->
            nil

          before ->
            {:ok, rows, next} = History.page(@addr, before, 3, node_stub())
            {rows, next}
        end)
        |> Enum.flat_map(& &1)

      assert Enum.map(rows, & &1["txid"]) == Enum.reverse(@fixture["txids"])
      assert Enum.sum(Enum.map(rows, & &1["delta_zat"])) == @fixture["balance"]["balance"]
      assert @fixture["balance"]["balance"] == 122_246
    end

    test "walk/4 counts every transaction of an address that fits under the limit" do
      assert {:ok, ids, true} = History.walk(@addr, @tip + 1, 1_000, node_stub())
      assert ids == Enum.reverse(@fixture["txids"])
    end

    test "walk/4 stops once it holds more than the limit, and says it is not the whole history" do
      txids = fn _addr, start, stop -> {:ok, Enum.map(start..stop, &"t#{&1}")} end
      assert {:ok, ids, false} = History.walk("t1A", 10_001, 1_000, txids: txids)
      assert length(ids) == 3_000
      assert hd(ids) == "t10000"
    end

    test "a page takes a walk already made instead of asking again" do
      {:ok, _ids, true} = walk = History.walk(@addr, @tip + 1, 1_000, node_stub())
      never = fn _addr, _start, _stop -> flunk("asked the node again") end
      opts = Keyword.merge(node_stub(), txids: never, walk: walk)

      assert {:ok, rows, nil} = History.page(@addr, @tip + 1, 50, opts)
      assert length(rows) == 7
    end

    test "newer/5 finds where the page above a cursor starts" do
      # Above #3,665,249 there are two transactions: at #3,665,252 and #3,685,619.
      assert History.newer(@addr, 3_665_250, 1, @tip, node_stub()) == 3_665_253
      # Two or fewer above: that page is the first page.
      assert History.newer(@addr, 3_665_250, 2, @tip, node_stub()) == nil
      assert History.newer(@addr, 3_685_620, 2, @tip, node_stub()) == nil
    end
  end

  describe "GET /address/:t-address" do
    test "the figures, the transactions and the unspent outputs, as the board draws them", %{
      conn: conn
    } do
      serve()
      conn = get(conn, "/address/" <> @addr)
      html = html_response(conn, 200)

      # A v2 page without a session, kept for 15 s.
      assert html =~ ~s(<body class="zx">)
      refute html =~ "legacy.css"
      refute html =~ "csrf-token"
      refute html =~ "<img"
      refute html =~ ~r{<button[^>]*>(?:(?!</button>).)*<a }s
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []

      assert html =~ "<title>Transparent address t1Z4xDJ…kG4UC · Zcash Explorer</title>"
      assert html =~ "<h1>Transparent address</h1>"
      assert html =~ ~s(data-copy="#{@addr}")
      assert html =~ ~s(aria-label="QR code for this transparent address")

      # Balance · Received · Sent · Transactions, from getaddressbalance.
      page = text(html)
      assert page =~ "Balance 0.00122246 ZEC"
      assert page =~ "Received 0.00890319 ZEC"
      assert page =~ ~r/Sent .*0\.00768073 ZEC/
      assert page =~ ~r/Transactions 7 /
      # Not a funding-stream address.
      refute html =~ "Protocol-defined recipient"

      # Txid · Block · Time (UTC) · Kind · Amount · Status, newest first.
      for col <- ["Txid", "Block", "Time (UTC)", "Kind", "Amount", "Status"],
          do: assert(html =~ ~r{<th scope="col"[^>]*>#{Regex.escape(col)}</th>})

      [_, body] = Regex.run(~r{<tbody id="ad-txs">(.*?)</tbody>}s, html)
      rows = String.split(body, "<tr") |> tl()
      assert length(rows) == 7

      assert hd(rows) =~ ~s(<a class="mono" href="/transactions/#{@utxo}">b820 d3c0 … 404c</a>)
      assert hd(rows) =~ ~s(<a href="/blocks/3685619">#3,685,619</a>)
      assert hd(rows) =~ "Final"
      # Every row is past the reorg window: no dashed line.
      refute body =~ ~s(class="fin")

      # The signed nets are the page's and add up to the balance.
      nets =
        for [_, sign, zec] <- Regex.scan(~r{<td class="r num">\s*([+−])([\d.]+)}u, body) do
          zat = zec |> String.replace(".", "") |> String.to_integer()
          if sign == "+", do: zat, else: -zat
        end

      assert length(nets) == 7
      assert Enum.sum(nets) == 122_246
      assert Enum.any?(nets, &(&1 < 0))

      # One page holds it all: no older page, and this is the newest.
      refute html =~ "?before="
      assert html =~ ~s(href="/address/#{@addr}/txs.csv")

      # Unspent outputs: the one left, spendable, and the total is the balance.
      [_, utxos] = Regex.run(~r{<section[^>]*aria-labelledby="utxo-h">(.*?)</section>}s, html)
      assert utxos =~ ~s(href="/transactions/#{@utxo}")
      assert text(utxos) =~ "b820 d3c0 … 404c :0"
      assert text(utxos) =~ "Spendable"
      refute utxos =~ "Spendable at"
      assert text(utxos) =~ ~r/Total 0\.00122246/

      # One getaddressbalance, one getaddressutxos; the walk reached genesis
      # in at most 12 windows, asked once.
      assert length(rpcs("getaddressbalance")) == 1
      assert length(rpcs("getaddressutxos")) == 1

      # The walk's windows, plus one for the address's own txids (the net needs no strangers' inputs).
      assert length(rpcs("getaddresstxids")) <= 13
    end

    test "the unspent total equals the balance when the list is whole" do
      assert Enum.sum(Enum.map(@fixture["utxos"], & &1["satoshis"])) ==
               @fixture["balance"]["balance"]
    end

    test "a coinbase output inside 100 blocks says when it can be spent", %{conn: conn} do
      block = %{"height" => 3_685_619, "hash" => String.duplicate("0", 64), "tx" => [@utxo]}
      serve(3_685_629, [block])
      html = html_response(get(conn, "/address/" <> @addr), 200)
      assert text(html) =~ "Spendable at #3,685,719"
      assert_received {:rpc, "getblock", ["3685619", 1]}
    end

    test "a recent output that is not a coinbase is spendable", %{conn: conn} do
      block = %{
        "height" => 3_685_619,
        "hash" => String.duplicate("0", 64),
        "tx" => [String.duplicate("c", 64), @utxo]
      }

      serve(3_685_629, [block])
      html = html_response(get(conn, "/address/" <> @addr), 200)
      refute html =~ "Spendable at"
      assert text(html) =~ "Spendable"
    end

    test "a second request inside 15 s asks the node nothing", %{conn: conn} do
      serve()
      assert html_response(get(conn, "/address/" <> @addr), 200)
      for method <- ~w(getaddressbalance getaddresstxids getaddressutxos), do: rpcs(method)
      rpcs("getrawtransaction")

      assert html_response(get(build_conn(), "/address/" <> @addr), 200)
      refute_received {:rpc, _method, _params}
    end

    test "?before= pages back, with Newer and Older; old ?s=&e= links map to it", %{conn: conn} do
      serve()
      html = html_response(get(conn, "/address/#{@addr}?before=3665250"), 200)
      [_, body] = Regex.run(~r{<tbody id="ad-txs">(.*?)</tbody>}s, html)
      assert length(String.split(body, "<tr")) - 1 == 5
      assert body =~ ~s(<a href="/blocks/3665249">)
      refute body =~ ~s(<a href="/blocks/3665252">)
      # Two newer transactions fit one page: Newer is the first page.
      assert html =~ ~s(<a class="btn btn-secondary" href="/address/#{@addr}">)

      assert get_resp_header(
               get(build_conn(), "/address/#{@addr}?before=3665250"),
               "cache-control"
             ) ==
               ["public, max-age=15"]

      old = html_response(get(build_conn(), "/address/#{@addr}?s=3665230&e=3665249"), 200)
      [_, old_body] = Regex.run(~r{<tbody id="ad-txs">(.*?)</tbody>}s, old)
      assert old_body == body
    end

    test "a busy funding-stream address: its stream, a capped count, no unspent list", %{
      conn: conn
    } do
      serve_busy(1_500)
      conn = get(conn, "/address/" <> @zcg)
      html = html_response(conn, 200)
      page = text(html)

      # Named from getblocksubsidy at the tip, never from a list in the code.
      assert html =~ ~s(<span class="tag">Protocol-defined recipient</span>)
      assert page =~ "Zcash Community Grants"
      assert html =~ ~s(<a href="https://zips.z.cash/zip-1015">ZIP&nbsp;1015</a>)
      assert page =~ "Paid each block 0.04166666 ZEC"

      assert page =~ "Transactions Over 1,000"
      [_, body] = Regex.run(~r{<tbody id="ad-txs">(.*?)</tbody>}s, html)
      assert length(String.split(body, "<tr")) - 1 == 25
      assert body =~ "Coinbase"
      assert body =~ "+0.04166666"
      # The dashed finality line sits under the last row a reorg can still
      # move: here the last of the page, as on the block list.
      assert length(Regex.scan(~r/<tr class="fin">/, body)) == 1
      assert body =~ "Confirmed 25 of 100"
      assert html =~ ~s(href="/address/#{@zcg}?before=3674496")
      assert html =~ ~s(href="/address/#{@zcg}/txs.csv")

      # Too many transactions to list its outputs: the node is not asked.
      [_, utxos] = Regex.run(~r{<section[^>]*aria-labelledby="utxo-h">(.*?)</section>}s, html)
      assert text(utxos) =~ "Not available"
      assert rpcs("getaddressutxos") == []
      # Two windows (1,000 and 2,000 blocks) and the boundary block.
      assert length(rpcs("getaddresstxids")) == 3
      assert length(rpcs("getrawtransaction")) == 25
    end

    test "a page that crosses the reorg window draws the finality line", %{conn: conn} do
      serve_busy(1_500)
      html = html_response(get(conn, "/address/#{@zcg}?before=3674431"), 200)
      [_, body] = Regex.run(~r{<tbody id="ad-txs">(.*?)</tbody>}s, html)
      # #3,674,430 has 91 confirmations; #3,674,421 has 100, the first Final.
      assert length(Regex.scan(~r/<tr class="fin">/, body)) == 1
      assert body =~ "Final"
      assert html =~ ~s(href="/address/#{@zcg}?before=3674406")
      assert html =~ ~s(href="/address/#{@zcg}?before=3674456")

      # 25 rows above the second page: its Newer is the first page.
      html = html_response(get(build_conn(), "/address/#{@zcg}?before=3674496"), 200)
      assert html =~ ~s(<a class="btn btn-secondary" href="/address/#{@zcg}">)
    end

    test "an address never used shows zeros and says so", %{conn: conn} do
      Cachex.put(:app_cache, "metrics", %{"blocks" => @tip})

      StubNode.serve([], [], nil, "No such transaction", nil, %{
        @zcg => %{"balance" => %{"balance" => 0, "received" => 0}, "txids" => [], "utxos" => []}
      })

      html = html_response(get(conn, "/address/" <> @zcg), 200)
      assert text(html) =~ "Transactions 0 "
      assert html =~ "No transactions."
      assert html =~ "No unspent outputs."
    end
  end

  describe "errors" do
    test "a node that does not answer is a 503, never cached", %{conn: conn} do
      Cachex.put(:app_cache, "metrics", %{"blocks" => @tip})

      for path <- ["/address/" <> @addr, "/ua/" <> StubNode.ua(), "/address/#{@addr}/txs.csv"] do
        conn = get(conn, path)
        assert conn.status == 503, path
        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end

      assert html_response(get(conn, "/address/" <> @addr), 503) =~ "<h1>Not available</h1>"
    end

    test "an address the node rejects is a 404, never cached", %{conn: conn} do
      Cachex.put(:app_cache, "metrics", %{"blocks" => @tip})
      bad = String.replace_suffix(@addr, "C", "D")

      StubNode.serve([], [], nil, "No such transaction", nil, %{
        bad => "parse error: invalid Bech32 encoding"
      })

      for path <- ["/address/" <> bad, "/address/#{bad}/txs.csv"] do
        conn = get(conn, path)
        assert conn.status == 404, path
        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end
    end

    test "a string that is no address is a 404 with no node call", %{conn: conn} do
      StubNode.serve([])

      for path <- ["/address/hello", "/address/uhello", "/address/hello/txs.csv"] do
        conn = get(conn, path)
        assert conn.status == 404, path
        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end

      refute_received {:rpc, _method, _params}
    end
  end

  describe "GET /address/:addr/txs.csv" do
    test "the rows with a status column; a first page is kept 15 s", %{conn: conn} do
      serve()
      conn = get(conn, "/address/#{@addr}/txs.csv")
      assert [type] = get_resp_header(conn, "content-type")
      assert type =~ "text/csv"

      assert get_resp_header(conn, "content-disposition") ==
               [~s(attachment; filename="zcash-address-#{@addr}.csv")]

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []

      [head | rows] = String.split(response(conn, 200), "\r\n", trim: true)
      assert head == "Txid,Block,Time (UTC),Kind,Amount (ZEC),Status"
      assert length(rows) == 7

      assert hd(rows) =~
               ~r/^#{@utxo},3685619,2026-12-\d\dT\d\d:\d\d:\d\dZ,[A-Za-z ]+,-?0\.\d{8},Final$/

      nets =
        for row <- rows do
          [_, _, _, _, amount, _] = String.split(row, ",")
          amount |> String.replace(".", "") |> String.to_integer()
        end

      assert Enum.sum(nets) == 122_246
    end

    test "a cursor page whose rows are all final is kept for a day", %{conn: conn} do
      serve()
      conn = get(conn, "/address/#{@addr}/txs.csv?before=3665250")
      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      assert length(String.split(response(conn, 200), "\r\n", trim: true)) == 6
    end

    test "at most 1,000 rows", %{conn: conn} do
      serve_busy(1_100)
      body = response(get(conn, "/address/#{@zcg}/txs.csv"), 200)
      assert length(String.split(body, "\r\n", trim: true)) == 1_001
      assert body =~ ",Coinbase,0.04166666,Confirmed\r\n"
      assert body =~ ",Coinbase,0.04166666,Final\r\n"
    end
  end

  describe "load shedding" do
    test "with every slot taken a page answers 503 at once; slots free when their processes end",
         %{conn: conn} do
      serve()
      parent = self()

      holders =
        for _ <- 1..4 do
          spawn(fn ->
            {:ok, _} = Registry.register(ZcashExplorer.Busy, :history, nil)
            send(parent, :holding)
            receive do: (:go -> :ok)
          end)
        end

      for _ <- holders, do: assert_receive(:holding)
      assert html_response(get(conn, "/address/" <> @addr), 503)

      for pid <- holders, do: send(pid, :go)
      Process.sleep(50)
      assert html_response(get(build_conn(), "/address/" <> @addr), 200)
    end

    test "four at once on an idle host, two on a busy or unreadable one" do
      alias ZcashExplorerWeb.AddressController

      assert Enum.map(["0.26", "7.99", "8.00", "23.09", "unknown"], &AddressController.busy_max/1) ==
               [4, 4, 2, 2, 2]
    end
  end
end
