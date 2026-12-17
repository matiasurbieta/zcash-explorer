defmodule ZcashExplorer.Transactions.KindTest do
  @moduledoc """
  Golden kinds for every transaction fixture: block #3,674,502's ten, dfed…,
  and the two synthetic ones (mixed, Sprout) that stand in until a real one is
  captured. 82a6aa97… is the pool migration the Block21 and Home21 boards
  show ("0.02 ZEC moved from Orchard to Ironwood").
  """
  use ExUnit.Case, async: true

  alias ZcashExplorer.Transactions.Kind

  @fixtures Path.expand("../fixtures/tx", __DIR__)
  # testnet #4,747,972's coinbase, a v7 one (NU8, ZIP 248), as zebra answers it
  @v7 "v7_coinbase_bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e"

  @golden %{
    "2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789" => {:coinbase, []},
    "11b685804860a5ab568f43ead6e8e7d76423d460ac35cfeecf630c059d119a48" => {:transparent, []},
    "3cf67ab5b30657812d7c44ceadb48fec5223c0653eb6796cea37c55e08343fba" => {:transparent, []},
    "5d257cd79902c8925a68c1f7fd9bf37f563938721c89b0c82bccea7e0fb2476f" => {:transparent, []},
    "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d" => {:transparent, []},
    "c909e568915ebe0373d981ea7df4bad242774f733339d67ca87d51e99473986c" => {:transparent, []},
    "3fa198810bb87bd6e4c4f92601f2df3c6c20f7d3f15540d29e3d1554903e80c9" =>
      {:deshielding, ["sapling"]},
    "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973" =>
      {:deshielding, ["ironwood"]},
    "82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc" =>
      {:migration, ["ironwood", "orchard"]},
    "b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e" => {:fully, ["ironwood"]},
    "0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e" =>
      {:shielding, ["ironwood"]},
    "synthetic_mixed" => {:mixed, ["ironwood"]},
    "synthetic_sprout" => {:migration, ["sapling", "sprout"]},
    @v7 => {:coinbase, []},
    # mainnet's first v7 transactions after NU8 (#3,685,000 to #3,685,005);
    # pqvin and pqvout are transparent inputs and outputs (ZIP 273)
    "v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df" => {:coinbase, []},
    "v7_fa840f62395d469fb36fcd4fadb84d8278ca16b812d70f6e385e5088ef0c570f" => {:coinbase, []},
    "v7_83f66776cfa231520328e554f860648cc35b5fd8887a9dd87538803c9cc55024" =>
      {:deshielding, ["ironwood"]},
    "v7_2b0b16f36501d4afbfc6cfa5ccc22f97e9aea8e880c344808933d3a9e736d3c6" =>
      {:deshielding, ["ironwood"]},
    "v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1" => {:transparent, []},
    "v7_309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45" =>
      {:shielding, ["ironwood"]},
    "v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29" => {:transparent, []}
  }

  defp tx(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  test "every transaction fixture has a golden kind" do
    names =
      for path <- Path.wildcard(Path.join(@fixtures, "*.json")),
          name = Path.basename(path, ".json"),
          not String.starts_with?(name, "funding_"),
          do: name

    assert Enum.sort(names) == Enum.sort(Map.keys(@golden))
  end

  for {name, {kind, pools}} <- @golden do
    test "#{String.slice(name, 0, 16)} is #{kind} in #{inspect(pools)}" do
      tx = tx(unquote(name))
      assert Kind.of(tx) == unquote(kind)
      assert Kind.pools(tx) == unquote(pools)
    end
  end

  test "block #3,674,502 holds one of each kind but mixed, and five transparent" do
    kinds =
      for {name, {kind, _}} <- @golden,
          String.length(name) == 64,
          not String.starts_with?(name, "dfed"),
          do: kind

    assert Enum.frequencies(kinds) == %{
             coinbase: 1,
             fully: 1,
             migration: 1,
             shielding: 1,
             deshielding: 1,
             transparent: 5
           }
  end

  test "a v7 coinbase (NU8, ZIP 248) has no inputs and is still a coinbase" do
    v7 = tx(@v7)

    assert v7["vin"] == [] and v7["version"] == 7
    assert Kind.of(v7) == :coinbase
    refute Kind.of(Map.delete(v7, "coinbase")) == :coinbase
  end

  describe "pools are decided by parts, never by value" do
    # The old classifier required a non-zero valueBalance and called these "unknown".
    test "Sapling parts with a zero value balance still touch Sapling" do
      sapling = %{"vShieldedSpend" => [%{}], "vShieldedOutput" => [%{}], "valueBalanceZat" => 0}

      assert Kind.of(
               Map.merge(sapling, %{"vin" => [%{"txid" => "a", "vout" => 0}], "vout" => [%{}]})
             ) == :mixed

      assert Kind.of(Map.merge(sapling, %{"vin" => [], "vout" => []})) == :fully
    end

    test "an empty bundle touches nothing" do
      tx = %{
        "vin" => [%{"txid" => "a", "vout" => 0}],
        "vout" => [%{}],
        "orchard" => %{"actions" => [], "valueBalanceZat" => 0},
        "vjoinsplit" => []
      }

      assert Kind.pools(tx) == []
      assert Kind.of(tx) == :transparent
    end
  end

  test "change/2 counts value entering a pool as positive" do
    assert Kind.change(
             tx("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"),
             "ironwood"
           ) ==
             -7_000_170_000

    migration = tx("82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc")

    assert {Kind.change(migration, "orchard"), Kind.change(migration, "ironwood")} ==
             {-2_015_000, 2_000_000}

    sprout = tx("synthetic_sprout")

    assert {Kind.change(sprout, "sprout"), Kind.change(sprout, "sapling")} ==
             {-10_010_000, 10_000_000}
  end

  test "all/0 keeps spec 4.3's order and label/1 its names" do
    assert Enum.map(Kind.all(), &Kind.label/1) ==
             [
               "Coinbase",
               "Fully shielded",
               "Pool migration",
               "Shielding",
               "Deshielding",
               "Mixed",
               "Transparent"
             ]
  end
end
