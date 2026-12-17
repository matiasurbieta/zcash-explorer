defmodule ZcashExplorer.Transactions.FeeTest do
  @moduledoc """
  Golden fees on real mainnet transactions (test/fixtures/tx, getrawtransaction
  replies from the node, ciphertexts and proofs stripped). Expected values were
  computed by hand from the same JSON, and they add up to block #3,674,502's
  0.00121900 ZEC of fees, of which the miner got the ZIP 235 40% (0.00048760).
  """
  use ExUnit.Case, async: true

  alias ZcashExplorer.Transactions.{Fee, Kind, Prevouts}

  @fixtures Path.expand("../fixtures/tx", __DIR__)

  defp tx(txid), do: Path.join(@fixtures, "#{txid}.json") |> File.read!() |> Jason.decode!()

  # The funding transactions' outputs, as Prevouts would fetch them.
  defp outputs(txid) do
    path = Path.join(@fixtures, "funding_#{txid}.json")
    if File.exists?(path), do: (path |> File.read!() |> Jason.decode!())["vout"], else: []
  end

  defp fee(txid), do: txid |> tx() |> Prevouts.enrich(&outputs/1) |> Fee.zat()

  # Block #3,674,502 except its coinbase, plus the deshielding dfed… from #3,674,455.
  @golden [
    {"11b685804860a5ab568f43ead6e8e7d76423d460ac35cfeecf630c059d119a48", 14_550, "transparent"},
    {"3cf67ab5b30657812d7c44ceadb48fec5223c0653eb6796cea37c55e08343fba", 14_550, "transparent"},
    {"5d257cd79902c8925a68c1f7fd9bf37f563938721c89b0c82bccea7e0fb2476f", 14_550, "transparent"},
    {"c909e568915ebe0373d981ea7df4bad242774f733339d67ca87d51e99473986c", 14_550, "transparent"},
    {"709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d", 20_700, "transparent"},
    {"0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e", 3_000,
     "shielding into Ironwood"},
    {"3fa198810bb87bd6e4c4f92601f2df3c6c20f7d3f15540d29e3d1554903e80c9", 15_000,
     "Sapling deshielding"},
    {"82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc", 15_000,
     "Orchard to Ironwood"},
    {"b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e", 10_000,
     "fully shielded Ironwood"},
    {"dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973", 170_000,
     "Ironwood deshielding"}
  ]

  for {txid, zats, shape} <- @golden do
    test "#{shape} #{String.slice(txid, 0, 8)} paid #{zats} zats" do
      assert fee(unquote(txid)) == unquote(zats)
    end
  end

  test "block #3,674,502 paid 0.00121900 ZEC in fees" do
    block_txs = Enum.reject(@golden, fn {txid, _, _} -> String.starts_with?(txid, "dfed") end)
    assert block_txs |> Enum.map(fn {txid, _, _} -> fee(txid) end) |> Enum.sum() == 121_900
  end

  test "a coinbase pays no fee, a v7 one (NU8) too" do
    assert fee("2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789") == nil
    # no inputs at all: the rule would read its outputs as a negative fee
    assert fee("v7_coinbase_bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e") ==
             nil

    # its fee entry is the block's fees, not a fee it paid
    assert fee("v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df") == nil
  end

  # NU8's first blocks (#3,685,000 to #3,685,005): a v7 transaction states its
  # fee (ZIP 2002: valuePoolDeltas' bundleType 5), and it can spend and pay
  # post-quantum transparent outputs (pqvin, pqvout) the rule above never saw.
  @v7 [
    {"v7_83f66776cfa231520328e554f860648cc35b5fd8887a9dd87538803c9cc55024", 4_000,
     "Ironwood to a post-quantum output"},
    {"v7_2b0b16f36501d4afbfc6cfa5ccc22f97e9aea8e880c344808933d3a9e736d3c6", 4_000,
     "Ironwood to a post-quantum output"},
    {"v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1", 10_000,
     "a post-quantum input to two post-quantum outputs"},
    {"v7_309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45", 22_000,
     "two post-quantum inputs into Ironwood"},
    {"v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29", 5_000,
     "a transparent input to two outputs and a post-quantum one"}
  ]

  for {name, zats, shape} <- @v7 do
    test "v7, #{shape} #{String.slice(name, 3, 8)}, states #{zats} zats" do
      assert fee(unquote(name)) == unquote(zats)
    end
  end

  test "a v7 transaction's stated fee is what its inputs give minus what its outputs and pools take" do
    # Each spent post-quantum output is in a v7 fixture, the transparent one in a funding one.
    outputs = fn txid ->
      case Path.wildcard(Path.join(@fixtures, "{v7,funding}_#{txid}.json")) do
        [path] ->
          path |> File.read!() |> Jason.decode!() |> then(&(&1["vout"] ++ (&1["pqvout"] || [])))

        [] ->
          []
      end
    end

    for {name, zats, _shape} <- @v7 do
      tx = name |> tx() |> Prevouts.enrich(outputs)
      ins = Enum.sum(for input <- Kind.inputs(tx), do: input["valueSat"])
      outs = Enum.sum(for out <- Kind.outputs(tx), do: out["valueZat"])
      pools = Enum.sum(for pool <- Kind.pools(tx), do: Kind.change(tx, pool))
      assert ins - outs - pools == zats, name
    end
  end

  test "a v7 transaction without valuePoolDeltas has an unknown fee, never a guess" do
    # v7 can spend post-quantum inputs outside vin: the rule would read -90,000.
    v7 = %{"version" => 7, "vin" => [], "pqvin" => [%{"valueZat" => 100_000}]}
    assert Fee.zat(Map.put(v7, "vout", [%{"valueZat" => 90_000}])) == nil
  end

  test "an input whose funding output cannot be found leaves the fee unknown" do
    tx = tx("709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d")
    assert tx |> Prevouts.enrich(fn _txid -> [] end) |> Fee.zat() == nil
  end

  test "Sprout moves value through vpub_old and vpub_new" do
    # 1 ZEC in from a transparent input, 0.9999 ZEC into Sprout (vpub_old)
    # and 0 out of it: 0.0001 ZEC is left as the fee.
    tx = %{
      "vin" => [%{"txid" => "f", "vout" => 0, "valueSat" => 100_000_000}],
      "vout" => [],
      "vjoinsplit" => [%{"vpub_oldZat" => 99_990_000, "vpub_newZat" => 0}]
    }

    assert Fee.zat(tx) == 10_000
  end
end
