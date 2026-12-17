defmodule ZcashExplorer.Blocks.RewardTest do
  # Reward.at/2 caches in :app_cache, which other test modules fill too.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.Reward

  @fixtures Path.expand("../fixtures", __DIR__)
  # mainnet #3,685,000's coinbase, the first after NU8 (a v7 one)
  @nu8_coinbase "tx/v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df.json"
  @coinbase "2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789"

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()

  # Block #3,674,502 as the node answers it; `block` changes getblock's answer.
  defp node_3674502(block \\ & &1) do
    fn
      :getblocksubsidy, [3_674_502] -> {:ok, fixture("block/getblocksubsidy_3674502.json")}
      :getblock, [3_674_502, 1] -> {:ok, block.(fixture("block/getblock_3674502.json"))}
      :getrawtransaction, [@coinbase, 1] -> {:ok, fixture("tx/#{@coinbase}.json")}
    end
  end

  # A block of another era, built in zebra's shapes: its coinbase pays the
  # miner its subsidy plus `fees` and each funding stream; its circulating
  # pools grow by the subsidy paid out, less the fees ZIP 235 `removed` from
  # supply (from NU7 on).
  defp node(height, subsidy, fees, removed \\ 0) do
    streams = subsidy["fundingstreams"] || []
    lockbox = Enum.sum(for s <- subsidy["lockboxstreams"] || [], do: s["valueZat"])
    miner = round(subsidy["miner"] * 100_000_000)
    founders = for z <- [round((subsidy["founders"] || 0) * 100_000_000)], z > 0, do: z
    paid = miner + fees + Enum.sum(for s <- streams, do: s["valueZat"]) + Enum.sum(founders)

    coinbase = %{
      "height" => height,
      "vin" => [%{"coinbase" => "00", "sequence" => 4_294_967_295}],
      "vout" =>
        for(
          {value, n} <-
            Enum.with_index([miner + fees | Enum.map(streams, & &1["valueZat"])] ++ founders),
          do: %{"n" => n, "valueZat" => value}
        )
    }

    block = %{
      "height" => height,
      "confirmations" => 1_000_000,
      "tx" => ["cb"],
      "valuePools" => [
        %{"id" => "transparent", "valueDeltaZat" => paid - fees - removed - 3_000},
        %{"id" => "sapling", "valueDeltaZat" => 3_000},
        %{"id" => "lockbox", "valueDeltaZat" => lockbox}
      ]
    }

    fn
      :getblocksubsidy, [^height] -> {:ok, subsidy}
      :getblock, [^height, 1] -> {:ok, block}
      :getrawtransaction, ["cb", 1] -> {:ok, coinbase}
    end
  end

  test "block #3,674,502: subsidy rows, and fees from the coinbase identity" do
    assert Reward.at(3_674_502, node_3674502()) == %{
             rows: [
               %{to: :miner, name: "Miner", zat: 41_666_668},
               %{
                 to: :stream,
                 name: "Zcash Community Grants",
                 zat: 4_166_666,
                 address: "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG",
                 zip: 1015
               },
               %{to: :lockbox, name: "Lockbox", zat: 6_249_999, pool: "lockbox", zip: 1015}
             ],
             subsidy: 52_083_333,
             coinbase: 45_882_094,
             # The sum of the ten transactions' fees (fee_test), and its ZIP 235 split.
             fees: 121_900,
             miner_fees: 48_760,
             removed: 73_140,
             # 45,882,094 = 41,666,668 subsidy + 48,760 (40% of 121,900) + 4,166,666 ZCG
             adds_up: true
           }
  end

  test "ZIP 235 is mainnet's from its NU7 height; another network's NU7 is not known here" do
    assert Reward.zip235?(3_543_405)
    assert Reward.zip235?(nil)
    refute Reward.zip235?(3_543_404)

    config = Application.get_env(:zcash_explorer, Zcashex)
    on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)
    Application.put_env(:zcash_explorer, Zcashex, Keyword.put(config, :zcash_network, "testnet"))

    refute Reward.zip235?(4_000_000)
    refute Reward.zip235?(nil)
    # Nor is the miner's due share, so whether the coinbase adds up.
    assert %{removed: nil, fees: 121_900, adds_up: nil} = Reward.at(3_674_502, node_3674502())
  end

  test "below the first halving zebra errors, and there is no reward" do
    founders = fn :getblocksubsidy, [1_000_000] ->
      {:error,
       "Zebra does not support founders' reward subsidies, use a block height that is after the first halving"}
    end

    assert Reward.at(1_000_000, founders) == nil
    assert {:ok, nil} = Cachex.get(:app_cache, "reward:1000000")
  end

  test "zebra's founders' reward error, through the node: no reward, nothing else asked" do
    ZcashExplorerWeb.StubNode.serve([])

    assert Reward.at(1_046_399) == nil
    assert_received {:rpc, "getblocksubsidy", [1_046_399]}
    refute_received {:rpc, "getblock", _params}
  end

  test "a founders' reward getblocksubsidy lists (zcashd's shape) is a row the coinbase pays" do
    # zebra answers 0 (it errors at these heights); zcashd lists the 20%.
    subsidy = %{"miner" => 10.0, "founders" => 2.5, "totalblocksubsidy" => 12.5}
    reward = Reward.at(500_000, node(500_000, subsidy, 20_000))

    assert Enum.map(reward.rows, &{&1.to, &1.zat}) == [
             {:miner, 1_000_000_000},
             {:founders, 250_000_000}
           ]

    assert %{coinbase: 1_250_020_000, fees: 20_000, miner_fees: 20_000, adds_up: true} = reward
  end

  test "the coinbase does not add up when the miner kept more than its 40%" do
    greedy = node_3674502()

    rpc = fn
      :getrawtransaction, args ->
        {:ok, tx} = greedy.(:getrawtransaction, args)
        {:ok, update_in(tx, ["vout", Access.at(0), "valueZat"], &(&1 + 73_140))}

      method, args ->
        greedy.(method, args)
    end

    # It claimed all 121,900 zats of fees; the pools say so too.
    deltas = fn block ->
      update_in(
        block,
        ["valuePools", Access.filter(&(&1["id"] == "transparent")), "valueDeltaZat"],
        &(&1 + 73_140)
      )
    end

    rpc = fn
      :getblock, args -> {:ok, deltas.(elem(greedy.(:getblock, args), 1))}
      method, args -> rpc.(method, args)
    end

    assert %{fees: 121_900, miner_fees: 121_900, removed: 0, adds_up: false} =
             Reward.at(3_674_502, rpc)
  end

  test "Canopy era: three funding streams, every fee to the miner" do
    # zebra's mainnet answer between Canopy and NU6 (snapshot get_block_subsidy_tip_height).
    subsidy = %{
      "fundingstreams" => [
        %{
          "recipient" => "Electric Coin Company",
          "value" => 0.21875,
          "valueZat" => 21_875_000,
          "address" => "t3UCKW2LrHFqPMQFEbZn6FpjqnhAAbfpMYR"
        },
        %{
          "recipient" => "Zcash Foundation",
          "value" => 0.15625,
          "valueZat" => 15_625_000,
          "address" => "t3dvVE3SQEi7kqNzwrfNePxZ1d4hUyztBA1"
        },
        %{
          "recipient" => "Major Grants",
          "value" => 0.25,
          "valueZat" => 25_000_000,
          "address" => "t3XyYW8yBFRuMnfvm5KLGFbEVz25kckZXym"
        }
      ],
      "miner" => 2.5,
      "founders" => 0.0,
      "fundingstreamstotal" => 0.625,
      "lockboxtotal" => 0.0,
      "totalblocksubsidy" => 3.125
    }

    reward = Reward.at(1_500_000, node(1_500_000, subsidy, 10_000))

    assert Enum.map(reward.rows, &{&1.name, &1.zat}) == [
             {"Miner", 250_000_000},
             {"Electric Coin Company", 21_875_000},
             {"Zcash Foundation", 15_625_000},
             {"Major Grants", 25_000_000}
           ]

    assert %{
             subsidy: 312_500_000,
             coinbase: 312_510_000,
             fees: 10_000,
             miner_fees: 10_000,
             removed: nil
           } =
             reward
  end

  test "NU6 era: Zcash Community Grants and the Lockbox, no ZIP 235 yet" do
    # zebra's answer after NU6 (snapshot get_block_subsidy_future_nu6_height),
    # at mainnet's NU6 subsidy of 1.5625 ZEC; the address is the one captured
    # at the tip.
    subsidy = %{
      "fundingstreams" => [
        %{
          "recipient" => "Zcash Community Grants NU6",
          "value" => 0.125,
          "valueZat" => 12_500_000,
          "address" => "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG"
        }
      ],
      "lockboxstreams" => [
        %{"recipient" => "Lockbox NU6", "value" => 0.1875, "valueZat" => 18_750_000}
      ],
      "miner" => 1.25,
      "founders" => 0.0,
      "fundingstreamstotal" => 0.125,
      "lockboxtotal" => 0.1875,
      "totalblocksubsidy" => 1.5625
    }

    reward = Reward.at(3_000_000, node(3_000_000, subsidy, 5_000))

    assert Enum.map(reward.rows, &{&1.to, &1.name, &1.zat}) == [
             {:miner, "Miner", 125_000_000},
             {:stream, "Zcash Community Grants", 12_500_000},
             {:lockbox, "Lockbox", 18_750_000}
           ]

    assert %{
             subsidy: 156_250_000,
             coinbase: 137_505_000,
             fees: 5_000,
             miner_fees: 5_000,
             removed: nil
           } =
             reward
  end

  test "the last block before NU8 (#3,684,999): Miner, Zcash Community Grants, Lockbox" do
    # zebra 8.0.0's answer on mainnet, captured before NU8 activated.
    subsidy = fixture("block/getblocksubsidy_3684999.json")
    reward = Reward.at(3_684_999, node(3_684_999, subsidy, 5_000, 7_500))

    assert Enum.map(reward.rows, &{&1.to, &1.name, &1.zat, &1[:pool]}) == [
             {:miner, "Miner", 41_666_668, nil},
             {:stream, "Zcash Community Grants", 4_166_666, nil},
             {:lockbox, "Lockbox", 6_249_999, "lockbox"}
           ]

    # 40% of 12,500 zats of fees to the miner, the rest removed (ZIP 235)
    assert %{subsidy: 52_083_333, fees: 12_500, miner_fees: 5_000, removed: 7_500} = reward
    # 41,666,668 + 5,000 to the miner and 4,166,666 to ZCG
    assert %{coinbase: 45_838_334, adds_up: true} = reward
  end

  test "NU8 (#3,685,000): the ZCG stream ends; Future Dev and Legal Defense Fund takes its share" do
    # zebra 8.0.0's answer on mainnet: no funding stream, two lockboxes.
    subsidy = fixture("block/getblocksubsidy_3685000.json")
    nu8 = node(3_685_000, subsidy, 5_000, 7_500)

    # each lockbox grows its own pool; zebra lists ZIP 1018's as "fdldf"
    rpc = fn
      :getblock, args ->
        {:ok, block} = nu8.(:getblock, args)

        pools =
          for %{"id" => id} = pool <- block["valuePools"] do
            if id == "lockbox", do: %{pool | "valueDeltaZat" => 6_249_999}, else: pool
          end

        {:ok,
         %{block | "valuePools" => pools ++ [%{"id" => "fdldf", "valueDeltaZat" => 4_166_666}]}}

      call, args ->
        nu8.(call, args)
    end

    reward = Reward.at(3_685_000, rpc)

    assert Enum.map(reward.rows, &{&1.to, &1.name, &1.zat, &1[:pool], &1[:zip]}) == [
             {:miner, "Miner", 41_666_668, nil, nil},
             {:lockbox, "Lockbox", 6_249_999, "lockbox", 1015},
             {:lockbox, "Future Dev and Legal Defense Fund", 4_166_666, "fdldf", 1018}
           ]

    # The coinbase pays only the miner: its subsidy and 40% of the fees. The
    # fdldf pool's growth is not circulating value, so the fees still add up.
    assert %{subsidy: 52_083_333, coinbase: 41_671_668, fees: 12_500} = reward
    assert %{miner_fees: 5_000, removed: 7_500, adds_up: true} = reward
  end

  test "a recipient this site does not name keeps zebra's name" do
    subsidy = %{
      "miner" => 1.0,
      "totalblocksubsidy" => 1.5,
      "lockboxstreams" => [%{"recipient" => "Lockbox NU9", "valueZat" => 50_000_000}]
    }

    assert {150_000_000, [_miner, %{name: "Lockbox NU9", pool: "lockbox", zip: nil}]} =
             Reward.split(subsidy)
  end

  test "a final block's reward is kept with no expiry; a recent one is asked again" do
    final = node_3674502(&Map.put(&1, "confirmations", 100))
    assert %{fees: 121_900} = Reward.at(3_674_502, final)
    assert {:ok, nil} = Cachex.ttl(:app_cache, "reward:3674502")
    assert %{fees: 121_900} = Reward.at(3_674_502, fn _, _ -> {:error, "asked again"} end)

    Cachex.clear(:app_cache)
    # 99 confirmations: inside zebra's reorg window.
    assert %{fees: 121_900} =
             Reward.at(3_674_502, node_3674502(&Map.put(&1, "confirmations", 99)))

    assert {:ok, nil} = Cachex.get(:app_cache, "reward:3674502")
  end

  test "without valuePools the fees are unknown, and the miner's share still shows" do
    reward = Reward.at(3_674_502, node_3674502(&Map.delete(&1, "valuePools")))

    assert %{fees: nil, removed: nil, adds_up: nil, miner_fees: 48_760, coinbase: 45_882_094} =
             reward
  end

  test "any failed call gives no reward" do
    rpc = node_3674502()

    no_block = fn
      :getblock, _ -> {:error, "Block not found"}
      method, args -> rpc.(method, args)
    end

    assert Reward.at(3_674_502, no_block) == nil
  end

  test "coinbase/1 counts shielded coinbase outputs too" do
    tx = %{
      "vin" => [%{"coinbase" => "00"}],
      "vout" => [%{"valueZat" => 100}],
      "orchard" => %{"actions" => [%{}], "valueBalanceZat" => -50}
    }

    assert Reward.coinbase(tx) == 150
  end

  describe "NU8 #3,685,000 as the node answered it" do
    defp nu8_node(block) do
      fn
        :getblocksubsidy, [3_685_000] -> {:ok, fixture("block/getblocksubsidy_3685000.json")}
        :getblock, [3_685_000, 1] -> {:ok, block}
        :getrawtransaction, [_coinbase, 1] -> {:ok, fixture(@nu8_coinbase)}
      end
    end

    test "the fees are the coinbase's fee entry, 40% to the miner" do
      reward = Reward.at(3_685_000, nu8_node(fixture("block/getblock_3685000.json")))

      assert %{coinbase: 41_712_668, fees: 115_000, miner_fees: 46_000, removed: 69_000} = reward
      assert reward.adds_up
    end

    test "a ZIP 233 burn shrinks the pools but is not read as fees" do
      # The same block as if one of its transactions had burned 1,000 zats:
      # value leaves the transparent pool, and the coinbase's fee entry stays.
      block = fixture("block/getblock_3685000.json")

      pools =
        for %{"id" => id} = pool <- block["valuePools"],
            do:
              if(id == "transparent",
                do: %{pool | "valueDeltaZat" => pool["valueDeltaZat"] - 1_000},
                else: pool
              )

      reward = Reward.at(3_685_000, nu8_node(%{block | "valuePools" => pools}))
      assert %{fees: 115_000, removed: 69_000} = reward
    end
  end
end
