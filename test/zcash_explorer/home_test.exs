defmodule ZcashExplorer.HomeTest do
  # The warmer and figures/0 use the StubNode and the shared :app_cache.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.RecentBlocks
  alias ZcashExplorer.Home
  alias ZcashExplorerWeb.StubNode

  @fixtures Path.expand("../fixtures", __DIR__)
  @tip 3_674_520

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()

  # getblockchaininfo at #3,674,520 (Dec 14, 2026), and zebra's upgrades to NU7.
  @metrics %{
    "blocks" => @tip,
    "difficulty" => 114_709_983.50297987,
    "size_on_disk" => 284_684_833_115,
    "chainSupply" => %{"chainValueZat" => 1_709_444_599_826_601},
    "valuePools" => [
      %{"id" => "transparent", "chainValueZat" => 1_207_984_858_905_016},
      %{"id" => "sprout", "chainValueZat" => 1_222_421_094_946},
      %{"id" => "sapling", "chainValueZat" => 25_615_418_115_235},
      %{"id" => "orchard", "chainValueZat" => 24_382_885_261_078},
      %{"id" => "lockbox", "chainValueZat" => 8_263_318_618_884},
      %{"id" => "ironwood", "chainValueZat" => 441_975_697_831_442}
    ],
    "upgrades" => %{
      "c2d6d0b4" => %{"name" => "NU5", "activationheight" => 1_687_104, "status" => "active"},
      "replay-NU6.3" => %{
        "name" => "NU6.3",
        "activationheight" => 3_428_143,
        "status" => "active"
      },
      "replay-NU7" => %{"name" => "NU7", "activationheight" => 3_543_405, "status" => "active"}
    }
  }

  # getblock(3428143, 1). The activation block's own pools were not captured:
  # these chain values are the Dec 14 data pack's sample at #3,425,688 (Jul 26,
  # 2026), the board's "Jul 26 · 3.77M".
  @nu63 %{
    "height" => 3_428_143,
    "hash" => String.duplicate("0", 64),
    "confirmations" => @tip - 3_428_143 + 1,
    "time" => 1_785_062_010,
    "tx" => [],
    "valuePools" => [
      %{"id" => "transparent", "chainValue" => 12_407_189.8565546},
      %{"id" => "sprout", "chainValue" => 22_762.14566914},
      %{"id" => "sapling", "chainValue" => 591_841.05205375},
      %{"id" => "orchard", "chainValue" => 3_768_110.73626731},
      %{"id" => "lockbox", "chainValue" => 52_366.6875},
      %{"id" => "ironwood", "chainValue" => 0.0}
    ]
  }

  # Heights and times of #3,674,520 down to #3,674,500 (Dec 14, 2026).
  @times [
    1_797_215_869,
    1_797_215_863,
    1_797_215_852,
    1_797_215_772,
    1_797_215_744,
    1_797_215_724,
    1_797_215_707,
    1_797_215_638,
    1_797_215_619,
    1_797_215_610,
    1_797_215_604,
    1_797_215_600,
    1_797_215_585,
    1_797_215_557,
    1_797_215_542,
    1_797_215_541,
    1_797_215_525,
    1_797_215_484,
    1_797_215_428,
    1_797_215_370,
    1_797_215_362
  ]

  defp window,
    do: for({t, i} <- Enum.with_index(@times), do: %{"height" => @tip - i, "time" => t})

  # #3,674,502 as RecentBlocks keeps it, from the node's answers in the fixtures.
  defp slim_3674502 do
    block = fixture("block/getblock_3674502.json")
    RecentBlocks.slim(Map.put(block, "tx", for(t <- block["tx"], do: fixture("tx/#{t}.json"))))
  end

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  describe "latest_by_kind/1" do
    test "gives the newest example of each kind, newest first, without the coinbase" do
      dfed = fixture("tx/dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973.json")
      newer = RecentBlocks.slim(%{"height" => 3_674_503, "tx" => [dfed]})

      latest = Home.latest_by_kind([newer, slim_3674502()])

      assert Enum.map(latest, &{&1["kind"], &1["height"]}) == [
               deshielding: 3_674_503,
               transparent: 3_674_502,
               fully: 3_674_502,
               migration: 3_674_502,
               shielding: 3_674_502
             ]

      assert hd(latest)["txid"] == dfed["txid"]
      assert Home.latest_by_kind([]) == []
    end
  end

  describe "mix/1" do
    test "counts non-coinbase transactions by kind and the share that touched a shielded pool" do
      # The board's drawing: 4,266 non-coinbase transactions (7,722 with the
      # coinbases), 2,097 of them touched a shielded pool.
      board = %{
        "kinds" => %{
          coinbase: 3_456,
          transparent: 2_169,
          fully: 644,
          deshielding: 771,
          shielding: 478,
          mixed: 204
        }
      }

      assert Home.mix([board]) == %{
               blocks: 1,
               total: 4_266,
               shielded: 2_097,
               share: "49.2%",
               kinds: [
                 fully: 644,
                 migration: 0,
                 shielding: 478,
                 deshielding: 771,
                 mixed: 204,
                 transparent: 2_169
               ]
             }
    end

    test "sums the window's blocks; a window of coinbases only has no share" do
      mix = Home.mix([slim_3674502(), %{"kinds" => %{coinbase: 1, transparent: 1}}])
      assert %{blocks: 2, total: 10, shielded: 4, share: "40.0%"} = mix

      assert %{total: 0, share: nil} = Home.mix([%{"kinds" => %{coinbase: 1}}])
    end
  end

  describe "interval/1" do
    test "gives the mean and median of the window's 20 intervals" do
      # 507 s over 20 intervals; the middle two are 16 and 17 s.
      assert Home.interval(window()) == %{count: 20, mean: 25.4, median: 16.5}
    end

    test "skips a gap in the window, and needs two consecutive blocks" do
      [a, b, c | _] = window()
      assert Home.interval([a, c]) == nil
      assert Home.interval([a, b]) == %{count: 1, mean: 6.0, median: 6.0}
      assert Home.interval([]) == nil
    end
  end

  describe "privacy/1" do
    test "gives the shielded share of the supply" do
      assert %{
               supply: 1_709_444_599_826_601,
               shielded: 493_196_422_302_701,
               share: "28.85%",
               pools: [{"transparent", 1_207_984_858_905_016} | _]
             } = Home.privacy(@metrics)

      assert Home.privacy(%{}) == nil
    end

    test "says what the protocol holds outside the supply, when zebra reports it" do
      assert Home.privacy(@metrics).removed == nil

      # getblockchaininfo's nsmValueBalance on Dec 17, 2026
      nsm = %{"id" => "nsm", "chainValue" => 417.21828582, "chainValueZat" => 41_721_828_582}
      assert Home.privacy(Map.put(@metrics, "nsmValueBalance", nsm)).removed == 41_721_828_582
    end

    test "leaves out a pool that is empty and not monitored, keeps one that holds value" do
      # zebra 8.0.0 adds {"id": "fdldf", "chainValueZat": 0, "monitored": false}.
      fdldf = %{"id" => "fdldf", "chainValue" => 0.0, "chainValueZat" => 0, "monitored" => false}
      with_fdldf = Map.update!(@metrics, "valuePools", &(&1 ++ [fdldf]))

      assert Home.privacy(with_fdldf) == Home.privacy(@metrics)
      refute List.keymember?(Home.privacy(with_fdldf).pools, "fdldf", 0)

      holding = %{fdldf | "chainValue" => 1.0, "chainValueZat" => 100_000_000}
      pools = Home.privacy(Map.update!(@metrics, "valuePools", &(&1 ++ [holding]))).pools
      assert List.last(pools) == {"fdldf", 100_000_000}

      # a monitored pool is listed even when empty
      monitored = %{fdldf | "monitored" => true}
      pools = Home.privacy(Map.update!(@metrics, "valuePools", &(&1 ++ [monitored]))).pools
      assert List.last(pools) == {"fdldf", 0}
    end
  end

  describe "since_nu63/2" do
    test "compares Orchard at NU6.3 with the tip" do
      assert Home.since_nu63(@nu63, @metrics) == %{
               height: 3_428_143,
               time: 1_785_062_010,
               then: 376_811_073_626_731,
               now: 24_382_885_261_078,
               change: "−93.5%"
             }
    end

    test "is not available without the activation block or the tip's pools" do
      assert Home.since_nu63(nil, @metrics) == nil
      assert Home.since_nu63(@nu63, %{}) == nil
      assert Home.since_nu63(%{"valuePools" => []}, @metrics) == nil
    end
  end

  test "new_coins/1 splits getblocksubsidy at the tip, on both sides of NU8" do
    subsidy = fixture("block/getblocksubsidy_3674502.json")

    assert %{height: @tip, total: 52_083_333, rows: rows} = Home.new_coins({@tip, subsidy})

    assert for(r <- rows, do: {r.name, r.zat}) == [
             {"Miner", 41_666_668},
             {"Zcash Community Grants", 4_166_666},
             {"Lockbox", 6_249_999}
           ]

    # zebra 8.0.0 on mainnet: the last block before NU8, then NU8's first
    before = fixture("block/getblocksubsidy_3684999.json")
    assert %{rows: ^rows} = Home.new_coins({3_684_999, before})

    assert %{total: 52_083_333, rows: rows} =
             Home.new_coins({3_685_000, fixture("block/getblocksubsidy_3685000.json")})

    assert for(r <- rows, do: {r.name, r.zat, r[:pool]}) == [
             {"Miner", 41_666_668, nil},
             {"Lockbox", 6_249_999, "lockbox"},
             {"Future Dev and Legal Defense Fund", 4_166_666, "fdldf"}
           ]

    assert Home.new_coins(nil) == nil
  end

  test "next_halving/2 drops a cached halving the tip has reached" do
    halving = {6_132_390, 26_041_666, 52_083_333}
    assert Home.next_halving(halving, @tip) == halving
    assert Home.next_halving(halving, 6_132_390) == nil
    assert Home.next_halving(nil, @tip) == nil
  end

  test "next_upgrade/1 is NU8 while zebra lists no height for it, then none once it is active" do
    assert Home.next_upgrade(@metrics) == %{name: "NU8", height: nil, status: :not_scheduled}
    assert Home.next_upgrade(%{}) == nil

    nu8 = %{"name" => "NU8", "activationheight" => 3_685_000, "status" => "active"}
    assert Home.next_upgrade(put_in(@metrics, ["upgrades", "42e13092"], nu8)) == :none
  end

  describe "the warmer" do
    setup do
      Cachex.put(:app_cache, "metrics", @metrics)
      :ok
    end

    defp warm, do: Home.execute({})

    test "caches the subsidy at the tip and NU6.3's pools, once the block is final" do
      subsidy = fixture("block/getblocksubsidy_3674502.json")
      StubNode.serve([], [@nu63], subsidy)

      assert {:ok, pairs} = warm()
      assert {"subsidy", {@tip, subsidy}} in pairs
      assert {"nu63_pools", Map.take(@nu63, ~w(height time valuePools))} in pairs
      assert_received {:rpc, "getblock", ["3428143", 1]}

      # kept: the next run rewrites it without asking again
      Cachex.put_many(:app_cache, pairs)
      assert {:ok, again} = warm()
      assert List.keyfind(again, "nu63_pools", 0) == List.keyfind(pairs, "nu63_pools", 0)
      refute_received {:rpc, "getblock", _}
    end

    test "does not keep an activation block inside the reorg window" do
      StubNode.serve([], [%{@nu63 | "confirmations" => 99}])
      assert {:ok, pairs} = warm()
      refute List.keyfind(pairs, "nu63_pools", 0)
    end

    test "keeps the activation block at exactly 100 confirmations" do
      StubNode.serve([], [%{@nu63 | "confirmations" => 100}])
      assert {:ok, pairs} = warm()
      assert List.keyfind(pairs, "nu63_pools", 0)
    end

    test "runs again after 5 s until the subsidy is in, then every minute" do
      assert Home.interval() == 5_000
      Cachex.put(:app_cache, "subsidy", {@tip, %{}})
      assert Home.interval() == 60_000
    end

    test "waits for the metrics" do
      Cachex.del(:app_cache, "metrics")
      assert warm() == :ignore
    end
  end

  test "figures/0 reads a warm cache and calls no node" do
    StubNode.serve([])

    Cachex.put_many(:app_cache, [
      {"metrics", @metrics},
      {"recent_blocks",
       Enum.map(window(), &if(&1["height"] == 3_674_502, do: slim_3674502(), else: &1))},
      {"networksolps", 36_935_868_762},
      {"subsidy", {@tip, fixture("block/getblocksubsidy_3674502.json")}},
      {"next_halving", {6_132_390, 26_041_666, 52_083_333}},
      {"nu63_pools", Map.take(@nu63, ~w(height time valuePools))},
      {"post_quantum", %{"height" => 3_674_421, "final" => 3_674_421, "coins" => %{"t:0" => 7}}}
    ])

    figures = Home.figures()
    assert figures.post_quantum == %{zat: 7, coins: 1, height: 3_674_421}

    assert Enum.all?(figures, fn {_name, value} -> value not in [nil, []] end)
    assert figures.hashrate == 36_935_868_762
    assert figures.since_nu63.change == "−93.5%"
    assert figures.interval.count == 20
    refute_received {:rpc, _, _}
  end
end
