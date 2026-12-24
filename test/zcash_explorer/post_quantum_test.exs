defmodule ZcashExplorer.Blocks.PostQuantumTest do
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.PostQuantum

  @fixtures Path.expand("../fixtures/tx", __DIR__)

  defp tx(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  # NU8's first post-quantum transactions on mainnet (#3,685,000 to #3,685,005),
  # each the node's own getrawtransaction answer: 83f6 and 2b0b each create one
  # post-quantum coin, 8c28 spends 83f6's into two new ones, 309b spends 2b0b's
  # and one of 8c28's into Ironwood, and 5ac45 adds one beside its legacy outputs.
  @chain ~w(
    v7_83f66776cfa231520328e554f860648cc35b5fd8887a9dd87538803c9cc55024
    v7_2b0b16f36501d4afbfc6cfa5ccc22f97e9aea8e880c344808933d3a9e736d3c6
    v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1
    v7_309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45
    v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29
  )

  test "fold/2 keeps the coins not spent yet, through NU8's first spends" do
    coins = PostQuantum.fold(%{}, Enum.map(@chain, &tx/1))

    assert coins == %{
             "8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1:0" => 100_000,
             "5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29:2" => 1_000_000
           }
  end

  test "fold/2 lets a coin come and go inside one block, and ignores legacy outputs" do
    [a, b | _] = Enum.map(@chain, &tx/1)

    spend = %{
      "txid" => "s",
      "pqvin" => [%{"txid" => a["txid"], "vout" => 0}],
      "vout" => [%{"n" => 0}]
    }

    assert PostQuantum.fold(%{}, [a, spend]) == %{}
    assert PostQuantum.fold(%{}, [b]) |> Map.values() == [100_000]
  end

  # Blocks h => one transaction creating a coin of h zats, as getblock(h, 2) answers.
  defp fetch(fail_at \\ nil) do
    parent = self()

    fn h ->
      send(parent, {:fetched, h})

      if h == fail_at,
        do: {:error, :timeout},
        else: {:ok, %{"tx" => [%{"txid" => "t#{h}", "pqvout" => [%{"n" => 0, "valueZat" => h}]}]}}
    end
  end

  # The heights fetched so far, emptying the mailbox.
  defp fetched(acc \\ []) do
    receive do
      {:fetched, h} -> fetched([h | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "advance/3 reads the blocks after its height up to the last final one, in order" do
    state = PostQuantum.advance(%{"height" => 9, "coins" => %{}}, 14, fetch())

    assert state["height"] == 14
    assert state["final"] == 14
    assert Map.values(state["coins"]) |> Enum.sort() == [10, 11, 12, 13, 14]
    assert Enum.sort(fetched()) == [10, 11, 12, 13, 14]
    assert PostQuantum.figure(state) == %{zat: 60, coins: 5, height: 14}
  end

  test "advance/3 stops at a block it could not read, and the figure waits" do
    state = PostQuantum.advance(%{"height" => 9, "coins" => %{}}, 14, fetch(12))

    assert state["height"] == 11
    assert Map.keys(state["coins"]) |> Enum.sort() == ["t10:0", "t11:0"]
    # still counting: no figure until it reaches the final blocks
    assert PostQuantum.figure(state) == nil

    assert PostQuantum.advance(state, 14, fetch())["height"] == 14
  end

  test "advance/3 reads at most 500 blocks a tick, and nothing past the final block" do
    state = PostQuantum.advance(%{"height" => 0, "coins" => %{}}, 10_000, fetch())
    assert state["height"] == 500
    assert PostQuantum.figure(state) == nil

    _ = fetched()
    assert PostQuantum.advance(%{"height" => 14, "coins" => %{}}, 14, fetch())["height"] == 14
    assert fetched() == []
  end

  test "execute/1 waits for NU8 to be active" do
    Cachex.clear(:app_cache)
    assert PostQuantum.execute(nil) == :ignore

    nu8 = %{"name" => "NU8", "activationheight" => 3_685_000, "status" => "pending"}
    Cachex.put(:app_cache, "metrics", %{"blocks" => 3_684_000, "upgrades" => %{"x" => nu8}})
    assert PostQuantum.execute(nil) == :ignore
  end

  describe "with Blocks.Stats" do
    alias ZcashExplorer.Blocks.Stats
    alias ZcashExplorerWeb.StubNode

    @nu8 3_685_000
    # The tip whose last final block is #3,685,100.
    @tip 3_685_199

    setup do
      Cachex.clear(:app_cache)
      on_exit(fn -> Cachex.clear(:app_cache) end)
      on_exit(&ZcashExplorer.StubDay.empty/0)

      nu8 = %{"name" => "NU8", "activationheight" => @nu8, "status" => "active"}
      Cachex.put(:app_cache, "metrics", %{"blocks" => @tip, "upgrades" => %{"x" => nu8}})

      # #3,685,100 holds 83f6, which creates one post-quantum coin.
      created = tx(hd(@chain))

      block = %{
        "height" => 3_685_100,
        "hash" => "h100",
        "previousblockhash" => "h99",
        "time" => 1_797_500_000,
        "size" => 2_000,
        "tx" => [created["txid"]]
      }

      StubNode.serve([created], [block])
      %{txid: created["txid"]}
    end

    defp blocks_read(acc \\ []) do
      receive do
        {:rpc, "getblock", [h, 2]} -> blocks_read([String.to_integer(h) | acc])
      after
        0 -> Enum.sort(acc)
      end
    end

    test "goes on from the count the store kept, and gives it back every 100 blocks", %{
      txid: txid
    } do
      kept = %{
        "height" => 3_685_099,
        "final" => 3_685_099,
        "coins" => %{"old:0" => 7},
        "removals" => [["r", 3_685_050, 9]]
      }

      Stats.keep("post_quantum", kept)
      :sys.get_state(Stats)

      assert {:ok, [{"post_quantum", state}]} = PostQuantum.execute(nil)

      # one block read, not the hundred since NU8
      assert blocks_read() == [3_685_100]
      assert state["height"] == 3_685_100
      assert state["coins"] == %{"old:0" => 7, "#{txid}:0" => 200_000}
      assert state["removals"] == [["r", 3_685_050, 9]]

      # the count crossed a hundred: it is what a restart will find
      :sys.get_state(Stats)
      assert Stats.kept("post_quantum") == state
    end

    test "shows the store each block it reads, which keeps its row", %{txid: _txid} do
      Stats.keep("post_quantum", %{"height" => 3_685_099, "coins" => %{}, "removals" => []})
      :sys.get_state(Stats)
      assert {:ok, _} = PostQuantum.execute(nil)
      :sys.get_state(Stats)

      assert :ets.lookup(Stats, 3_685_100) ==
               [{3_685_100, "h100", 1_797_500_000, 2_000, %{deshielding: 1}}]
    end

    test "a count kept before the removals were listed is counted again from NU8" do
      Stats.keep("post_quantum", %{"height" => 3_685_099, "coins" => %{"old:0" => 7}})
      :sys.get_state(Stats)
      assert {:ok, [{"post_quantum", state}]} = PostQuantum.execute(nil)

      assert hd(blocks_read()) == @nu8
      refute Map.has_key?(state["coins"], "old:0")
    end

    test "a kept count from before NU8 is not this chain's: it counts from NU8" do
      Stats.keep("post_quantum", %{"height" => 1_000, "coins" => %{"old:0" => 7}})
      :sys.get_state(Stats)
      assert {:ok, [{"post_quantum", state}]} = PostQuantum.execute(nil)

      assert hd(blocks_read()) == @nu8
      refute Map.has_key?(state["coins"], "old:0")
    end
  end

  test "a batch is read a few blocks at a time, never all of it at once" do
    parent = self()

    fetch = fn h ->
      send(parent, {:read, h})
      {:error, "down"}
    end

    ExUnit.CaptureLog.capture_log(fn ->
      assert %{"height" => 0} =
               ZcashExplorer.Blocks.PostQuantum.advance(
                 %{"height" => 0, "coins" => %{}},
                 500,
                 fetch
               )
    end)

    # It stops at the first block; the 500 full blocks of a batch held at
    # once took testnet's explorer past its 2 GB (2026-12-21).
    {:messages, read} = Process.info(self(), :messages)
    assert length(read) <= 8
  end

  # No ZIP 233 removal had been mined by Dec 24 2026: this one is shaped as
  # zebra 8.0.1's valuePoolDeltas, bundle type 6 taking the amount from the
  # transaction as the fee's type 5 does.
  defp removal(txid, zat) do
    %{
      "txid" => txid,
      "valuePoolDeltas" => [
        %{"bundleType" => 0, "bundleVariant" => 0, "valueZat" => zat + 10_000},
        %{"bundleType" => 5, "bundleVariant" => 0, "valueZat" => -10_000},
        %{"bundleType" => 6, "bundleVariant" => 0, "valueZat" => -zat}
      ]
    }
  end

  test "the blocks read also list the ZIP 233 removals, newest first once caught up" do
    fetch = fn
      11 -> {:ok, %{"tx" => [removal("a", 5_000_000_000_000)]}}
      13 -> {:ok, %{"tx" => [tx(hd(@chain)), removal("b", 7)]}}
      _h -> {:ok, %{"tx" => [%{"txid" => "plain", "vout" => []}]}}
    end

    state = PostQuantum.advance(%{"height" => 9, "coins" => %{}, "removals" => []}, 14, fetch)
    assert state["removals"] == [["a", 11, 5_000_000_000_000], ["b", 13, 7]]

    assert PostQuantum.removals(state) ==
             %{
               zat: 5_000_000_000_007,
               rows: [["b", 13, 7], ["a", 11, 5_000_000_000_000]],
               height: 14
             }

    assert PostQuantum.removals(%{state | "final" => 20}) == nil
    assert PostQuantum.removed(Enum.map(@chain, &tx/1), 1) == []
  end
end
