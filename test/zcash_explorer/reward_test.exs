defmodule ZcashExplorer.Blocks.RewardTest do
  # Reward.at/2 caches in :app_cache, which other test modules fill too.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.Reward

  @fixtures Path.expand("../fixtures", __DIR__)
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
  # pools grow by the subsidy paid out (fees burned only from NU7 on).
  defp node(height, subsidy, fees) do
    streams = subsidy["fundingstreams"] || []
    lockbox = Enum.sum(for s <- subsidy["lockboxstreams"] || [], do: s["valueZat"])
    miner = round(subsidy["miner"] * 100_000_000)
    paid = miner + fees + Enum.sum(for s <- streams, do: s["valueZat"])

    coinbase = %{
      "height" => height,
      "vin" => [%{"coinbase" => "00", "sequence" => 4_294_967_295}],
      "vout" =>
        for(
          {value, n} <- Enum.with_index([miner + fees | Enum.map(streams, & &1["valueZat"])]),
          do: %{"n" => n, "valueZat" => value}
        )
    }

    block = %{
      "height" => height,
      "confirmations" => 1_000_000,
      "tx" => ["cb"],
      "valuePools" => [
        %{"id" => "transparent", "valueDeltaZat" => paid - fees - 3_000},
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
                 address: "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG"
               },
               %{to: :lockbox, name: "Lockbox", zat: 6_249_999}
             ],
             subsidy: 52_083_333,
             coinbase: 45_882_094,
             # The sum of the ten transactions' fees (fee_test), and its ZIP 235 split.
             fees: 121_900,
             miner_fees: 48_760,
             removed: 73_140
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
    assert %{removed: nil, fees: 121_900} = Reward.at(3_674_502, node_3674502())
  end

  test "below the first halving zebra errors, and there is no reward" do
    founders = fn :getblocksubsidy, [1_000_000] ->
      {:error,
       "Zebra does not support founders' reward subsidies, use a block height that is after the first halving"}
    end

    assert Reward.at(1_000_000, founders) == nil
    assert {:ok, nil} = Cachex.get(:app_cache, "reward:1000000")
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
    assert %{fees: nil, removed: nil, miner_fees: 48_760, coinbase: 45_882_094} = reward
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
end
