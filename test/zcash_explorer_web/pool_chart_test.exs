defmodule ZcashExplorerWeb.PoolChartTest do
  use ExUnit.Case, async: true

  alias ZcashExplorerWeb.PoolChart

  @zec 100_000_000

  # Two shielded pools and the transparent one, in whole ZEC.
  defp sample(time, ironwood, orchard, transparent) do
    pools = [
      {"transparent", transparent * @zec},
      {"orchard", orchard * @zec},
      {"ironwood", ironwood * @zec}
    ]

    shielded = (ironwood + orchard) * @zec
    supply = shielded + transparent * @zec

    %{
      time: time,
      pools: pools,
      shielded: shielded,
      supply: supply,
      share: ZcashExplorer.Format.percent(shielded, supply)
    }
  end

  defp chart do
    history = [
      {1_000, sample(10, 1_000_000, 3_000_000, 12_000_000)},
      {2_000, sample(20, 2_000_000, 2_000_000, 12_000_000)}
    ]

    upgrades = [
      %{name: "NU7", height: 500, status: :active},
      %{name: "NU8", height: 2_500, status: :active},
      %{name: "NU9", height: 2_900, status: :scheduled}
    ]

    PoolChart.build(history, 3_000, sample(nil, 4_000_000, 500_000, 13_500_000), 30, upgrades)
  end

  test "stacks the shielded pools, the largest now at the bottom, on an axis that holds them" do
    %{stack: %{ticks: ticks, bands: [ironwood, orchard]}} = chart()

    # 4.5M at most: lines every 1M up to 5M, the top at y 0
    assert Enum.map(ticks, &elem(&1, 0)) == ~w(0 1M 2M 3M 4M 5M)
    assert List.first(ticks) == {"0", 100.0}
    assert List.last(ticks) == {"5M", 0.0}

    # Ironwood from the floor: 1M, 2M, 4M of 5M at x 0, 50, 100, and back along the floor
    assert ironwood.id == "ironwood"

    assert ironwood.clip ==
             "polygon(0.00% 80.00%,50.00% 60.00%,100.00% 20.00%,100.00% 100.00%,50.00% 100.00%,0.00% 100.00%)"

    assert ironwood.zat == 4_000_000 * @zec
    assert ironwood.mid == 60.0
    assert ironwood.tall == 80.0

    # Orchard on top of it: its floor is Ironwood's top
    assert orchard.clip ==
             "polygon(0.00% 20.00%,50.00% 20.00%,100.00% 10.00%,100.00% 20.00%,50.00% 60.00%,0.00% 80.00%)"

    assert orchard.tall == 10.0
  end

  test "draws the shielded share on whole percents around it, and names the first and the last" do
    %{share: share, from: 10} = chart()

    # 25.00%, 25.00%, 25.00%: the axis still spans a point
    assert share.ticks == [{"26%", 0.0}, {"25%", 100.0}]
    assert share.d == "M0.00 100.00L50.00 100.00L100.00 100.00"
    assert share.first == {"25.00%", 100.0}
    assert share.now == {"25.00%", 100.0}
  end

  test "marks the upgrades activated inside the chart, and dates the x axis" do
    %{marks: marks, dates: dates, points: points} = chart()

    assert marks == [%{name: "NU8", height: 2_500, x: 75.0}]
    assert dates == [{10, 0.0}]
    assert [{1_000, _}, {2_000, _}, {3_000, %{time: 30}}] = points
  end
end
