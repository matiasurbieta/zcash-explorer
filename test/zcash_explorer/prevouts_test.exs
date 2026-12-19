defmodule ZcashExplorer.Transactions.PrevoutsTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Transactions.Prevouts

  @funding "ed1a7cb9c3b031df4e33db15f903d2ec77bf8cc4b681a417d35bd4a1699af654"

  defp outputs(@funding) do
    [
      %{
        "n" => 915,
        "value" => 0.0121,
        "valueZat" => 1_210_000,
        "scriptPubKey" => %{"addresses" => ["t1Kx"]}
      }
    ]
  end

  defp outputs(_other), do: []

  test "sets address, value and the integer valueSat on a resolved input" do
    tx = %{"vin" => [%{"txid" => @funding, "vout" => 915}]}

    assert [%{"address" => "t1Kx", "value" => 0.0121, "valueSat" => 1_210_000}] =
             Prevouts.enrich(tx, &outputs/1)["vin"]
  end

  test "leaves an unresolved input as it was" do
    tx = %{"vin" => [%{"txid" => "other", "vout" => 0}]}
    assert Prevouts.enrich(tx, &outputs/1) == tx
  end

  test "resolves post-quantum inputs (pqvin) from the post-quantum outputs they spend" do
    # #3,685,005's 309b61c5… spends 2b0b16f3…'s pqvout 0 and 8c28b3a8…'s pqvout 1;
    # a pqvout's n continues its transaction's vout numbering.
    fixture = fn name ->
      Path.expand("../fixtures/tx/v7_#{name}.json", __DIR__) |> File.read!() |> Jason.decode!()
    end

    outputs = fn txid -> fixture.(txid)["vout"] ++ fixture.(txid)["pqvout"] end
    tx = fixture.("309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45")

    assert [%{"valueSat" => 100_000, "address" => nil}, %{"valueSat" => 90_000}] =
             Prevouts.enrich(tx, outputs)["pqvin"]
  end

  test "leaves a coinbase input alone" do
    tx = %{"vin" => [%{"coinbase" => "0332243300"}]}
    assert Prevouts.enrich(tx, &outputs/1) == tx
  end

  test "lookups stop starting at the budget; the inputs not reached stay unresolved" do
    inputs = for i <- 1..40, do: %{"txid" => "f#{i}", "vout" => 0}

    outputs = fn _txid ->
      Process.sleep(50)

      [
        %{
          "n" => 0,
          "value" => 0.0001,
          "valueZat" => 10_000,
          "scriptPubKey" => %{"addresses" => ["t1A"]}
        }
      ]
    end

    {micros, tx} = :timer.tc(fn -> Prevouts.enrich(%{"vin" => inputs}, outputs, 120) end)
    resolved = Enum.count(tx["vin"], &is_integer(&1["valueSat"]))

    assert resolved >= 8 and resolved < 40
    assert length(tx["vin"]) == 40
    assert micros < 400_000, "took #{div(micros, 1000)} ms for a 120 ms budget"
  end

  test "a cached funding transaction keeps n, zats and address, and reads back as outputs" do
    key = "vouts:packed-#{System.unique_integer([:positive])}"
    Cachex.put(:app_cache, key, [{3, 23_670_635, ["t1A"]}])
    on_exit(fn -> Cachex.del(:app_cache, key) end)

    assert [output] = Prevouts.outputs(String.replace_prefix(key, "vouts:", ""))
    assert output["n"] == 3 and output["valueZat"] == 23_670_635 and output["value"] == 0.23670635

    tx = Prevouts.enrich(%{"vin" => [%{"txid" => "f", "vout" => 3}]}, fn "f" -> [output] end)
    assert [%{"address" => "t1A", "valueSat" => 23_670_635}] = tx["vin"]
  end

  test "past the budget, a funding transaction already cached is still read" do
    key = "vouts:cached-#{System.unique_integer([:positive])}"
    Cachex.put(:app_cache, key, [{0, 500, ["t1A"]}])
    on_exit(fn -> Cachex.del(:app_cache, key) end)
    txid = String.replace_prefix(key, "vouts:", "")

    tx =
      Prevouts.enrich(
        %{"vin" => [%{"txid" => txid, "vout" => 0}, %{"txid" => "uncached", "vout" => 0}]},
        fn _ -> flunk("no node call past the budget") end,
        0
      )

    assert [%{"valueSat" => 500}, unresolved] = tx["vin"]
    refute Map.has_key?(unresolved, "valueSat")
  end
end
