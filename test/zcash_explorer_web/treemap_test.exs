defmodule ZcashExplorerWeb.TreemapTest do
  use ExUnit.Case, async: true

  alias ZcashExplorerWeb.Treemap

  @fixtures Path.expand("../fixtures", __DIR__)

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()

  defp txs,
    do: for(txid <- fixture("block/getblock_3674502.json")["tx"], do: fixture("tx/#{txid}.json"))

  # Every tile in the box, none over another, each its weight's share of the box.
  defp assert_tiles(%{tiles: tiles, floor: floor}, txs) do
    eps = 1.0e-6
    weight = fn tile -> max(tile.tx["size"], floor) end
    total = Enum.sum(Enum.map(tiles, weight))

    assert_in_delta Enum.sum(for(t <- tiles, do: t.w * t.h)), 100 * 100, eps
    assert Enum.sort(Enum.map(tiles, & &1.n)) == Enum.to_list(1..length(txs))

    for t <- tiles do
      assert t.x >= -eps and t.y >= -eps and t.x + t.w <= 100 + eps and t.y + t.h <= 100 + eps
      assert_in_delta t.w * t.h, weight.(t) / total * 100 * 100, eps
      assert t.w * t.h >= floor / total * 100 * 100 - eps
    end

    for a <- tiles, b <- tiles, a.n < b.n do
      overlap =
        max(0, min(a.x + a.w, b.x + b.w) - max(a.x, b.x)) *
          max(0, min(a.y + a.h, b.y + b.h) - max(a.y, b.y))

      assert overlap < eps, "tiles #{a.n} and #{b.n} overlap"
    end
  end

  test "#3,674,502 draws BlockFinal2's map" do
    map = Treemap.layout(txs())
    assert_tiles(map, txs())

    # 37,727 B over 10 transactions: 943 B at least.
    assert map.floor == 943
    assert_in_delta map.left, 13.46, 0.005

    # The open column first, kind order then block order, then the bracket's.
    assert Enum.map(map.tiles, &{&1.n, &1.kind}) == [
             {1, :coinbase},
             {2, :transparent},
             {4, :transparent},
             {5, :transparent},
             {6, :transparent},
             {7, :transparent},
             {8, :fully},
             {9, :migration},
             {10, :shielding},
             {3, :deshielding}
           ]

    # The board's left/top/width/height, in %.
    board = %{
      1 => {0, 0, 13.46, 16.67},
      2 => {0, 16.67, 13.46, 16.67},
      7 => {0, 83.33, 13.46, 16.67},
      8 => {13.46, 0, 21.8, 100},
      9 => {35.25, 0, 36.03, 100},
      10 => {71.28, 0, 28.72, 77.12},
      3 => {71.28, 77.12, 28.72, 22.88}
    }

    for t <- map.tiles, {x, y, w, h} = board[t.n] || {t.x, t.y, t.w, t.h} do
      for {got, want} <- [{t.x, x}, {t.y, y}, {t.w, w}, {t.h, h}],
          do: assert_in_delta(got, want, 0.01, "tx #{t.n}")
    end
  end

  test "deterministic: the same block lays out the same" do
    assert Treemap.layout(txs()) == Treemap.layout(txs())
  end

  test "1 to 250 transactions of any sizes fill the box, each at least the floor" do
    :rand.seed(:exsss, {8, 3_674_502, 250})

    coinbase = %{"vin" => [%{"coinbase" => "00"}], "vout" => [%{}]}
    transparent = %{"vin" => [%{"txid" => "f", "vout" => 0}], "vout" => [%{}]}
    shielded = %{"orchard" => %{"actions" => [%{}]}}

    for n <- [1, 2, 3, 7, 30, 120, 250] do
      txs =
        for i <- 1..n do
          shape = if i == 1, do: coinbase, else: Enum.random([transparent, shielded])
          Map.put(shape, "size", Enum.random([150, 240, 2_000, 9_000, 100_000, 1_500_000]))
        end

      assert_tiles(Treemap.layout(txs), txs)
    end
  end

  test "one side alone takes the whole box" do
    coinbase = %{"vin" => [%{"coinbase" => "00"}], "vout" => [%{}], "size" => 174}

    assert %{left: 100.0, tiles: [%{x: +0.0, y: +0.0, w: 100.0, h: 100.0}]} =
             Treemap.layout([coinbase])

    shielded = for s <- [9_000, 2_000], do: %{"orchard" => %{"actions" => [%{}]}, "size" => s}
    assert %{left: +0.0} = map = Treemap.layout(shielded)
    assert_tiles(map, shielded)
  end
end
