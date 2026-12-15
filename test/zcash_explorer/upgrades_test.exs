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
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 26_041_666}
      assert calls.() <= 25
    end

    test "finds a halving at the block after the tip" do
      {subsidy, _calls} = step(@tip + 1)
      assert Upgrades.next_halving(@tip, subsidy) == {@tip + 1, 26_041_666}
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
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 6_510_416}
    end

    test "is nil when nothing drops in range" do
      flat = fn _ -> {:ok, %{"totalblocksubsidy" => 0.52083333}} end
      assert Upgrades.next_halving(@tip, flat) == nil
    end

    test "is kept for a day, and searched again once the tip reaches it" do
      {subsidy, calls} = step(@halving)
      assert Upgrades.next_halving(@tip, subsidy) == {@halving, 26_041_666}
      searched = calls.()
      assert Upgrades.next_halving(@tip + 50, subsidy) == {@halving, 26_041_666}
      assert calls.() == searched
      assert {:ok, ttl} = Cachex.ttl(:app_cache, "next_halving")
      assert ttl > :timer.hours(23) and ttl <= :timer.hours(24)

      {later, _calls} = step(@halving + 5_040_000)
      assert Upgrades.next_halving(@halving, later) == {@halving + 5_040_000, 26_041_666}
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
    @heights [
      {"Overwinter", 347_500},
      {"Sapling", 419_200},
      {"Blossom", 653_600},
      {"Heartwood", 903_000},
      {"Canopy", 1_046_400},
      {"NU5", 1_687_104},
      {"NU6", 2_726_400},
      {"NU6.1", 3_146_400},
      {"NU6.2", 3_364_600},
      {"NU6.3", 3_428_143},
      {"NU7", 3_543_405}
    ]

    defp rows(extra) do
      for({name, h} <- @heights, do: %{name: name, height: h, status: :active}) ++ extra
    end

    # A label's text runs right from its tick, so labels in one row, and a dn
    # label and a dn2 tick right of it (it runs through the dn row), keep 8
    # points of a 900 px box apart: in a wider box they may be closer.
    defp assert_apart(tl) do
      for a <- tl.labels,
          b <- tl.labels,
          a.x < b.x,
          a.row == b.row or {a.row, b.row} == {"dn", "dn2"},
          do: assert((b.x - a.x) * tl.width >= 7_200, "#{b.name} is too close to #{a.name}")
    end

    test "places labels as on the board: the tip at 88%, NU8 without a height at 94%" do
      tl = PageView.timeline(rows([%{name: "NU8", height: nil, status: :not_scheduled}]), @tip)

      assert tl.axis == 88.0
      assert tl.width == 900

      assert Enum.map(tl.labels, &{&1.name, &1.x, &1.row}) == [
               {"Overwinter", 8.32, "up"},
               {"Sapling", 10.04, "dn2"},
               {"Blossom", 15.65, "dn"},
               {"Heartwood", 21.63, "up"},
               {"Canopy", 25.06, "dn2"},
               {"NU5", 40.4, "up"},
               {"NU6", 65.29, "up"},
               {"NU6.1", 75.35, "up"},
               {"NU6.2", 80.58, "dn2"},
               {"NU6.3", 82.1, "dn"},
               {"NU7", 84.86, "up"},
               {"NU8", 94, "up"}
             ]

      assert_apart(tl)
      assert tl.label =~ "to the tip at 3,674,520: Overwinter 347,500; Sapling 419,200;"
      assert tl.label =~ "NU7 3,543,405. NU8 has no height yet."
    end

    test "widens the box when no row has room, here for NU8 just past NU7" do
      tl = PageView.timeline(rows([%{name: "NU8", height: 3_685_000, status: :scheduled}]), @tip)
      # dn2 has 6.15 points (from NU6.3, in dn): 1,171 px gives them 72 px.
      assert %{name: "NU8", x: 88.25, row: "dn2"} = List.last(tl.labels)
      assert tl.width == 1_171
      assert_apart(tl)
    end

    test "keeps the tip at 88% and every label apart as the chain grows" do
      for tip <- [3_674_520, 3_759_999, 3_760_001, 4_000_000, 4_700_001, 6_600_000],
          nu8 <- [nil, 3_685_000, 4_700_001] do
        status =
          cond do
            nu8 == nil -> :not_scheduled
            nu8 <= tip -> :active
            true -> :scheduled
          end

        tl = PageView.timeline(rows([%{name: "NU8", height: nu8, status: status}]), tip)
        assert tl.axis <= 88.0
        assert Enum.all?(tl.labels, &(&1.x <= 94))
        assert_apart(tl)
      end
    end

    test "stops widening at 7,200 px, as on a regtest node with every upgrade at #1" do
      regtest =
        for name <- ~w(Overwinter Sapling Blossom Heartwood Canopy NU5),
            do: %{name: name, height: 1, status: :active}

      assert PageView.timeline(regtest, 10).width == 7_200
    end

    test "puts the highest scheduled height at 94%, past the tip" do
      tl = PageView.timeline(rows([%{name: "NU8", height: 4_500_000, status: :scheduled}]), @tip)
      assert %{name: "NU8", x: 94.0} = List.last(tl.labels)
      assert tl.axis == 76.76
      assert tl.label =~ "NU8 4,500,000 (scheduled)."
    end
  end
end
