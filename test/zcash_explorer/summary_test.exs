defmodule ZcashExplorer.Transactions.SummaryTest do
  @moduledoc """
  Golden summaries (spec 8) for every transaction fixture. Where the boards
  show the same transaction (Tx21, Home21, the Api21 example) the sentence is
  theirs word for word.
  """
  # The coinbase sentence takes Reward.at/2, which caches in :app_cache.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Transactions.Summary

  @fixtures Path.expand("../fixtures", __DIR__)
  @coinbase "2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789"

  @golden %{
    @coinbase =>
      "Coinbase: 0.45882094 ZEC paid out at #3,674,502: 0.41715428 to the miner (incl. 0.00048760 fees) " <>
        "and 0.04166666 to Zcash Community Grants. 0.06249999 ZEC went to the Lockbox. " <>
        "0.00073140 ZEC of the 0.00121900 ZEC in fees was removed from supply.",
    "11b685804860a5ab568f43ead6e8e7d76423d460ac35cfeecf630c059d119a48" =>
      "Transparent: 1 input → 1 output, 0.01190200 ZEC. Every address and amount is public.",
    "3cf67ab5b30657812d7c44ceadb48fec5223c0653eb6796cea37c55e08343fba" =>
      "Transparent: 1 input → 1 output, 0.02096809 ZEC. Every address and amount is public.",
    "5d257cd79902c8925a68c1f7fd9bf37f563938721c89b0c82bccea7e0fb2476f" =>
      "Transparent: 1 input → 1 output, 0.04005567 ZEC. Every address and amount is public.",
    "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d" =>
      "Transparent: 1 input → 1 output, 0.03034541 ZEC. Every address and amount is public.",
    "c909e568915ebe0373d981ea7df4bad242774f733339d67ca87d51e99473986c" =>
      "Transparent: 1 input → 1 output, 1.53355764 ZEC. Every address and amount is public.",
    "3fa198810bb87bd6e4c4f92601f2df3c6c20f7d3f15540d29e3d1554903e80c9" =>
      "Deshielding: 3.33356344 ZEC left the Sapling pool to 1 transparent output. " <>
        "The shielded sender stays private.",
    "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973" =>
      "Deshielding: 70.00000000 ZEC left the Ironwood pool to 1 transparent output. " <>
        "The shielded sender stays private.",
    "82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc" =>
      "Pool migration: 0.02000000 ZEC moved from Orchard to Ironwood. " <>
        "The amount crossing is public; the owner stays private.",
    "b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e" =>
      "Fully shielded: value moved inside the Ironwood pool. Only the fee and the pool are public.",
    "0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e" =>
      "Shielding: 32.78876050 ZEC from 1 transparent input entered the Ironwood pool. " <>
        "The recipient stays private.",
    "synthetic_mixed" =>
      "Mixed: 2 transparent inputs and 1 output plus a shielded part in Ironwood.",
    "synthetic_sprout" =>
      "Pool migration: 0.10000000 ZEC moved from Sprout to Sapling. " <>
        "The amount crossing is public; the owner stays private.",
    # A v7 coinbase (NU8): no inputs; its total is its outputs, as before.
    "v7_coinbase_bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e" =>
      "Coinbase: 0.26041666 ZEC paid out at #4,747,972.",
    # NU8's first mainnet blocks: post-quantum inputs and outputs are
    # transparent (ZIP 273) and named as post-quantum.
    "v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df" =>
      "Coinbase: 0.41712668 ZEC paid out at #3,685,000.",
    "v7_fa840f62395d469fb36fcd4fadb84d8278ca16b812d70f6e385e5088ef0c570f" =>
      "Coinbase: 0.41666668 ZEC paid out at #3,685,003.",
    "v7_83f66776cfa231520328e554f860648cc35b5fd8887a9dd87538803c9cc55024" =>
      "Deshielding: 0.00200000 ZEC left the Ironwood pool to 1 post-quantum output. " <>
        "The shielded sender stays private.",
    "v7_2b0b16f36501d4afbfc6cfa5ccc22f97e9aea8e880c344808933d3a9e736d3c6" =>
      "Deshielding: 0.00100000 ZEC left the Ironwood pool to 1 post-quantum output. " <>
        "The shielded sender stays private.",
    "v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1" =>
      "Transparent: 1 post-quantum input → 2 post-quantum outputs, 0.00190000 ZEC. " <>
        "Every address and amount is public.",
    "v7_309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45" =>
      "Shielding: 0.00168000 ZEC from 2 post-quantum inputs entered the Ironwood pool. " <>
        "The recipient stays private.",
    "v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29" =>
      "Transparent: 1 input → 2 outputs and 1 post-quantum output, 0.15164507 ZEC. " <>
        "Every address and amount is public."
  }

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()
  defp tx(name), do: fixture("tx/#{name}.json")

  # Block #3,674,502's reward, from the node's answers in the fixtures.
  defp reward do
    Reward.at(3_674_502, fn
      :getblocksubsidy, [3_674_502] -> {:ok, fixture("block/getblocksubsidy_3674502.json")}
      :getblock, [3_674_502, 1] -> {:ok, fixture("block/getblock_3674502.json")}
      :getrawtransaction, [@coinbase, 1] -> {:ok, tx(@coinbase)}
    end)
  end

  test "every transaction fixture has a golden summary" do
    names =
      for path <- Path.wildcard(Path.join(@fixtures, "tx/*.json")),
          name = Path.basename(path, ".json"),
          not String.starts_with?(name, "funding_"),
          do: name

    assert Enum.sort(names) == Enum.sort(Map.keys(@golden))
  end

  for {name, sentence} <- @golden do
    test "#{String.slice(name, 0, 16)}" do
      name = unquote(name)
      reward = if name == @coinbase, do: reward()
      assert Summary.text(tx(name), reward) == unquote(sentence)
    end
  end

  test "the coinbase sentence adds up to the coinbase's outputs and the block's reward" do
    %{coinbase: paid, rows: rows, fees: fees, miner_fees: to_miner, removed: removed} = reward()
    [miner_out, zcg_out] = for out <- tx(@coinbase)["vout"], do: out["valueZat"]
    [miner, zcg, lockbox] = for row <- rows, do: row.zat

    # 0.45882094 = 0.41715428 (subsidy 0.41666668 + fees 0.00048760) + 0.04166666
    assert paid == miner_out + zcg_out
    assert miner_out == miner + to_miner and zcg_out == zcg
    assert fees == to_miner + removed

    amounts = for {:zec, zat} <- Summary.parts(tx(@coinbase), reward()), do: zat
    assert amounts == [paid, miner_out, to_miner, zcg, lockbox, removed, fees]
  end

  test "a coinbase page's extras: only what its outputs do not show" do
    %{fees: fees, miner_fees: to_miner, removed: removed, rows: rows} = reward()
    lockbox = List.last(rows).zat

    assert Summary.coinbase_extras(reward(), "ZEC") == [
             "The miner's output includes ",
             {:zec, to_miner},
             " ZEC of fees. ",
             {:zec, lockbox},
             " ZEC went to the Lockbox. ",
             {:zec, removed},
             " ZEC of the ",
             {:zec, fees},
             " ZEC in fees was removed from supply."
           ]

    assert Summary.coinbase_extras(%{rows: [], miner_fees: 0, removed: nil}, "ZEC") == []
  end

  test "a coinbase without its block's reward gives the total only" do
    assert Summary.text(tx(@coinbase)) == "Coinbase: 0.45882094 ZEC paid out at #3,674,502."
  end

  test "older coinbases name every stream, and leave out what their era lacks" do
    # Canopy era: three streams, no Lockbox, no ZIP 235, no fees in the block.
    canopy = %{
      rows: [
        %{to: :miner, name: "Miner", zat: 250_000_000},
        %{to: :stream, name: "Electric Coin Company", zat: 21_875_000},
        %{to: :stream, name: "Zcash Foundation", zat: 15_625_000},
        %{to: :stream, name: "Major Grants", zat: 25_000_000}
      ],
      subsidy: 312_500_000,
      coinbase: 312_500_000,
      fees: 0,
      miner_fees: 0,
      removed: nil
    }

    coinbase = %{"height" => 1_500_000, "vin" => [%{"coinbase" => "00"}], "vout" => []}

    assert Summary.text(coinbase, canopy) ==
             "Coinbase: 3.12500000 ZEC paid out at #1,500,000: 2.50000000 to the miner, " <>
               "0.21875000 to Electric Coin Company, 0.15625000 to Zcash Foundation and " <>
               "0.25000000 to Major Grants."

    # NU6 era: the Lockbox, still no ZIP 235.
    nu6 = %{
      rows: [
        %{to: :miner, name: "Miner", zat: 125_000_000},
        %{to: :stream, name: "Zcash Community Grants", zat: 12_500_000},
        %{to: :lockbox, name: "Lockbox", zat: 18_750_000}
      ],
      subsidy: 156_250_000,
      coinbase: 137_505_000,
      fees: 5_000,
      miner_fees: 5_000,
      removed: nil
    }

    assert Summary.text(%{coinbase | "height" => 3_000_000}, nu6) ==
             "Coinbase: 1.37505000 ZEC paid out at #3,000,000: 1.25005000 to the miner (incl. 0.00005000 fees) " <>
               "and 0.12500000 to Zcash Community Grants. 0.18750000 ZEC went to the Lockbox."
  end

  test "parts keep amounts apart and bind counts to their nouns" do
    assert Summary.parts(tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")) ==
             [
               "Deshielding: ",
               {:zec, 7_000_000_000},
               " ZEC left the Ironwood pool to 1\u00A0transparent output. The shielded sender stays private."
             ]
  end

  test "kind: false leaves the kind out, for rows with a Kind column" do
    fully = tx("b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e")

    assert Summary.parts(fully, nil, kind: false) ==
             ["Value moved inside the Ironwood pool. Only the fee and the pool are public."]

    assert [{:zec, 3_278_876_050} | _] =
             Summary.parts(
               tx("0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e"),
               nil,
               kind: false
             )
  end

  test "several pools are named together" do
    tx = %{
      "vin" => [%{"txid" => "a", "vout" => 0}],
      "vout" => [%{"valueZat" => 1}, %{"valueZat" => 2}],
      "vShieldedOutput" => [%{}],
      "orchard" => %{"actions" => [%{}]}
    }

    assert Summary.text(tx) ==
             "Mixed: 1 transparent input and 2 outputs plus a shielded part in Sapling and Orchard."
  end

  # "What this means", one per kind: only what follows from it. The amount,
  # the pools and what is public or hidden are on the page already, so fully
  # shielded, mixed and the coinbase (its From → To list) have nothing left
  # to say.
  @meanings %{
    "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973" =>
      "From here on this value is public: anyone can follow the receiving address and " <>
        "everything it does next.",
    "0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e" =>
      "From here on the chain no longer shows where this value goes next.",
    "b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e" => nil,
    "82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc" =>
      "Each pool keeps a public total, so the amount crossing between them is public; " <>
        "who owns it is not.",
    "synthetic_mixed" => nil,
    "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d" =>
      "Anyone can follow these addresses and everything they do next.",
    @coinbase => nil
  }

  for {name, meaning} <- @meanings do
    test "what #{String.slice(name, 0, 16)} means" do
      assert Summary.meaning(tx(unquote(name))) == unquote(meaning)
    end
  end

  test "a deshielding to several outputs says addresses" do
    tx = tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")
    two = %{tx | "vout" => tx["vout"] ++ tx["vout"]}
    assert Summary.meaning(two) =~ "the receiving addresses and everything they do next."
  end

  test "a test network's coin is named in every sentence" do
    tx = tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")

    assert Summary.text(tx, nil, unit: "TAZ") ==
             "Deshielding: 70.00000000 TAZ left the Ironwood pool to 1 transparent output. " <>
               "The shielded sender stays private."

    # The block table's Kind mark carries that last sentence as its tooltip.
    assert Summary.text(tx, nil, unit: "TAZ", kind: false, reveal: false) ==
             "70.00000000 TAZ left the Ironwood pool to 1 transparent output."
  end

  test "a shielding that also spends another pool names that pool as a source" do
    # 1 ZEC from a transparent input and 0.5 from Orchard (spend-only) into
    # Ironwood, 0.0001 fee.
    tx = %{
      "vin" => [%{"txid" => String.duplicate("a", 64), "vout" => 0, "valueSat" => 100_000_000}],
      "vout" => [],
      "orchard" => %{"actions" => [%{}], "valueBalanceZat" => 50_000_000},
      "ironwood" => %{"actions" => [%{}, %{}], "valueBalanceZat" => -149_990_000}
    }

    assert Summary.text(tx) ==
             "Shielding: 1.49990000 ZEC from 1 transparent input and the Orchard pool entered " <>
               "the Ironwood pool. The recipient stays private."

    assert Summary.meaning(tx) ==
             "From here on the chain no longer shows where this value goes next. " <>
               "The sender of the Orchard part stays private too."
  end

  test "a coinbase whose fees all went to the miner says nothing was removed" do
    coinbase = %{
      "height" => 4_000_000,
      "vin" => [%{"coinbase" => "00"}],
      "vout" => [%{"n" => 0, "valueZat" => 125_010_000}]
    }

    reward = %{
      rows: [%{to: :miner, name: "Miner", zat: 125_000_000}],
      coinbase: 125_010_000,
      fees: 10_000,
      miner_fees: 10_000,
      removed: 0
    }

    refute Summary.text(coinbase, reward) =~ "removed"
  end

  test "after NU8 the coinbase pays the miner only; each lockbox's share is named" do
    {total, rows} = Reward.split(fixture("block/getblocksubsidy_3685000.json"))

    reward = %{
      rows: rows,
      subsidy: total,
      coinbase: 41_671_668,
      fees: 12_500,
      miner_fees: 5_000,
      removed: 7_500
    }

    coinbase = %{
      "height" => 3_685_000,
      "vin" => [%{"coinbase" => "00"}],
      "vout" => [%{"n" => 0, "valueZat" => 41_671_668}]
    }

    assert Summary.text(coinbase, reward) ==
             "Coinbase: 0.41671668 ZEC paid out at #3,685,000: 0.41671668 to the miner " <>
               "(incl. 0.00005000 fees). 0.06249999 ZEC went to the Lockbox. " <>
               "0.04166666 ZEC went to the Future Dev and Legal Defense Fund. " <>
               "0.00007500 ZEC of the 0.00012500 ZEC in fees was removed from supply."

    refute Summary.text(coinbase, reward) =~ "Grants"
  end
end
