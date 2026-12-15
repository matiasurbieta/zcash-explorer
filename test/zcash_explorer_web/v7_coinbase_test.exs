defmodule ZcashExplorerWeb.V7CoinbaseTest do
  @moduledoc """
  NU8 (ZIP 248): a v7 coinbase has an empty vin and a top-level `coinbase`
  object. Fixture: testnet block #4,747,972's coinbase, as the node returns it.
  """
  use ExUnit.Case, async: true

  alias ZcashExplorerWeb.BlockView

  @raw "../fixtures/tx/v7_coinbase_bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e.json"
       |> Path.expand(__DIR__)
       |> File.read!()
       |> Jason.decode!()

  test "is a coinbase with its miner and its coinbase text" do
    tx = Zcashex.Transaction.from_map(@raw)

    assert tx.vin == []
    assert BlockView.tx_type(tx) == "coinbase"
    assert BlockView.mined_by([tx]) == "tmTwLU5Y855hfBZ25ZaWuTvcrqjrCMFAZR9"
    assert BlockView.get_coinbase_hex(tx) =~ "Foundry Zcash Pool"
  end

  test "a transaction without the object is not a coinbase" do
    tx = Zcashex.Transaction.from_map(Map.delete(@raw, "coinbase"))
    refute BlockView.tx_type(tx) == "coinbase"
  end
end
