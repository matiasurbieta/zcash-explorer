defmodule ZcashExplorerWeb.BlockView do
  alias ZcashExplorer.Format
  alias ZcashExplorerWeb.CacheControl
  alias ZcashExplorerWeb.TransactionView
  use ZcashExplorerWeb, :view

  def mined_time(nil) do
    "Not yet mined"
  end

  def mined_time(timestamp) do
    "#{Format.datetime(timestamp)} (#{mined_time_rel(timestamp)})"
  end

  # A final page is cached for a day, so it carries no relative age: "(3 min
  # ago)" would read the same for 24 hours.
  def mined_time(timestamp, confirmations) do
    if CacheControl.final?(confirmations),
      do: mined_time_without_rel(timestamp),
      else: mined_time(timestamp)
  end

  @doc "A count only while it can still change; past the reorg window, Final."
  def confirmations_text(n), do: if(CacheControl.final?(n), do: "Final", else: n)

  def mined_time_without_rel(timestamp), do: Format.datetime(timestamp)

  def mined_time_rel(timestamp), do: Format.age(System.os_time(:second) - timestamp) <> " ago"

  def transaction_count(txs) do
    txs |> length()
  end

  def vin_count(txs) do
    txs |> Enum.reduce(0, fn x, acc -> length(x.vin) + acc end)
  end

  def vout_count(txs) do
    txs |> Enum.reduce(0, fn x, acc -> length(x.vout) + acc end)
  end

  def is_coinbase_tx?(nil), do: false

  def is_coinbase_tx?(tx) when tx.vin == [] do
    false
  end

  def is_coinbase_tx?(tx) when length(tx.vin) > 0 do
    first_tx = tx.vin |> List.first()

    case Map.fetch(first_tx, :coinbase) do
      {:ok, nil} -> false
      {:ok, _value} -> true
      :error -> false
    end
  end

  def get_coinbase_hex(tx) do
    tx
    |> Map.get(:vin)
    |> List.first()
    |> Map.get(:coinbase)
    |> decode_coinbase_tx_hex()

    # |> String.normalize(:nfkc)
  end

  def decode_coinbase_tx_hex(coinbase_hex)
      when is_binary(coinbase_hex) do
    try do
      coinbase_binary = Base.decode16!(coinbase_hex, case: :mixed)
      coinbase_list = :erlang.binary_to_list(coinbase_binary)
      List.to_string(coinbase_list)
    rescue
      _e in ArgumentError -> "unable to decode coinbase hex"
    end
  end

  # A shielded coinbase output has no scriptPubKey.addresses, so every hop here
  # has to tolerate nil instead of blowing up the whole block page.
  def mined_by(txs) do
    first_trx = List.first(List.wrap(txs))

    if is_coinbase_tx?(first_trx) do
      first_trx
      |> Map.get(:vout)
      |> List.wrap()
      |> List.first()
      |> get_field(:scriptPubKey)
      |> get_field(:addresses)
      |> List.wrap()
      |> List.first()
    end
  end

  defp get_field(nil, _key), do: nil
  defp get_field(map, key), do: Map.get(map, key)

  def input_total(txs) do
    [_hd | tail] = txs

    tail
    |> Enum.map(fn x -> Map.get(x, :vin) end)
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> (Map.get(x, :value) || 0) + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  def output_total(txs) do
    txs
    |> Enum.map(fn x -> Map.get(x, :vout) end)
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> (Map.get(x, :value) || 0) + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  def tx_out_total(%Zcashex.Transaction{} = tx) do
    tx
    |> Map.get(:vout)
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> (Map.get(x, :value) || 0) + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  def tx_out_total(tx) when is_map(tx) do
    tx
    |> Map.get("vout")
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> Map.get(x, "value") + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  # detect if a transaction is Public
  # https://z.cash/technology/
  def transparent_in_and_out(tx) do
    length(tx.vin) > 0 and length(tx.vout) > 0
  end

  def contains_sprout(tx) do
    length(tx.vjoinsplit) > 0
  end

  def contains_orchard(tx) do
    TransactionView.orchard_actions(tx) > 0
  end

  def contains_ironwood(tx) do
    TransactionView.ironwood_actions(tx) > 0
  end

  def get_joinsplit_count(tx) do
    length(tx.vjoinsplit)
  end

  def contains_sapling(tx) do
    value_balance = Map.get(tx, :valueBalance) || 0.0
    vshielded_spend = Map.get(tx, :vShieldedSpend) || []
    vshielded_output = Map.get(tx, :vShieldedOutput) || []
    value_balance != 0.0 and (length(vshielded_spend) > 0 || length(vshielded_output) > 0)
  end

  def is_shielded_tx?(tx) do
    !transparent_in_and_out(tx) and
      (contains_sprout(tx) or contains_sapling(tx) or contains_orchard(tx) or
         contains_ironwood(tx))
  end

  def is_transparent_tx?(tx) do
    value_balance = Map.get(tx, :valueBalance) || 0.0
    vshielded_spend = Map.get(tx, :vShieldedSpend) || []
    vshielded_output = Map.get(tx, :vShieldedOutput) || []

    transparent_in_and_out(tx) && length(tx.vjoinsplit) == 0 && value_balance == 0.0 &&
      length(vshielded_spend) == 0 && length(vshielded_output) == 0
  end

  def is_mixed_tx?(tx) do
    t_in_or_out = length(tx.vin) > 0 or length(tx.vout) > 0

    t_in_or_out and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def is_shielding(tx) do
    tin_and_zout = length(tx.vin) > 0 and length(tx.vout) == 0

    tin_and_zout and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def is_deshielding(tx) do
    zin_and_tout = length(tx.vin) == 0 and length(tx.vout) > 0

    zin_and_tout and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def tx_type(tx) do
    cond do
      is_coinbase_tx?(tx) ->
        "coinbase"

      is_mixed_tx?(tx) ->
        cond do
          is_shielding(tx) -> "shielding"
          is_deshielding(tx) -> "deshielding"
          true -> "mixed"
        end

      is_shielded_tx?(tx) ->
        "shielded"

      is_transparent_tx?(tx) ->
        "transparent"

      true ->
        "unknown"
    end
  end
end
