defmodule ZcashExplorer.Blocks.RecentBlocksTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Blocks.RecentBlocks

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
      "tx" => [%{"txid" => "tx-#{chain[h]}", "hex" => "00ff"}]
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

  test "cold start fetches the whole window, newest first, without raw tx hex" do
    blocks = RecentBlocks.refresh([], 30, fetcher(chain(30)))

    assert length(blocks) == 21
    assert hd(blocks)["height"] == 30
    assert List.last(blocks)["height"] == 10
    refute Map.has_key?(hd(hd(blocks)["tx"]), "hex")
    assert length(fetched()) == 21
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
