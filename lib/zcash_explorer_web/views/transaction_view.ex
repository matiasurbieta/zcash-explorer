defmodule ZcashExplorerWeb.TransactionView do
  use ZcashExplorerWeb, :view

  def vin_vout_count(tx) do
    vin_count = length(tx.vin)
    vout_count = length(tx.vout)
    "#{vin_count} / #{vout_count}"
  end

  def vin_count(vin) do
    length(vin)
  end

  def vout_count(vout) do
    length(vout)
  end

  def format_zec(value) when value == nil do
    ""
  end

  def format_zec(value) when value != nil do
    zcash_network = Application.get_env(:zcash_explorer, Zcashex)[:zcash_network]
    currency = if zcash_network == "mainnet", do: "ZEC", else: "TAZ"
    float_value = (value + 0.0) |> :erlang.float_to_binary([:compact, {:decimals, 10}])
    float_value <> " " <> currency
  end

  def orchard_actions(tx) do
    case tx do
      %{orchard: %{actions: actions}} when is_list(actions) -> length(actions)
      _ -> 0
    end
  end

  def ironwood_actions(tx) do
    case tx do
      %{ironwood: %{actions: actions}} when is_list(actions) -> length(actions)
      _ -> 0
    end
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.version >= 5 and
             tx.orchard.actions != nil and
             length(tx.orchard.actions) > 0 and
             tx.orchard.valueBalance > 0 do
    "Transferred from shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.version >= 5 and
             tx.orchard.actions != nil and
             length(tx.orchard.actions) > 0 and
             tx.orchard.valueBalance < 0 do
    "Transferred to shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance < 0.0 and
             tx.version >= 5 do
    "Transferred from/to shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) > 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 do
    "Transferred from shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 do
    "Transferred from/to shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             length(tx.vShieldedSpend) > 0 and
             tx.valueBalance == 0.0 do
    "Transferred from/to shielded pool"
  end

  # functions to get the label for
  # tx with 0 tx fee ?
  # TODO : do more research on how this is possible ?
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) > 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             tx.valueBalance < 0.0 do
    "Transferred to shielded pool"
  end

  # handle when  vjoinsplit is present ( indicated legacy transaction)
  # 1
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and length(tx.vjoinsplit) > 0 and length(tx.vin) > 0 do
    "Transferred to shielded pool"
  end

  # handle when and vjoinsplit is present  and vin == 0 ..
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and length(tx.vjoinsplit) > 0 and length(tx.vin) == 0 do
    "Transferred from shielded pool"
  end

  # handle mixed tx
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) > 0 and
             length(tx.vShieldedOutput) > 0 and
             tx.valueBalance < 0.0 do
    "Transferred to shielded pool"
  end

  # handle public tx
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and length(tx.vjoinsplit) == 0 and length(tx.vin) > 0 do
    "Transferred from/to shielded pool"
  end

  # 3 with value balance
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and length(tx.vjoinsplit) == 0 and length(tx.vin) == 0 and
             length(tx.vout) > 0 and tx.valueBalance > 0 do
    "Transferred from shielded pool"
  end

  # 4 shielded
  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and length(tx.vjoinsplit) == 0 and length(tx.vin) == 0 and
             length(tx.vout) == 0 and tx.valueBalance > 0 do
    "Transferred from shielded pool"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.ironwood != nil and
             tx.ironwood.actions != nil and
             length(tx.ironwood.actions) > 0 and
             tx.ironwood.valueBalance > 0 do
    "Transferred from shielded pool (Ironwood)"
  end

  def get_shielded_pool_label(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.ironwood != nil and
             tx.ironwood.actions != nil and
             length(tx.ironwood.actions) > 0 and
             tx.ironwood.valueBalance < 0 do
    "Transferred to shielded pool (Ironwood)"
  end

  # Catch-all: the guards above enumerate known pool/fee shapes; an unlisted
  # combination must not take down the whole transaction page.
  def get_shielded_pool_label(_tx), do: "Unknown"

  # 247aaa9a1307ab094cc077123867b019a20aa35cc7e394d7607127e146d54922
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.version >= 5 and
             tx.orchard.actions != nil and
             length(tx.orchard.actions) > 0 do
    tx.orchard.valueBalance
  end

  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 and
             tx.ironwood != nil and
             tx.ironwood.actions != nil and
             length(tx.ironwood.actions) > 0 do
    tx.ironwood.valueBalance
  end

  #
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance < 0.0 and
             tx.version >= 5 do
    0
  end

  #
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) > 0 and
             length(tx.vShieldedOutput) == 0 and
             length(tx.vShieldedSpend) == 0 and
             tx.valueBalance == 0.0 do
    Map.get(tx, :vjoinsplit) |> Enum.reduce(0, fn x, acc -> Map.get(x, :vpub_old) + acc end)
  end

  # 0 feed tx ( not legacy )
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             length(tx.vShieldedSpend) > 0 and
             tx.valueBalance == 0.0 do
    0.0
  end

  # mixed
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) > 0 and
             length(tx.vShieldedOutput) > 0 and
             tx.valueBalance < 0.0 do
    abs(tx.valueBalance)
  end

  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) > 0 and
             length(tx.vout) == 0 and
             length(tx.vShieldedOutput) > 0 and
             tx.valueBalance < 0.0 do
    abs(tx.valueBalance)
  end

  # 1
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) > 0 and
             length(tx.vin) > 0 do
    Map.get(tx, :vjoinsplit) |> Enum.reduce(0, fn x, acc -> Map.get(x, :vpub_old) + acc end)
  end

  # 3
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) > 0 and
             tx.valueBalance > 0 do
    abs(tx.valueBalance)
  end

  # 4
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) > 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 do
    val =
      tx
      |> Map.get(:vjoinsplit)
      |> List.flatten()
      |> Enum.reduce(0, fn x, acc -> Map.get(x, :vpub_new) + acc end)
      |> Kernel.+(0.0)

    abs(val)
  end

  # 4 Deshielding legacy
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) > 0 and
             length(tx.vin) == 0 and
             length(tx.vout) > 0 do
    val =
      tx
      |> Map.get(:vjoinsplit)
      |> List.flatten()
      |> Enum.reduce(0, fn x, acc -> Map.get(x, :vpub_new) + acc end)
      |> Kernel.+(0.0)

    abs(val)
  end

  # 4
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) == 0 and
             length(tx.vout) == 0 and
             tx.valueBalance > 0 do
    abs(tx.valueBalance)
  end

  # handle public tx
  def get_shielded_pool_value(tx)
      when tx.vjoinsplit != nil and
             length(tx.vjoinsplit) == 0 and
             length(tx.vin) > 0 do
    0.00
  end

  # Catch-all: the guards above enumerate known pool/fee shapes; an unlisted
  # combination must not take down the whole transaction page.
  def get_shielded_pool_value(_tx), do: 0.0

  @doc "The fee line: exact ZEC, or why there is no number."
  def fee_text(tx, fee, network) do
    cond do
      ZcashExplorerWeb.BlockView.tx_type(tx) == "coinbase" ->
        "No fee"

      is_nil(fee) ->
        "Not available"

      true ->
        "#{ZcashExplorer.Format.zec_plain(fee)} #{if network == "mainnet", do: "ZEC", else: "TAZ"}"
    end
  end
end
