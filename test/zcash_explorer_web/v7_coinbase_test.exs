defmodule ZcashExplorerWeb.V7CoinbaseTest do
  @moduledoc """
  NU8 (ZIP 248): a v7 coinbase has an empty vin and a top-level `coinbase`
  object. Fixture: testnet block #4,747,972's coinbase, as the node returns it.
  """
  use ExUnit.Case, async: true

  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.TransactionView

  @raw "../fixtures/tx/v7_coinbase_bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e.json"
       |> Path.expand(__DIR__)
       |> File.read!()
       |> Jason.decode!()

  test "is a coinbase with its miner and its coinbase text" do
    assert @raw["vin"] == []
    assert Kind.of(@raw) == :coinbase

    assert [%{"scriptPubKey" => %{"addresses" => ["tmTwLU5Y855hfBZ25ZaWuTvcrqjrCMFAZR9"]}} | _] =
             @raw["vout"]

    assert TransactionView.coinbase_text(@raw) =~ "Foundry Zcash Pool"
  end

  test "a transaction without the object is not a coinbase" do
    refute Kind.of(Map.delete(@raw, "coinbase")) == :coinbase
  end
end
