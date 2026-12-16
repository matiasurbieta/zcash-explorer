defmodule ZcashExplorerWeb.HomeLiveTest do
  @moduledoc """
  Home's live band. Floki is not a dependency, so instead of LiveViewTest the
  LiveView's callbacks run on a bare socket: mount from the cache, then the
  warmers' messages, as PubSub delivers them.
  """
  use ExUnit.Case, async: false

  alias Phoenix.LiveView.Socket
  alias ZcashExplorerWeb.HomeLive

  @tip 3_674_520
  @time 1_797_215_869

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)

    Cachex.put(:app_cache, "recent_blocks", [block(@tip, @time, %{coinbase: 1, deshielding: 1})])
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})
    %{socket: socket}
  end

  defp block(h, time, kinds) do
    %{
      "height" => h,
      "hash" => String.duplicate("#{rem(h, 10)}", 64),
      "time" => time,
      "size" => 39_215,
      "tx_count" => Enum.sum(Map.values(kinds)),
      "kinds" => kinds,
      "txs" => [
        %{
          "txid" => String.duplicate("cd", 32),
          "kind" => :deshielding,
          "size" => 250,
          "summary" => [
            {:zec, 7_000_000_000},
            " ZEC left the Ironwood pool to 1 transparent output. The shielded sender stays private."
          ]
        }
      ]
    }
  end

  defp html(socket),
    do:
      socket.assigns
      |> HomeLive.render()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()

  defp text(socket),
    do: socket |> html() |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

  test "a new head moves the lane and the strip, and leaves the paper", %{socket: socket} do
    before = html(socket)
    assert before =~ ~s(<li id="lb-3674520" class="lane-blk lane-tip">)
    assert text(socket) =~ "Tip #3,674,520"

    blocks = [block(@tip + 1, @time + 25, %{coinbase: 1, shielding: 2}) | socket.assigns.blocks]
    {:noreply, socket} = HomeLive.handle_info({:recent_blocks, blocks}, socket)
    html = html(socket)
    text = text(socket)

    # the new tip slides in; the old one is now 2 of 100
    assert html =~ ~s(<li id="lb-3674521" class="lane-blk lane-tip new">)
    assert html =~ ~s(<li id="lb-3674520" class="lane-blk">)
    assert text =~ "#3,674,521Tip 3 tx · 39,215 B"
    assert text =~ "2 of 100 confirmations Coinbase, 1 deshielding"
    assert text =~ "Coinbase, 2 shielding"
    assert text =~ "Tip #3,674,521"
    assert text =~ "Final up to #3,674,422"
    # the paper rendered once, in mount: still the mount's tip
    assert text =~ "The shielded sender stays private."
    assert text =~ "Confirmed 1 of 100"
  end

  test "a row counts its confirmations from the window's head, as the lane does" do
    # getblockchaininfo a block ahead of RecentBlocks, between their ticks
    Cachex.put(:app_cache, "metrics", %{"blocks" => @tip + 1})
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})

    assert text(socket) =~ "1 of 100 confirmations"
    assert text(socket) =~ "#3,674,520 Confirmed 1 of 100"
    # the amount's unit is small, as the board draws it
    assert html(socket) =~ ~s(<span class="unit">ZEC</span> left the Ironwood pool)
  end

  test "a row is Final at 100 confirmations, not before" do
    head = fn h -> %{block(h, @time + 2_500, %{coinbase: 1}) | "txs" => []} end

    Cachex.put(:app_cache, "recent_blocks", [head.(@tip + 98), block(@tip, @time, %{})])
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})
    assert text(socket) =~ "#3,674,520 Confirmed 99 of 100"

    Cachex.put(:app_cache, "recent_blocks", [head.(@tip + 99), block(@tip, @time, %{})])
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})
    assert text(socket) =~ "#3,674,520 Final"
    refute text(socket) =~ "Confirmed 100 of 100"
  end

  test "names the window by the blocks held, a gap in it aside for the interval" do
    Cachex.put(:app_cache, "recent_blocks", [
      block(@tip, @time, %{deshielding: 1}),
      block(@tip - 2, @time - 50, %{}),
      block(@tip - 3, @time - 75, %{})
    ])

    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})
    assert text(socket) =~ "Last 3 blocks"
    assert text(socket) =~ "Block interval 25.0"
    # The figure names the window it is over.
    assert text(socket) =~ ~r/s median\s?Last 3 blocks/
  end

  test "a window of coinbases only says so once, in Recent transactions" do
    only = fn h, t -> %{block(h, t, %{coinbase: 1}) | "txs" => []} end
    Cachex.put(:app_cache, "recent_blocks", [only.(@tip, @time), only.(@tip - 1, @time - 25)])
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})

    assert length(String.split(text(socket), "No transactions besides the coinbase")) == 2
    refute text(socket) =~ "Transactions by kind"
  end

  test "a paper read cold is read again on each push until it is warm" do
    Cachex.clear(:app_cache)
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})
    assert text(socket) =~ "Privacy today Not available"

    # the chain is back: the next mempool tick reads it
    Cachex.put(:app_cache, "metrics", %{
      "blocks" => @tip,
      "chainSupply" => %{"chainValueZat" => 400},
      "valuePools" => [
        %{"id" => "transparent", "chainValueZat" => 300},
        %{"id" => "orchard", "chainValueZat" => 100}
      ]
    })

    {:noreply, socket} = HomeLive.handle_info({:raw_mempool, []}, socket)
    assert text(socket) =~ "Privacy today 0 ZEC shielded, of 0 ZEC in all."
    assert text(socket) =~ "Hashrate Not available"

    # Home's warmer has run: the next head reads it, with its window
    Cachex.put_many(:app_cache, [
      {"networksolps", 36_935_868_762},
      {"subsidy", {@tip, %{"totalblocksubsidy" => 0.52083333, "miner" => 0.52083333}}},
      {"next_halving", {6_132_390, 26_041_666, 52_083_333}}
    ])

    blocks = [block(@tip, @time, %{coinbase: 1})]
    {:noreply, socket} = HomeLive.handle_info({:recent_blocks, blocks}, socket)
    assert text(socket) =~ "36.94Gsol/s"
    assert text(socket) =~ "Recent transactions"

    # warm now: a push moves the band only
    as_of = socket.assigns.as_of
    Cachex.del(:app_cache, "networksolps")
    {:noreply, socket} = HomeLive.handle_info({:raw_mempool, []}, socket)
    {:noreply, socket} = HomeLive.handle_info({:recent_blocks, blocks}, socket)
    assert socket.assigns.as_of == as_of
    assert text(socket) =~ "36.94Gsol/s"
  end

  test "the mempool moves the strip; the next block leads to it", %{socket: socket} do
    assert text(socket) =~ "Next block From the mempool"

    txs =
      for s <- [21_480, 14_512, 9_866, 5_035, 3_032],
          do: %{"txid" => "#{s}", "info" => %{"size" => s}}

    {:noreply, socket} = HomeLive.handle_info({:raw_mempool, txs}, socket)

    assert text(socket) =~ "Mempool 5 tx · 53.9 kB"
  end

  test "a cold cache renders the band empty and the paper Not available" do
    Cachex.clear(:app_cache)
    {:ok, socket} = HomeLive.mount(%{}, %{}, %Socket{})

    assert html(socket) =~ ~s(<div class="strip band" data-live></div>)
    assert text(socket) =~ "Blocks not available"
    assert text(socket) =~ "Privacy today Not available"
  end

  test "mount asks the node nothing" do
    ZcashExplorerWeb.StubNode.serve([])
    {:ok, _socket} = HomeLive.mount(%{}, %{}, %Socket{})
    refute_received {:rpc, _, _}
  end
end
