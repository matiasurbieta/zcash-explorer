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

  test "leaves a coinbase input alone" do
    tx = %{"vin" => [%{"coinbase" => "0332243300"}]}
    assert Prevouts.enrich(tx, &outputs/1) == tx
  end
end
