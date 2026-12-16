defmodule ZcashExplorer.UpgradesTest do
  # The cached functions use :app_cache, which other test modules fill too.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Upgrades
  alias ZcashExplorerWeb.PageView

  @tip 3_674_520
  @halving 6_132_390

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  # getblocksubsidy with one step down at `at`, counting its calls. The courier
  # runs the search in another process, so the count is a shared counter.
  defp step(at, before \\ 0.52083333, after_it \\ 0.26041666) do
    calls = :counters.new(1, [])

    subsidy = fn height ->
      :counters.add(calls, 1, 1)
      {:ok, %{"totalblocksubsidy" => if(height < at, do: before, else: after_it)}}
    end

    {subsidy, fn -> :counters.get(calls, 1) end}
  end

  describe "next_halving/2" do
    test "finds the exact height in at most 25 calls" do
      {subsidy, calls} = step(@halving)
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 26_041_666, 52_083_333}
      assert calls.() <= 25
    end

    test "finds a halving at the block after the tip" do
      {subsidy, _calls} = step(@tip + 1)
      assert Upgrades.next_halving(@tip, subsidy) == {@tip + 1, 26_041_666, 52_083_333}
    end

    test "is nil when the node errors, at the start or mid-search" do
      assert Upgrades.next_halving(@tip, fn _ -> {:error, "connection refused"} end) == nil

      {subsidy, _calls} = step(@halving)

      flaky = fn h ->
        if abs(h - @halving) < 1_000_000, do: {:error, "timeout"}, else: subsidy.(h)
      end

      assert Upgrades.next_halving(@tip, flaky) == nil
      assert {:ok, nil} = Cachex.get(:app_cache, "next_halving")
    end

    test "rounds the node's ZEC to zats" do
      # 0.06510416 * 100_000_000 is 6510415.999999999 as a float.
      {subsidy, _calls} = step(@halving, 0.13020833, 0.06510416)
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 6_510_416, 13_020_833}
    end

    test "is nil when nothing drops in range" do
      flat = fn _ -> {:ok, %{"totalblocksubsidy" => 0.52083333}} end
      assert Upgrades.next_halving(@tip, flat) == nil
    end

    test "is kept for a day, and searched again once the tip reaches it" do
      {subsidy, calls} = step(@halving)
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 26_041_666, 52_083_333}
      searched = calls.()
      assert Upgrades.next_halving(@tip + 50, subsidy) == {@halving, 26_041_666, 52_083_333}
      assert calls.() == searched
      assert {:ok, ttl} = Cachex.ttl(:app_cache, "next_halving")
      assert ttl > :timer.hours(23) and ttl <= :timer.hours(24)

      {later, _calls} = step(@halving + 5_040_000)

      assert Upgrades.next_halving(@halving, later) ==
               {@halving + 5_040_000, 26_041_666, 52_083_333}
    end
  end

  describe "activation_time/3" do
    test "keeps a final block's time with no expiry, asking with the height as a string" do
      header = fn "347500" -> {:ok, %{"time" => 1_529_971_200}} end
      assert Upgrades.activation_time(347_500, @tip, header) == 1_529_971_200
      assert {:ok, 1_529_971_200} = Cachex.get(:app_cache, "upgrade_time:347500")
      assert {:ok, nil} = Cachex.ttl(:app_cache, "upgrade_time:347500")

      assert Upgrades.activation_time(347_500, @tip, fn _ -> {:error, "asked again"} end) ==
               1_529_971_200
    end

    test "does not keep a block inside the reorg window" do
      header = fn _ -> {:ok, %{"time" => 1_793_923_200}} end
      # 99 confirmations
      assert Upgrades.activation_time(3_543_405, 3_543_503, header) == 1_793_923_200
      assert {:ok, nil} = Cachex.get(:app_cache, "upgrade_time:3543405")
      # 100
      assert Upgrades.activation_time(3_543_405, 3_543_504, header) == 1_793_923_200
      assert {:ok, 1_793_923_200} = Cachex.get(:app_cache, "upgrade_time:3543405")
    end

    test "keeps nothing when the node errors, and never asks above the tip" do
      assert Upgrades.activation_time(347_500, @tip, fn _ -> {:error, "not found"} end) == nil
      assert {:ok, nil} = Cachex.get(:app_cache, "upgrade_time:347500")

      parent = self()
      header = fn h -> send(parent, {:asked, h}) && {:ok, %{"time" => 1}} end
      assert Upgrades.activation_time(@tip + 1, @tip, header) == nil
      refute_received {:asked, _}
    end
  end

  test "list/1 sorts by height whatever the keys, and adds NU8 until zebra lists it" do
    # zebra's keys are branch ids; the replay node's are "replay-<name>". Both
    # sort apart from the heights.
    upgrades = %{
      "replay-Sapling" => %{
        "name" => "Sapling",
        "activationheight" => 419_200,
        "status" => "active"
      },
      "replay-NU7" => %{"name" => "NU7", "activationheight" => 3_543_405, "status" => "active"},
      "5ba81b19" => %{"name" => "Overwinter", "activationheight" => 347_500, "status" => "active"},
      "replay-Blossom" => %{
        "name" => "Blossom",
        "activationheight" => 653_600,
        "status" => "active"
      }
    }

    assert [
             %{name: "Overwinter", height: 347_500, status: :active},
             %{name: "Sapling"},
             %{name: "Blossom"},
             %{name: "NU7"},
             %{name: "NU8", height: nil, status: :not_scheduled}
           ] = Upgrades.list(%{"upgrades" => upgrades})

    scheduled =
      Map.put(upgrades, "ffffffff", %{
        "name" => "NU8",
        "activationheight" => 3_700_000,
        "status" => "pending"
      })

    assert [_, _, _, _, %{name: "NU8", height: 3_700_000, status: :scheduled}] =
             Upgrades.list(%{"upgrades" => scheduled})
  end

  test "estimate/3 counts 25 s per block from the tip's time" do
    assert Upgrades.estimate(@halving, @tip, 1_797_215_869) == 1_858_662_619
    assert Upgrades.estimate(@tip, @tip, 1_797_215_869) == 1_797_215_869
  end

  test "month_phrase/1 splits a month into thirds" do
    at =
      &(&1
        |> NaiveDateTime.new!(~T[12:00:00])
        |> DateTime.from_naive!("Etc/UTC")
        |> DateTime.to_unix())

    assert Upgrades.month_phrase(at.(~D[2028-11-01])) == "early Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-11-10])) == "early Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-11-11])) == "mid Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-11-20])) == "mid Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-11-21])) == "late Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-11-30])) == "late Nov 2028"
    assert Upgrades.month_phrase(at.(~D[2028-02-29])) == "late Feb 2028"
    assert Upgrades.month_phrase(1_858_662_619) == "late Nov 2028"
  end

  describe "the timeline" do
    # Each upgrade with its activation block's time (00:00 UTC that day).
    @heights [
      {"Overwinter", 347_500, 1_529_971_200},
      {"Sapling", 419_200, 1_540_771_200},
      {"Blossom", 653_600, 1_576_022_400},
      {"Heartwood", 903_000, 1_594_857_600},
      {"Canopy", 1_046_400, 1_605_657_600},
      {"NU5", 1_687_104, 1_653_955_200},
      {"NU6", 2_726_400, 1_732_320_000},
      {"NU6.1", 3_146_400, 1_763_942_400},
      {"NU6.2", 3_364_600, 1_780_444_800},
      {"NU6.3", 3_428_143, 1_785_196_800},
      {"NU7", 3_543_405, 1_793_923_200}
    ]
    @tip_time 1_797_215_869
    @tbd %{name: "NU8", height: nil, status: :not_scheduled, time: nil}

    defp rows(extra) do
      for({name, h, t} <- @heights, do: %{name: name, height: h, status: :active, time: t}) ++
        extra
    end

    # At the box's width, in px: labels on one level keep 88 apart; a far
    # tick, which runs down through the near level, keeps 80 right of a near
    # label (its text); a tick below the axis keeps 16 off a ruler label.
    defp assert_apart(tl) do
      px = &(&1 * tl.width / 100)

      for a <- tl.labels, b <- tl.labels, a.x <= b.x, a != b do
        if a.level == b.level,
          do: assert(px.(b.x - a.x) >= 88 - 0.01, "#{b.name} is too close to #{a.name}")

        if {a.level, b.level} == {:near, :far},
          do: assert(px.(b.x - a.x) >= 80 - 0.01, "#{b.name}'s tick crosses #{a.name}")
      end

      for %{level: :below} = l <- tl.labels,
          {t, _text} <- tl.ticks,
          t > 0,
          do: assert(abs(px.(l.x - t)) >= 16 - 0.01, "#{l.name} crosses a ruler label")
    end

    defp levels(tl), do: Map.new(tl.labels, &{&1.name, &1.level})

    test "draws the board: the tip at 92%, NU8 past the break, 2026 bracketed" do
      tl = PageView.timeline(rows([@tbd]), @tip, @tip_time)

      # An axis of 3,994,043 blocks: the board's 4M, with the tip at 92%.
      assert tl.m == 3.994043
      assert tl.axis == 92.0
      assert tl.brk
      assert tl.width == 1_180
      assert tl.ticks == [{0.0, "0"}, {25.037, "1M"}, {50.075, "2M"}, {75.112, "3M"}]
      assert tl.year == %{year: 2026, x: 84.24, x2: 88.717, mid: 86.478}

      # The board's x positions; the tip below the axis, NU8 far above it.
      assert %{name: "Overwinter", x: 8.7} = hd(tl.labels)

      assert %{name: "Tip", height: @tip, x: 92.0, level: :below, time: @tip_time} =
               Enum.find(tl.labels, &(&1.name == "Tip"))

      assert %{x: 96, level: :far, kind: :tbd} = Enum.find(tl.labels, &(&1.name == "NU8"))
      assert %{"NU6.2" => :below, "NU6.3" => :far, "NU7" => :near} = levels(tl)
      assert_apart(tl)

      assert tl.label =~ "from genesis: Overwinter 347,500; Sapling 419,200;"
      assert tl.label =~ "NU7 3,543,405. The tip is at 3,674,520. NU8 has no height yet"
    end

    test "widens the box when no level has room, here for NU8 just past the tip" do
      nu8 = %{name: "NU8", height: 3_685_000, status: :scheduled, time: nil}
      tl = PageView.timeline(rows([nu8]), @tip, @tip_time)

      refute tl.brk
      # NU8 is the top height now, at 92%; the tip just left of it.
      assert %{x: 92.0, kind: :scheduled} = Enum.find(tl.labels, &(&1.name == "NU8"))
      assert tl.axis == 91.738
      assert tl.width > 1_180
      assert_apart(tl)
    end

    test "keeps every height at or under 92% and every label apart as the chain grows" do
      for tip <- [3_674_520, 3_679_999, 3_680_001, 4_000_000, 4_700_001, 6_600_000],
          nu8 <- [nil, 3_685_000, 4_700_001] do
        status =
          cond do
            nu8 == nil -> :not_scheduled
            nu8 <= tip -> :active
            true -> :scheduled
          end

        tl = PageView.timeline(rows([%{@tbd | height: nu8, status: status}]), tip, @tip_time)
        assert Enum.all?(tl.labels, &(&1.kind == :tbd or &1.x <= 92))
        assert tl.width < 7_080
        assert_apart(tl)
      end
    end

    test "stops widening at 7,080 px, as on a regtest node with every upgrade at #1" do
      regtest =
        for name <- ~w(Overwinter Sapling Blossom Heartwood Canopy NU5),
            do: %{name: name, height: 1, status: :active, time: 1}

      assert PageView.timeline(regtest, 10, nil).width == 7_080
    end

    test "brackets the latest year only when every activation has its time" do
      undated = List.update_at(rows([@tbd]), 3, &%{&1 | time: nil})
      assert PageView.timeline(undated, @tip, @tip_time).year == nil
    end
  end

  describe "the headings" do
    defp dated(names_years) do
      for {name, year} <- names_years do
        time = DateTime.new!(Date.new!(year, 6, 1), ~T[00:00:00]) |> DateTime.to_unix()
        %{name: name, height: 1, status: :active, time: time}
      end
    end

    test "count the activations of the latest year, in words" do
      rows = dated(for {n, i} <- Enum.with_index(~w(A B C D E F G H)), do: {n, 2018 + div(i, 3)})
      # 2018: A B C; 2019: D E F; 2020: G H
      assert PageView.tl_heading(rows) == "Two of the eight activations landed in 2020"
      assert PageView.tl_heading(dated(a: 2026, b: 2026)) == "Both activations landed in 2026"
      assert PageView.tl_heading(dated(a: 2026)) == "One activation, in 2026"

      undated = List.update_at(rows, 0, &%{&1 | time: nil})
      assert PageView.tl_heading(undated) == "Eight activations by height"

      scheduled = %{name: "NU8", height: 9, status: :scheduled, time: 0}
      assert PageView.tl_heading(rows ++ [scheduled]) =~ "of the eight"
    end

    test "say how many upgrades are active" do
      assert PageView.active_sentence(dated(a: 2026), "mainnet") ==
               "One upgrade is active on mainnet."

      eleven = dated(for i <- 1..11, do: {i, 2020})

      assert PageView.active_sentence(eleven, "testnet") ==
               "Eleven upgrades are active on testnet."

      assert PageView.words(21) == "21"
    end
  end
end
