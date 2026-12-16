defmodule ZcashExplorer.Blocks.RecentBlocksTest do
  # execute/1 runs against the StubNode and the shared :app_cache.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.RecentBlocks
  alias ZcashExplorer.Transactions.Summary
  alias ZcashExplorerWeb.StubNode

  @fixtures Path.expand("../fixtures", __DIR__)

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()

  # Block #3,674,502 at verbosity 1 and its 10 transactions, as the node gives them.
  defp block_3674502, do: fixture("block/getblock_3674502.json")
  defp txs_3674502, do: for(txid <- block_3674502()["tx"], do: fixture("tx/#{txid}.json"))

  # A chain is a map height => hash. Blocks link through previousblockhash, so a
  # fork shows up as a block whose parent hash differs from the cached block below.
  defp chain(tip, fork_from \\ nil, tag \\ "b") do
    Map.new(0..tip, fn h ->
      {h, if(fork_from && h >= fork_from, do: "#{tag}#{h}", else: "a#{h}")}
    end)
  end

  defp block(chain, h) do
    %{
      "height" => h,
      "hash" => chain[h],
      "previousblockhash" => chain[h - 1],
      "time" => 1_797_215_000 + h * 25,
      "size" => 1_000,
      "tx" => [%{"txid" => "tx-#{chain[h]}", "vin" => [%{"coinbase" => "00"}], "vout" => []}]
    }
  end

  # Fetch function backed by `chain`, recording every height it was asked for.
  defp fetcher(chain) do
    parent = self()

    fn h ->
      send(parent, {:fetched, h})
      if Map.has_key?(chain, h), do: {:ok, block(chain, h)}, else: {:error, "no block"}
    end
  end

  defp fetched do
    receive do
      {:fetched, h} -> [h | fetched()]
    after
      0 -> []
    end
  end

  defp hashes(blocks), do: Enum.map(blocks, & &1["hash"])

  test "cold start fetches the whole window, newest first, each block slim" do
    blocks = RecentBlocks.refresh([], 30, fetcher(chain(30)))

    assert length(blocks) == 21
    assert hd(blocks)["height"] == 30
    assert List.last(blocks)["height"] == 10
    assert length(fetched()) == 21

    assert %{"hash" => "a30", "previousblockhash" => "a29", "tx_count" => 1} = hd(blocks)
    assert hd(blocks)["kinds"] == %{coinbase: 1}
    refute Map.has_key?(hd(blocks), "tx")
  end

  describe "slim/1" do
    test "keeps #3,674,502's header, kind counts that sum to its tx count, and an example of each kind" do
      block = Map.put(block_3674502(), "tx", txs_3674502())
      slim = RecentBlocks.slim(block)

      assert Map.take(slim, ~w(height hash previousblockhash time size tx_count)) ==
               Map.take(block, ~w(height hash previousblockhash time size))
               |> Map.put("tx_count", 10)

      # 82a6aa97… moved Orchard into Ironwood: a pool migration.
      assert slim["kinds"] == %{
               coinbase: 1,
               transparent: 5,
               deshielding: 1,
               migration: 1,
               fully: 1,
               shielding: 1
             }

      assert Enum.sum(Map.values(slim["kinds"])) == slim["tx_count"]
      assert length(slim["txs"]) == 10
      assert slim["txs"] |> Enum.map(& &1["kind"]) |> Enum.uniq() |> length() == 6

      deshielding = Enum.find(slim["txs"], &(&1["kind"] == :deshielding))

      assert deshielding == %{
               "txid" => "3fa198810bb87bd6e4c4f92601f2df3c6c20f7d3f15540d29e3d1554903e80c9",
               "kind" => :deshielding,
               "size" => fixture("tx/#{deshielding["txid"]}.json")["size"],
               "summary" =>
                 Summary.parts(fixture("tx/#{deshielding["txid"]}.json"), nil, kind: false)
             }
    end

    test "keeps at most 10 examples, and the first of each kind even past the 10th" do
      transparent =
        for i <- 1..14, do: %{"txid" => "t#{i}", "vin" => [%{}], "vout" => [%{"valueZat" => 1}]}

      shielding =
        fixture("tx/0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e.json")

      slim = RecentBlocks.slim(%{"height" => 9, "tx" => transparent ++ [shielding]})

      assert slim["tx_count"] == 15
      assert slim["kinds"] == %{transparent: 14, shielding: 1}
      assert length(slim["txs"]) == 10
      assert Enum.any?(slim["txs"], &(&1["kind"] == :shielding))
    end
  end

  describe "execute/1" do
    setup do
      Cachex.clear(:app_cache)
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "recent_blocks")
      StubNode.serve(txs_3674502(), [block_3674502()])
      on_exit(fn -> Cachex.clear(:app_cache) end)
    end

    defp tick do
      {:ok, [{"recent_blocks", blocks}]} = RecentBlocks.execute({})
      Cachex.put(:app_cache, "recent_blocks", blocks)
      blocks
    end

    test "pushes the window when the head changes, and nothing while it stands still" do
      assert [%{"height" => 3_674_502, "tx_count" => 10}] = blocks = tick()
      assert_received {:recent_blocks, ^blocks}

      flush()
      assert tick() == blocks
      refute_received {:recent_blocks, _}
      # the second tick only asked for the best block hash
      assert flush() == [{"getbestblockhash", []}]
    end
  end

  defp flush do
    receive do
      {:rpc, method, params} -> [{method, params} | flush()]
    after
      0 -> []
    end
  end

  test "an unchanged best hash fetches nothing, not even the tip height" do
    cached = RecentBlocks.refresh([], 30, fetcher(chain(30)))
    _ = fetched()

    no_call = fn -> flunk("getblockcount called") end
    assert RecentBlocks.update(cached, "a30", no_call, fetcher(chain(30))) == cached
    assert fetched() == []
  end

  test "a new best hash refreshes the window up to the new tip" do
    a = chain(31)
    cached = RecentBlocks.refresh([], 30, fetcher(a))
    _ = fetched()

    blocks = RecentBlocks.update(cached, "a31", fn -> {:ok, 31} end, fetcher(a))
    assert hd(blocks)["height"] == 31
  end

  test "a new block costs one fetch (plus re-checking the tip), not the whole window" do
    a = chain(31)
    cached = RecentBlocks.refresh([], 30, fetcher(a))
    _ = fetched()

    blocks = RecentBlocks.refresh(cached, 31, fetcher(a))

    assert hd(blocks)["height"] == 31
    assert length(blocks) == 21
    assert Enum.sort(fetched()) == [31]
  end

  test "an unchanged tip is re-fetched once, so a same-height replacement is caught" do
    a = chain(30)
    cached = RecentBlocks.refresh([], 30, fetcher(a))
    _ = fetched()

    _ = RecentBlocks.refresh(cached, 30, fetcher(a))
    assert fetched() == [30]
  end

  test "a 3-block reorg at the same height replaces exactly the reverted blocks" do
    cached = RecentBlocks.refresh([], 30, fetcher(chain(30)))
    _ = fetched()

    b = chain(30, 28)
    blocks = RecentBlocks.refresh(cached, 30, fetcher(b))

    assert hashes(blocks) == Enum.map(30..10//-1, &b[&1])
    assert Enum.sort(fetched()) == [28, 29, 30]
    refute Enum.any?(blocks, &(&1["hash"] in ["a28", "a29", "a30"]))
  end

  test "a reorg that also extends the chain is rebuilt from the new branch" do
    cached = RecentBlocks.refresh([], 30, fetcher(chain(30)))
    _ = fetched()

    b = chain(32, 27)
    blocks = RecentBlocks.refresh(cached, 32, fetcher(b))

    assert hashes(blocks) == Enum.map(32..12//-1, &b[&1])
    assert Enum.sort(fetched()) == [27, 28, 29, 30, 31, 32]
  end

  test "a failed fetch keeps the cached block instead of dropping it" do
    a = chain(30)
    cached = RecentBlocks.refresh([], 30, fetcher(a))

    blocks = RecentBlocks.refresh(cached, 30, fn _h -> {:error, "timeout"} end)

    assert hashes(blocks) == hashes(cached)
  end
end
