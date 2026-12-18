defmodule ZcashExplorerWeb.MempoolLiveTest do
  @moduledoc """
  The Mempool page: its dead render over HTTP (what a visitor without
  JavaScript gets), then the warmers' messages on a bare socket, as
  HomeLiveTest does.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias Phoenix.LiveView.Socket
  alias ZcashExplorer.Mempool.MempoolWarmer
  alias ZcashExplorerWeb.MempoolLive

  # The node's mempool on Dec 18, 2026, when the tip was #3,688,574.
  @fixtures Path.expand("../../fixtures/mempool", __DIR__)
  @tip 3_688_574

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)

    Cachex.put(:app_cache, "recent_blocks", [
      %{"height" => @tip, "hash" => String.duplicate("0", 64), "time" => 1_797_567_450}
    ])

    :ok
  end

  defp fixture(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  # The warmer's entries for the recorded mempool.
  defp full, do: MempoolWarmer.entries(fixture("getrawmempool_true"), [], &{:ok, fixture(&1)})

  defp text(html), do: html |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

  defp render(socket),
    do:
      socket.assigns
      |> MempoolLive.render()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()

  describe "dead render" do
    test "an empty mempool says so, and draws no tiles or table", %{conn: conn} do
      Cachex.put(:app_cache, "raw_mempool", [])
      html = html_response(get(conn, "/mempool"), 200)
      text = text(html)

      assert text =~ "Mempool Transactions waiting for a block No transactions waiting."
      assert text =~ "Mempool 0 tx"
      refute html =~ ~s(class="tiles")
      refute html =~ "<table"
      refute text =~ "Fees offered"
    end

    test "the recorded mempool: the line, the figures, the tiles and the rows", %{conn: conn} do
      Cachex.put(:app_cache, "raw_mempool", full())
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/mempool")
      html = html_response(conn, 200)
      text = text(html)

      # a session page, with the v2 shell and the live strip
      refute get_resp_header(conn, "cache-control") |> Enum.any?(&(&1 =~ "public"))
      refute html =~ "legacy.css"
      assert html =~ ~s(<header class="zx band" data-live>)
      # the strip has the count and the bytes; the page says them nowhere else
      assert text =~ "Mempool 5 tx · 19.7 kB"
      assert length(String.split(text, "19.7 kB")) == 2
      refute text =~ "19,723"
      refute text =~ ~r/5 transactions/

      assert text =~ "Transactions waiting for a block They fit in one block (1.0% of 2 MB)."
      assert text =~ ~r/Fees offered 0\.001215(00)?ZEC Longest wait/

      # a tile per transaction, its fill by kind, leading to its row
      assert length(String.split(html, ~s(<a class="tile ))) == 6
      assert html =~ ~r/<a class="tile k-shielding" href="#tx-0194b98e[0-9a-f]{56}"/
      assert html =~ ~r/aria-label="9,247 B, deshielding, [0-9.]+ ZEC left the Ironwood pool/
      assert length(String.split(html, ~s(<a class="tile k-transparent"))) == 4

      # largest first: Txid · Kind · Size · Fee · Waiting · Expires
      assert text =~ "TxidKindSizeFeeWaitingExpires"
      rows = html |> String.split("<tr id=\"tx-") |> tl() |> Enum.map(&text/1)

      assert Enum.map(rows, &String.slice(&1, 0, 8)) ==
               ~w(0194b98e 016f3a1d 2d26f913 4f3c21c8 72eb1d2d)

      assert Enum.at(rows, 0) =~ ~r/Shielding.*9,314&nbsp;B 3,000zats .* in 116 blocks/
      assert Enum.at(rows, 1) =~ ~r/Deshielding.*9,247&nbsp;B 4,800zats .* in 4 blocks/
      assert Enum.at(rows, 2) =~ ~r/Transparent.*537&nbsp;B 53,700zats .* Never/

      assert html =~
               ~s(href="/transactions/0194b98ee6d44f3aab66bb53ea2afa5f9239640b16040eba7f758964f1ec5ff4")

      # read from the cache alone
      refute_received {:rpc, _, _}
    end

    test "a cold cache says Not available", %{conn: conn} do
      Cachex.clear(:app_cache)
      html = html_response(get(conn, "/mempool"), 200)
      assert text(html) =~ "Transactions waiting for a block Not available"
      refute text(html) =~ "No transactions waiting."
    end
  end

  describe "live" do
    setup do
      Cachex.put(:app_cache, "raw_mempool", [])
      {:ok, socket} = MempoolLive.mount(%{}, %{}, %Socket{})
      %{socket: socket}
    end

    test "the warmer's push fills the page, and a new tip moves the expiry", %{socket: socket} do
      assert text(render(socket)) =~ "No transactions waiting."

      {:noreply, socket} = MempoolLive.handle_info({:raw_mempool, full()}, socket)
      text = text(render(socket))
      assert text =~ "Mempool 5 tx · 19.7 kB"
      assert text =~ "in 4 blocks"

      blocks = [%{"height" => @tip + 3, "hash" => "1", "time" => 1_797_567_525}]
      {:noreply, socket} = MempoolLive.handle_info({:recent_blocks, blocks}, socket)
      text = text(render(socket))
      assert text =~ "Tip #3,688,577"
      assert text =~ "in 1 block "

      {:noreply, socket} = MempoolLive.handle_info({:raw_mempool, []}, socket)
      assert text(render(socket)) =~ "No transactions waiting."
    end

    # Not read yet (past the tick's 50), or the node could not give it: the
    # row shows what getrawmempool gave.
    test "a transaction without its facts still has its row and a grey tile", %{socket: socket} do
      info = %{"size" => 2_345, "fee" => 0.0001, "time" => 1_797_567_440, "height" => @tip}

      txs = [
        %{"txid" => String.duplicate("ab", 32), "info" => info},
        %{"txid" => String.duplicate("cd", 32), "info" => %{info | "size" => 300}, "kind" => nil}
      ]

      {:noreply, socket} = MempoolLive.handle_info({:raw_mempool, txs}, socket)
      html = render(socket)

      assert length(String.split(html, ~s(<a class="tile k-none"))) == 3
      assert html =~ ~s(aria-label="2,345 B, kind not read")
      assert text(html) =~ ~r/abab … abab 2,345&nbsp;B 10,000zats/
      assert text(html) =~ "Grey: kind not read yet"
      assert text(html) =~ "They fit in one block (0.1% of 2 MB)."
    end

    test "one small transaction: it fits, under 0.1%", %{socket: socket} do
      txs = [%{"txid" => "ef", "info" => %{"size" => 384}, "kind" => :transparent, "expiry" => 0}]
      {:noreply, socket} = MempoolLive.handle_info({:raw_mempool, txs}, socket)
      assert text(render(socket)) =~ "It fits in one block (under 0.1% of 2 MB)."
    end

    test "more than a block's worth says how many blocks", %{socket: socket} do
      txs =
        for i <- 1..3, do: %{"txid" => "t#{i}", "info" => %{"size" => 1_500_000}, "kind" => nil}

      {:noreply, socket} = MempoolLive.handle_info({:raw_mempool, txs}, socket)
      assert text(render(socket)) =~ "They do not fit in one block: 3 blocks of 2 MB."
    end

    test "mount asks the node nothing" do
      ZcashExplorerWeb.StubNode.serve([])
      {:ok, _socket} = MempoolLive.mount(%{}, %{}, %Socket{})
      refute_received {:rpc, _, _}
    end
  end
end
