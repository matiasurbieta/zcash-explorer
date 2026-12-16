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
        "The amount crossing is public; the owner stays private."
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

  # "What this means" and the flow heading, one per kind. The deshielding
  # pair is the Transaction board's, word for word, with this node's numbers.
  @meanings %{
    "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973" =>
      {"From here on the 70 ZEC is public: anyone can follow the receiving t-address and " <>
         "everything it does next. Inside Ironwood, the chain keeps no readable trace of who sent " <>
         "it or which notes it came from.",
       "70 ZEC came out of Ironwood; the inside stays sealed"},
    "0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e" =>
      {"From here on the 32.7887605 ZEC is inside Ironwood: the chain no longer shows who holds " <>
         "it or where it goes next. The transparent addresses it came from stay public.",
       "32.7887605 ZEC went into Ironwood; the inside stays sealed"},
    "b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e" =>
      {"Everything happened inside Ironwood: the chain shows that this transaction exists and " <>
         "the fee it paid, but not who sent it, who received it or how much moved.",
       "Only the fee came out of Ironwood; the inside stays sealed"},
    "82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc" =>
      {"The 0.02 ZEC moved from Orchard into Ironwood. Each pool keeps a public total, so the " <>
         "amount crossing between them is public; who owns it is not.",
       "0.02 ZEC crossed from Orchard into Ironwood"},
    "synthetic_mixed" =>
      {"The transparent inputs and outputs are public, with their addresses and amounts. The " <>
         "part inside Ironwood is not: its senders, recipients and amounts stay hidden.",
       "2\u00A0transparent inputs and 1\u00A0output, with a sealed part in Ironwood"},
    "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d" =>
      {"Nothing here is private: anyone can follow every address and amount, and everything " <>
         "those addresses do next.",
       "0.03034541 ZEC moved in the open, from 1\u00A0input to 1\u00A0output"},
    @coinbase =>
      {"Every block starts with a coinbase: it pays out the new coins and the miner's share of " <>
         "the fees. Its recipients and amounts are public, like any transparent output.",
       "0.45882094 ZEC paid out to 2\u00A0outputs"}
  }

  for {name, {meaning, title}} <- @meanings do
    test "what #{String.slice(name, 0, 16)} means, and its flow heading" do
      tx = tx(unquote(name))
      assert Summary.meaning(tx) == unquote(meaning)
      assert Summary.flow_title(tx) == unquote(title)
    end
  end

  test "a deshielding to several outputs says t-addresses" do
    tx = tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")
    two = %{tx | "vout" => tx["vout"] ++ tx["vout"]}
    assert Summary.meaning(two) =~ "the receiving t-addresses and everything they do next."
    assert Summary.flow_title(two) == "140 ZEC came out of Ironwood; the inside stays sealed"
  end

  test "a test network's coin is named in every sentence" do
    tx = tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")

    assert Summary.text(tx, nil, unit: "TAZ") ==
             "Deshielding: 70.00000000 TAZ left the Ironwood pool to 1 transparent output. " <>
               "The shielded sender stays private."

    assert Summary.meaning(tx, "TAZ") =~ "From here on the 70 TAZ is public"
    assert Summary.flow_title(tx, "TAZ") == "70 TAZ came out of Ironwood; the inside stays sealed"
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

    assert Summary.meaning(tx) =~
             "The transparent addresses that paid in stay public; the Orchard part's sender does not."

    assert Summary.flow_title(tx) == "1.4999 ZEC went into Ironwood; the inside stays sealed"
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
end
