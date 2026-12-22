defmodule ZcashExplorerWeb.ApiV1Test do
  @moduledoc """
  API v1 on the node's recorded answers: every endpoint's shape, status and
  cache lifetime, the rule that no object carries a confirmation count, and
  the docs (the /api page, openapi.json, llms.txt) against the router.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorer.Mempool.MempoolWarmer
  alias ZcashExplorer.Transactions.Summary
  alias ZcashExplorerWeb.StubNode

  @fixtures Path.expand("../fixtures", __DIR__)
  @addr "t1Z4xDJeCLG7yf5NWhV6kZeij1nmzNkG4UC"
  @zcg "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG"
  @zs "zs1das2v8wedfwnkugaufv7zfzlnmmjwl4dq0grhx5whuy2l2efz4janalwpkrwv9kxfy9yjxdfgfy"
  @dfed "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"
  @transparent "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d"
  @mempool_tx "016f3a1d42427edaba530f796f74160f9f06160c28ec5a2e7324ce647d8d5f28"
  @statuses ~w(pending confirmed final replaced)
  @day ["public, max-age=86400"]
  @recent ["public, max-age=15"]
  @no_store ["no-store"]

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  defp fixture(path), do: Path.join(@fixtures, path <> ".json") |> File.read!() |> Jason.decode!()
  defp cache(conn), do: get_resp_header(conn, "cache-control")

  defp ok(path) do
    conn = get(build_conn(), path)
    {json_response(conn, 200), conn}
  end

  # --- what each endpoint reads -------------------------------------------

  # The small address of the address page's tests: 7 transactions, one
  # unspent output, every one final at the recorded tip.
  defp serve_address do
    a = fixture("address/#{@addr}")
    own = MapSet.new(a["txids"])
    funding = for {id, vout} <- a["funding"], id not in own, do: %{"txid" => id, "vout" => vout}
    Cachex.put(:app_cache, "metrics", %{"blocks" => a["tip"]})
    StubNode.serve(a["txs"] ++ funding, [], nil, "No such transaction", nil, %{@addr => a})
    a
  end

  # A funding-stream address: one coinbase output in each of the last `n` blocks.
  defp serve_busy(n) do
    tip = 3_674_520
    Cachex.put(:app_cache, "metrics", %{"blocks" => tip})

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

  defp tx(name), do: fixture("tx/#{name}")

  defp funding(tx) do
    for %{"txid" => id} <- tx["vin"], do: Map.put(tx("funding_#{id}"), "txid", id)
  end

  # Block #3,674,502 (10 transactions, fees 121,900 zats) with `n` confirmations.
  defp serve_block(n) do
    block = fixture("block/getblock_3674502") |> Map.put("confirmations", n)
    Cachex.put(:app_cache, "metrics", %{"blocks" => block["height"] + n - 1})
    StubNode.serve([tx(hd(block["tx"]))], [block], fixture("block/getblocksubsidy_3674502"))
    block
  end

  defp warm_mempool do
    entries =
      MempoolWarmer.entries(fixture("mempool/getrawmempool_true"), [], fn id ->
        {:ok, fixture("mempool/#{id}")}
      end)

    Cachex.put(:app_cache, "raw_mempool", entries)
    entries
  end

  defp warm_chain do
    chain = fixture("chain/getblockchaininfo_3688552")
    Cachex.put(:app_cache, "metrics", chain)
    Cachex.put(:app_cache, "recent_blocks", [%{"height" => 3_688_552, "time" => 1_797_566_900}])

    for {_id, %{"activationheight" => h}} <- chain["upgrades"],
        do: Cachex.put(:app_cache, "upgrade_time:#{h}", 1_500_000_000 + h)

    chain
  end

  # --- address -------------------------------------------------------------

  describe "GET /api/v1/address/:addr" do
    test "balance, received and sent in zats, for 15 s, to any site" do
      a = serve_address()
      {json, conn} = ok("/api/v1/address/#{@addr}")

      assert json == %{
               "address" => @addr,
               "balance_zat" => 122_246,
               "received_zat" => 890_319,
               "sent_zat" => 890_319 - 122_246
             }

      assert json["balance_zat"] == a["balance"]["balance"]
      assert cache(conn) == @recent
      assert get_resp_header(conn, "access-control-allow-origin") == ["*"]
      assert get_resp_header(conn, "set-cookie") == []
    end

    test "a shielded address, a string that is none and a key are 400s; nothing reaches the node" do
      StubNode.serve([])

      for path <- ["", "/txs", "/utxos"] do
        conn = get(build_conn(), "/api/v1/address/#{@zs}#{path}")
        assert %{"error" => "shielded_address"} = json_response(conn, 400)
        assert cache(conn) == @no_store

        assert %{"error" => "invalid_address"} =
                 json_response(get(build_conn(), "/api/v1/address/hello#{path}"), 400)

        key = "zxviews1qvvx7cqdqyqqpqqte7292el2875kw2fgvnkmlmrufyszlcy8xgstwarnumqye3tr3d9rr3y"
        conn = get(build_conn(), "/api/v1/address/#{key}#{path}")
        assert %{"error" => "invalid_address"} = json_response(conn, 400)
        refute conn.resp_body =~ "zxviews"
      end

      refute_received {:rpc, _method, _params}
    end

    test "an address the node rejects is a 400, a node that is down a 503" do
      Cachex.put(:app_cache, "metrics", %{"blocks" => 3_688_646})
      bad = "t1Z4xDJeCLG7yf5NWhV6kZeij1nmzNkG4UD"
      StubNode.serve([], [], nil, "x", nil, %{bad => "Invalid address: bad checksum"})

      for path <- ["", "/txs", "/utxos"] do
        conn = get(build_conn(), "/api/v1/address/#{bad}#{path}")
        assert %{"error" => "invalid_address"} = json_response(conn, 400), path
        assert cache(conn) == @no_store

        # an address this node was not told about: "not in this test's node"
        conn = get(build_conn(), "/api/v1/address/#{@addr}#{path}")
        assert %{"error" => "unavailable"} = json_response(conn, 503), path
        assert cache(conn) == @no_store
      end
    end
  end

  describe "GET /api/v1/address/:addr/txs" do
    test "the first page: newest first, each row with height, status, kind and net amount" do
      a = serve_address()
      {json, conn} = ok("/api/v1/address/#{@addr}/txs?limit=3")

      assert %{"address" => @addr, "txs" => rows, "next_before" => next} = json
      assert length(rows) == 3
      assert Enum.map(rows, & &1["txid"]) == a["txids"] |> Enum.reverse() |> Enum.take(3)
      assert next == List.last(rows)["height"]

      for row <- rows do
        assert Map.keys(row) |> Enum.sort() ==
                 ~w(delta_zat fee_zat height kind status time txid)

        assert row["status"] == "final"
        assert is_integer(row["delta_zat"]) and is_integer(row["time"])
      end

      # every row is final, but a first page can gain a newer one
      assert cache(conn) == @recent
    end

    test "with every history slot taken, both history routes answer 503 at once" do
      serve_address()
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
      assert json_response(get(build_conn(), "/api/v1/address/#{@addr}/txs"), 503)
      assert json_response(get(build_conn(), "/api/address/#{@addr}/txs"), 503)

      for pid <- holders, do: send(pid, :go)
      Process.sleep(50)
      assert {_json, _conn} = ok("/api/v1/address/#{@addr}/txs")
    end

    test "over all pages the net amounts add up to the balance" do
      a = serve_address()

      rows =
        Stream.unfold("", fn
          nil ->
            nil

          query ->
            {json, _conn} = ok("/api/v1/address/#{@addr}/txs?limit=3#{query}")
            {json["txs"], json["next_before"] && "&before=#{json["next_before"]}"}
        end)
        |> Enum.flat_map(& &1)

      assert length(rows) == 7
      assert Enum.sum(Enum.map(rows, & &1["delta_zat"])) == a["balance"]["balance"]
    end

    test "a page a cursor selected is kept for a day only when nothing in it can change" do
      a = serve_address()
      tip = a["tip"]

      # below a final height: every row final, and no block under it can be replaced
      {json, conn} = ok("/api/v1/address/#{@addr}/txs?before=3685619")
      assert length(json["txs"]) == 6 and json["next_before"] == nil
      assert cache(conn) == @day

      # final rows, but the cursor is inside the reorg window: a replaced
      # block under it could bring this address a new transaction
      {json, conn} = ok("/api/v1/address/#{@addr}/txs?before=#{tip - 50}")
      assert length(json["txs"]) == 7
      assert cache(conn) == @recent

      # a cursor above the tip is the first page
      {_json, conn} = ok("/api/v1/address/#{@addr}/txs?before=#{tip + 500}")
      assert cache(conn) == @recent

      # an empty page is not kept either
      {json, conn} = ok("/api/v1/address/#{@addr}/txs?before=1000")
      assert json["txs"] == [] and json["next_before"] == nil
      assert cache(conn) == @recent
    end

    test "limit is capped at 50 and a bad cursor is a 400" do
      serve_busy(200)
      {json, conn} = ok("/api/v1/address/#{@zcg}/txs?limit=5000&before=#{3_674_520 - 80}")
      assert length(json["txs"]) == 50
      # 82 to 131 confirmations: a row still inside the reorg window
      assert Enum.map(json["txs"], & &1["status"]) |> Enum.uniq() == ["confirmed", "final"]
      assert cache(conn) == @recent

      {json, _conn} = ok("/api/v1/address/#{@zcg}/txs")
      assert length(json["txs"]) == 25

      for query <- ["before=abc", "before=-5", "limit=0", "limit=x"] do
        conn = get(build_conn(), "/api/v1/address/#{@zcg}/txs?#{query}")
        assert %{"error" => "invalid_parameter"} = json_response(conn, 400), query
        assert cache(conn) == @no_store
      end
    end
  end

  describe "GET /api/v1/address/:addr/utxos" do
    test "every unspent output; their total is the balance" do
      a = serve_address()
      {json, conn} = ok("/api/v1/address/#{@addr}/utxos")

      assert json == %{
               "address" => @addr,
               "count" => 1,
               "total_zat" => a["balance"]["balance"],
               "utxos" => [
                 %{
                   "txid" => "b820d3c06b180acab4567e8b4ecb7160c9199bcfdb40c59f3f1968dd5116404c",
                   "vout" => 0,
                   "value_zat" => 122_246,
                   "height" => 3_685_619,
                   "status" => "final",
                   "spendable_at" => nil
                 }
               ]
             }

      assert cache(conn) == @recent
    end

    test "an address with over 1,000 transactions gets no list, and the reason" do
      serve_busy(1_001)
      {json, conn} = ok("/api/v1/address/#{@zcg}/utxos")

      assert %{
               "address" => @zcg,
               "utxos" => nil,
               "count" => nil,
               "total_zat" => nil,
               "reason" => "over_1000_transactions"
             } = json

      assert cache(conn) == @recent
      # getaddressutxos takes no limit: it is never asked for such an address
      refute_received {:rpc, "getaddressutxos", _params}
    end
  end

  # --- transaction -----------------------------------------------------------

  describe "GET /api/v1/tx/:txid" do
    test "a final deshielding: the page's sentence, kind, pools, fee and what is hidden" do
      raw = tx(@dfed)
      StubNode.serve([raw])
      {json, conn} = ok("/api/v1/tx/#{@dfed}")

      assert json["txid"] == @dfed
      assert json["summary"] == Summary.text(raw)
      assert json["summary"] =~ "Deshielding: 70.00000000 ZEC left the Ironwood pool"
      assert json["kind"] == "deshielding"
      assert json["pools"] == ["ironwood"]
      assert json["height"] == 3_674_455
      assert json["block_hash"] == raw["blockhash"]
      assert json["time"] == raw["time"]
      assert json["status"] == "final"
      assert json["fee_zat"] == 170_000
      assert json["size"] == raw["size"]
      assert json["transparent_in"] == []

      assert [%{"n" => 0, "value_zat" => 7_000_000_000, "address" => "t1" <> _}] =
               json["transparent_out"]

      assert json["hidden_by_design"] ==
               ~w(sender notes_spent memo amounts_inside_the_pool)

      assert cache(conn) == @day
    end

    test "a transparent one: inputs with the address and value they spend, nothing hidden" do
      raw = tx(@transparent)
      StubNode.serve([raw | funding(raw)])
      {json, _conn} = ok("/api/v1/tx/#{String.upcase(@transparent)}")

      assert json["kind"] == "transparent" and json["pools"] == []
      assert json["hidden_by_design"] == []
      assert json["fee_zat"] == 20_700

      assert [%{"txid" => _, "vout" => _, "address" => "t1" <> _, "value_zat" => in_zat}] =
               json["transparent_in"]

      assert in_zat - Enum.sum(Enum.map(json["transparent_out"], & &1["value_zat"])) == 20_700
    end

    test "confirmed, pending and replaced: the status word, never a count" do
      StubNode.serve([Map.put(tx(@dfed), "confirmations", 99)])
      {json, conn} = ok("/api/v1/tx/#{@dfed}")
      assert {json["status"], json["height"]} == {"confirmed", 3_674_455}
      assert cache(conn) == @recent
      Plug.Cowboy.shutdown(StubNode)

      StubNode.serve([tx(@dfed) |> Map.drop(~w(height confirmations blockhash time blocktime))])
      {json, conn} = ok("/api/v1/tx/#{@dfed}")
      assert {json["status"], json["height"], json["block_hash"]} == {"pending", nil, nil}
      assert cache(conn) == ["public, max-age=5"]
      Plug.Cowboy.shutdown(StubNode)

      StubNode.serve([Map.merge(tx(@dfed), %{"height" => -1, "confirmations" => 0})])
      {json, conn} = ok("/api/v1/tx/#{@dfed}")
      assert {json["status"], json["height"]} == {"replaced", nil}
      assert cache(conn) == @recent
    end

    test "a coinbase names its payees in the sentence" do
      block = serve_block(19)
      {json, _conn} = ok("/api/v1/tx/#{hd(block["tx"])}")
      assert json["kind"] == "coinbase"
      assert json["fee_zat"] == nil
      assert json["summary"] =~ "Zcash Community Grants"
    end

    test "not a txid is a 400, an unknown one a 404, a silent node a 503: none kept" do
      conn = get(build_conn(), "/api/v1/tx/hello")
      assert %{"error" => "invalid_txid"} = json_response(conn, 400)
      assert cache(conn) == @no_store

      conn = get(build_conn(), "/api/v1/tx/#{@dfed}")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert cache(conn) == @no_store

      StubNode.serve([])
      conn = get(build_conn(), "/api/v1/tx/#{@dfed}")
      assert %{"error" => "not_found", "message" => _} = json_response(conn, 404)
      assert cache(conn) == @no_store
    end
  end

  # --- blocks ----------------------------------------------------------------

  describe "GET /api/v1/block/:hash_or_height" do
    test "by height: header, reward and txids, for 15 s while it can be replaced" do
      block = serve_block(19)
      {json, conn} = ok("/api/v1/block/3674502")

      assert json["height"] == 3_674_502
      assert json["hash"] == block["hash"]
      assert json["status"] == "confirmed"
      assert json["time"] == block["time"]
      assert json["size"] == block["size"]
      assert json["tx_count"] == 10
      assert json["txids"] == block["tx"]
      assert json["previous_block_hash"] == block["previousblockhash"]
      assert json["merkle_root"] == block["merkleroot"]
      assert json["difficulty"] == block["difficulty"]
      assert json["bits"] == block["bits"]

      assert %{
               "subsidy_zat" => subsidy,
               "fees_zat" => 121_900,
               "miner_fees_zat" => 48_760,
               "removed_zat" => 73_140,
               "recipients" => [%{"to" => "miner", "name" => "Miner", "value_zat" => _} | rest]
             } = json["reward"]

      assert Enum.any?(rest, &(&1["name"] == "Zcash Community Grants" and &1["address"] == @zcg))
      assert Enum.sum(for(r <- json["reward"]["recipients"], do: r["value_zat"])) == subsidy
      assert cache(conn) == @recent
      # the block is asked for once: the reward reuses it
      assert_received {:rpc, "getblock", _}
      refute_received {:rpc, "getblock", _}
    end

    test "by hash, once final: kept for a day" do
      block = serve_block(100)
      {json, conn} = ok("/api/v1/block/#{block["hash"]}")
      assert json["status"] == "final" and json["height"] == 3_674_502
      assert cache(conn) == @day
    end

    test "final, but the reward did not come: not kept for a day" do
      block = fixture("block/getblock_3674502") |> Map.put("confirmations", 500)
      # no getblocksubsidy answer in this node
      StubNode.serve([tx(hd(block["tx"]))], [block])
      {json, conn} = ok("/api/v1/block/3674502")
      assert json["reward"] == nil
      assert cache(conn) == @recent
    end

    test "a height from the tip, or anything that is no height or hash, never reaches the node" do
      StubNode.serve([])

      for id <- ["-1", "hello", "12345678901", "abcd"] do
        conn = get(build_conn(), "/api/v1/block/#{id}")
        assert %{"error" => "invalid_block"} = json_response(conn, 400), id
        assert cache(conn) == @no_store
      end

      refute_received {:rpc, _method, _params}
    end

    test "an unknown block is a 404, a silent node a 503" do
      conn = get(build_conn(), "/api/v1/block/3674502")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert cache(conn) == @no_store

      StubNode.serve([])
      conn = get(build_conn(), "/api/v1/block/99999999")
      assert %{"error" => "not_found"} = json_response(conn, 404)
      assert cache(conn) == @no_store
    end
  end

  describe "GET /api/v1/blocks" do
    test "keeps its shape: summaries newest first and the next cursor" do
      block = serve_block(19)
      {json, conn} = ok("/api/v1/blocks?before=3674503&limit=1")

      assert json == %{
               "blocks" => [
                 %{
                   "height" => 3_674_502,
                   "hash" => block["hash"],
                   "time" => block["time"],
                   "size" => block["size"],
                   "tx_count" => 10,
                   "difficulty" => block["difficulty"],
                   "status" => "confirmed"
                 }
               ],
               "next_before" => 3_674_502
             }

      assert cache(conn) == @recent
    end
  end

  # --- what the warmers keep: no node call ------------------------------------

  describe "GET /api/v1/mempool" do
    test "the waiting transactions with their kind, sentence, size and fee, for 5 s" do
      entries = warm_mempool()
      StubNode.serve([])
      {json, conn} = ok("/api/v1/mempool")

      assert json["count"] == 5 and length(json["txs"]) == 5
      assert json["bytes"] == Enum.sum(for e <- entries, do: e["info"]["size"])
      # largest first, as the page lists them
      assert Enum.map(json["txs"], & &1["size"]) ==
               Enum.sort(Enum.map(json["txs"], & &1["size"]), :desc)

      row = Enum.find(json["txs"], &(&1["txid"] == @mempool_tx))

      assert Map.keys(row) |> Enum.sort() ==
               ~w(expiry_height fee_zat kind size summary time txid)

      assert row["size"] == 9_247
      assert row["fee_zat"] == 4_800
      assert row["time"] == 1_797_567_452
      assert row["expiry_height"] == 3_688_578

      assert row["kind"] in ~w(coinbase fully_shielded pool_migration shielding deshielding mixed transparent)

      assert is_binary(row["summary"]) and row["summary"] =~ ~r/\.$/

      assert cache(conn) == ["public, max-age=5"]
      refute_received {:rpc, _method, _params}
    end

    test "a transaction the warmer has not read yet has no kind or sentence" do
      Cachex.put(:app_cache, "raw_mempool", [
        %{"txid" => @mempool_tx, "info" => %{"size" => 9_247, "fee" => 4.8e-05, "time" => 1}}
      ])

      {json, _conn} = ok("/api/v1/mempool")
      assert [%{"kind" => nil, "summary" => nil, "expiry_height" => nil}] = json["txs"]
    end

    test "an empty mempool is an empty list; a cold cache is a 503" do
      conn = get(build_conn(), "/api/v1/mempool")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert cache(conn) == @no_store

      Cachex.put(:app_cache, "raw_mempool", [])
      assert {%{"count" => 0, "bytes" => 0, "txs" => []}, _conn} = ok("/api/v1/mempool")
    end
  end

  describe "GET /api/v1/pools" do
    test "the node's pools in zats: they add up to the supply" do
      chain = warm_chain()
      StubNode.serve([])
      {json, conn} = ok("/api/v1/pools")

      assert json["height"] == 3_688_552
      assert json["supply_zat"] == chain["chainSupply"]["chainValueZat"]
      assert Enum.sum(for p <- json["pools"], do: p["value_zat"]) == json["supply_zat"]
      assert json["removed_zat"] == chain["nsmValueBalance"]["chainValueZat"]

      shielded =
        for p <- json["pools"], p["id"] in ~w(sprout sapling orchard ironwood), do: p["value_zat"]

      assert json["shielded_zat"] == Enum.sum(shielded)

      assert %{"id" => "orchard", "name" => "Orchard", "note" => "Spend-only since NU6.3"} =
               Enum.find(json["pools"], &(&1["id"] == "orchard"))

      # the node's list, not a fixed one
      assert Enum.map(json["pools"], & &1["id"]) ==
               for(
                 p <- chain["valuePools"],
                 p["chainValueZat"] != 0 or p["monitored"],
                 do: p["id"]
               )

      assert cache(conn) == @recent
      refute_received {:rpc, _method, _params}
    end

    test "a pool zebra adds shows under its raw id; an empty unmonitored one is left out" do
      chain = fixture("chain/getblockchaininfo_3688552")

      extra = [
        %{"id" => "newpool", "chainValueZat" => 7, "monitored" => false},
        %{"id" => "ghost", "chainValueZat" => 0, "monitored" => false}
      ]

      Cachex.put(:app_cache, "metrics", Map.update!(chain, "valuePools", &(&1 ++ extra)))
      {json, _conn} = ok("/api/v1/pools")
      ids = Enum.map(json["pools"], & &1["id"])
      assert "newpool" in ids and "ghost" not in ids
      assert %{"name" => "newpool", "note" => nil} = List.last(json["pools"])
    end

    test "a cold cache is a 503" do
      conn = get(build_conn(), "/api/v1/pools")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert cache(conn) == @no_store
    end
  end

  describe "GET /api/v1/upgrades" do
    test "zebra's upgrades in height order with their activation times" do
      warm_chain()
      StubNode.serve([])
      {json, conn} = ok("/api/v1/upgrades")

      assert json["height"] == 3_688_552
      heights = for u <- json["upgrades"], u["height"], do: u["height"]
      assert heights == Enum.sort(heights)

      assert %{"name" => "NU8", "height" => 3_685_000, "status" => "active", "time" => time} =
               Enum.find(json["upgrades"], &(&1["name"] == "NU8"))

      assert time == 1_500_000_000 + 3_685_000
      for u <- json["upgrades"], do: assert(u["status"] in ~w(active scheduled not_scheduled))

      assert cache(conn) == @recent
      refute_received {:rpc, _method, _params}
    end

    test "a scheduled upgrade carries an estimate, not a time" do
      chain = warm_chain()

      nu9 = %{"name" => "NU9", "activationheight" => 3_700_000, "status" => "pending"}
      Cachex.put(:app_cache, "metrics", put_in(chain, ["upgrades", "ffffffff"], nu9))
      {json, _conn} = ok("/api/v1/upgrades")

      assert %{"status" => "scheduled", "time" => nil, "estimated_time" => est} =
               Enum.find(json["upgrades"], &(&1["name"] == "NU9"))

      assert est == 1_797_566_900 + (3_700_000 - 3_688_552) * 25
    end

    test "a cold cache is a 503" do
      conn = get(build_conn(), "/api/v1/upgrades")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert cache(conn) == @no_store
    end
  end

  # --- the rules that hold everywhere -----------------------------------------

  defp keys(%{} = map), do: Map.keys(map) ++ Enum.flat_map(Map.values(map), &keys/1)
  defp keys(list) when is_list(list), do: Enum.flat_map(list, &keys/1)
  defp keys(_scalar), do: []

  defp objects(%{} = map), do: [map | Enum.flat_map(Map.values(map), &objects/1)]
  defp objects(list) when is_list(list), do: Enum.flat_map(list, &objects/1)
  defp objects(_scalar), do: []

  # One answer of every /api/v1 route, each from its own node.
  defp every_answer do
    stop = fn -> Plug.Cowboy.shutdown(StubNode) end
    get! = fn path -> get(build_conn(), path) end

    a = serve_address()

    address =
      for path <- ["", "/txs", "/txs?before=3685619&limit=2", "/utxos"],
          do: get!.("/api/v1/address/#{a["address"]}#{path}")

    stop.()
    serve_busy(1_001)
    busy = [get!.("/api/v1/address/#{@zcg}/utxos"), get!.("/api/v1/address/#{@zcg}/txs")]
    stop.()

    raw = tx(@transparent)
    StubNode.serve([raw, tx(@dfed), fixture("mempool/#{@mempool_tx}") | funding(raw)])

    txs =
      for id <- [@transparent, @dfed, @mempool_tx, String.duplicate("0", 64), "hello"],
          do: get!.("/api/v1/tx/#{id}")

    stop.()

    block = serve_block(19)

    blocks = [
      get!.("/api/v1/block/3674502"),
      get!.("/api/v1/block/#{block["hash"]}"),
      get!.("/api/v1/block/1"),
      get!.("/api/v1/blocks?before=3674503&limit=1"),
      get!.("/api/v1/tx/#{hd(block["tx"])}")
    ]

    stop.()

    warm_chain()
    warm_mempool()

    cached =
      for path <- ~w(mempool pools upgrades blockchain-info supply nothing/here),
          do: get!.("/api/v1/#{path}")

    address ++ busy ++ txs ++ blocks ++ cached
  end

  test "no object under /api/v1 has a confirmations key, and every status is one of four words" do
    answers = every_answer()

    # every route was called (the catch-all for unknown paths aside)
    called = MapSet.new(answers, &{&1.private.phoenix_controller, &1.private.phoenix_action})

    for %{path: "/api/v1/" <> _, plug: plug, plug_opts: action} <-
          ZcashExplorerWeb.Router.__routes__() do
      assert {plug, action} in called, "no answer of #{action} was walked"
    end

    for conn <- answers do
      json = Jason.decode!(conn.resp_body)
      refute "confirmations" in keys(json), "#{conn.request_path} has a confirmations key"

      # a chain object says where it stands in a word, next to its height;
      # an upgrade's status is zebra's own (active, scheduled)
      unless conn.request_path =~ ~r/upgrades|blockchain-info/ do
        for %{"status" => status} = object <- objects(json) do
          assert status in @statuses, "#{conn.request_path}: #{inspect(status)}"
          assert Map.has_key?(object, "height"), "#{conn.request_path}: status without height"
        end
      end

      assert get_resp_header(conn, "access-control-allow-origin") == ["*"]
      assert get_resp_header(conn, "set-cookie") == []
      assert [_] = cache(conn), "#{conn.request_path} has no cache-control"

      if conn.status >= 400 do
        assert %{"error" => code, "message" => message} = json
        assert is_binary(code) and is_binary(message)
        assert cache(conn) == @no_store
      end
    end

    assert Enum.count(answers, &(&1.status == 200)) >= 18
  end

  test "an unknown path under /api/v1 is a JSON 404" do
    conn = get(build_conn(), "/api/v1/nothing/here")
    assert %{"error" => "not_found", "message" => _} = json_response(conn, 404)
    assert cache(conn) == @no_store
  end

  # --- the docs ---------------------------------------------------------------

  # Router paths as openapi writes them: /api/v1/tx/:txid is /api/v1/tx/{txid}.
  defp routes do
    for %{verb: :get, path: path} <- ZcashExplorerWeb.Router.__routes__(),
        not String.contains?(path, "*"),
        do: String.replace(path, ~r/:(\w+)/, "{\\1}")
  end

  defp openapi, do: "priv/static/openapi.json" |> File.read!() |> Jason.decode!()

  describe "openapi.json and llms.txt" do
    test "every openapi path is a route, and every /api/v1 route is in openapi" do
      paths = Map.keys(openapi()["paths"])
      routes = routes()

      for path <- paths, do: assert(path in routes, "#{path} is not in the router")

      for "/api/v1/" <> _ = route <- routes,
          do: assert(route in paths, "#{route} is not in openapi.json")

      # the compatibility routes and the raw passthrough are documented too
      for route <- routes,
          route =~ ~r{^/api/addr|^/transactions/\{txid\}/raw$},
          do: assert(route in paths, "#{route} is not in openapi.json")
    end

    test "openapi names each path parameter, and confirmations only on /raw" do
      spec = openapi()
      assert spec["openapi"] =~ ~r/^3\./

      for {path, %{"get" => get}} <- spec["paths"] do
        named = for %{"in" => "path", "name" => name} <- get["parameters"] || [], do: name
        in_path = Regex.scan(~r/\{(\w+)\}/, path, capture: :all_but_first) |> List.flatten()
        assert Enum.sort(named) == Enum.sort(in_path), path
        assert is_map(get["responses"]["200"]), path
      end

      {raw, rest} = Map.pop(spec["paths"], "/transactions/{txid}/raw")
      assert Jason.encode!(raw) =~ "confirmations"
      refute "confirmations" in keys(rest)
      refute "confirmations" in keys(spec["components"])
    end

    test "both are served as static files", %{conn: conn} do
      conn = get(conn, "/openapi.json")
      assert json_response(conn, 200)["info"]["title"] =~ "Zcash Explorer"
      assert get_resp_header(conn, "set-cookie") == []

      conn = get(build_conn(), "/llms.txt")
      assert response(conn, 200) =~ "# Zcash Explorer"
      assert response_content_type(conn, :text) =~ "text/plain"
    end

    test "llms.txt lists every /api/v1 route" do
      text = File.read!("priv/static/llms.txt")
      for "/api/v1/" <> _ = route <- routes(), do: assert(text =~ route, route)
    end
  end

  describe "GET /api" do
    defp text(html),
      do:
        html
        |> String.replace(~r/<wbr>(<\/wbr>)?/, "")
        |> String.replace(~r/<[^>]+>/, " ")
        |> String.replace(~r/\s+/, " ")

    test "the docs: the lead, the base URL of the host asked, every route", %{conn: conn} do
      conn = get(%{conn | host: "testnet.zcashexplorer.app"}, "/api")
      html = html_response(conn, 200)
      page = text(html)

      assert html =~ "<h1>API</h1>"
      assert page =~ "Read-only JSON over HTTPS. No key or account needed."
      assert html =~ ~s(data-copy="http://testnet.zcashexplorer.app/api/v1")
      assert page =~ "Please stay under 5 requests per second."

      for section <- ~w(Endpoints Example Conventions Errors Compatibility Self-host),
          do: assert(html =~ ~r{<(h[23]|p class="eyebrow")[^>]*>#{section}<}, section)

      # every route of the API, as the router spells it
      for %{verb: :get, path: "/api/" <> _ = path} <- ZcashExplorerWeb.Router.__routes__(),
          not String.contains?(path, "*") do
        assert page =~ path, "#{path} is not on the page"
      end

      assert page =~ "/transactions/:txid/raw"

      for code <- ~w(400 404 429 503),
          do: assert(html =~ ~s(<th scope="row" class="mono">#{code}</th>))

      assert html =~ ~r{<ol class="steps">.*</ol>}s
      assert html =~ ~s(href="/openapi.json") and html =~ ~s(href="/llms.txt")
    end

    test "the example is a real answer without a confirmation count", %{conn: conn} do
      html = html_response(get(conn, "/api"), 200)
      [_, example] = Regex.run(~r{<pre[^>]*><code>(\{.*?\})</code></pre>}s, html)

      json =
        example
        |> String.replace(~r/<[^>]+>/, "")
        |> String.replace("&quot;", ~s("))
        |> Jason.decode!()

      refute "confirmations" in keys(json)
      assert json["status"] in @statuses

      # the answer the endpoint gives for the same transaction
      raw = tx(@dfed)
      StubNode.serve([raw])
      {served, _conn} = ok("/api/v1/tx/#{@dfed}")
      assert json == served
    end

    test "is v2, public for 15 s, without a cookie or a node call", %{conn: conn} do
      StubNode.serve([])
      conn = get(conn, "/api")
      html = html_response(conn, 200)
      assert cache(conn) == @recent
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      assert html =~ "<title>Zcash Explorer API</title>"
      refute_received {:rpc, _method, _params}
    end
  end

  describe "chrome" do
    test "the nav reads Blocks, Mempool, Pools, Upgrades, API", %{conn: conn} do
      html = html_response(get(conn, "/api"), 200)
      [_, nav] = Regex.run(~r{<nav class="nav"[^>]*>(.*?)<details}s, html)

      assert Regex.scan(~r{>([^<]+)</a>}, nav, capture: :all_but_first) |> List.flatten() ==
               ~w(Blocks Mempool Pools Upgrades API)

      assert html =~ ~s(<a class="navlink" href="/api" aria-current="page">API</a>)
      # an API answer's path does not mark the nav of an HTML page
      refute html_response(get(build_conn(), "/privacy.html"), 200) =~
               ~s(href="/api" aria-current)
    end

    test "the footer links the API, llms.txt, openapi.json, the source and the node", %{
      conn: conn
    } do
      html = html_response(get(conn, "/privacy.html"), 200)
      [_, footer] = String.split(html, "<footer", parts: 2)

      for {href, name} <- [
            {"/api", "API"},
            {"/llms.txt", "llms.txt"},
            {"/openapi.json", "openapi.json"},
            {"https://github.com/matiasurbieta/zcash-explorer", "Source"},
            {"/nodes", "Node status"}
          ],
          do: assert(footer =~ ~s(<a href="#{href}">#{name}</a>), name)

      refute html =~ "nighthawk-apps"
    end
  end
end
