defmodule ZcashExplorer.Transactions.Fee do
  @moduledoc """
  The fee a transaction paid, in zats, from the raw getrawtransaction map.

  One rule for every shape: what enters (transparent inputs, plus each
  shielded pool's value balance, plus Sprout's vpub_new) minus what leaves
  (transparent outputs, plus Sprout's vpub_old). A positive value balance is
  value leaving a pool into the transaction, so it counts as input.

  Transparent inputs carry no value in zebra's reply: `Prevouts.enrich/2` adds
  `valueSat` first. An input it could not resolve leaves the fee unknown
  (nil), never a wrong number. A coinbase pays no fee (nil too). A v7
  transaction (NU8) states its fee, `stated/1`.
  """

  def zat(%{"vin" => [%{"coinbase" => _} | _]}), do: nil
  # NU8 (ZIP 248): a v7 coinbase has an empty vin and a top-level `coinbase` object.
  def zat(%{"coinbase" => %{}}), do: nil
  # A v7 transaction (NU8) states its fee, so no input is needed: the rule
  # below would miss its post-quantum inputs and outputs.
  def zat(%{"version" => version} = tx) when is_integer(version) and version >= 7,
    do: if(entry = stated(tx), do: -entry)

  def zat(%{} = tx) do
    inputs = Enum.map(tx["vin"] || [], & &1["valueSat"])

    if Enum.all?(inputs, &is_integer/1) do
      Enum.sum(inputs) - sum(tx["vout"], "valueZat") +
        balance(tx["valueBalanceZat"]) +
        balance(get_in(tx, ["orchard", "valueBalanceZat"])) +
        balance(get_in(tx, ["ironwood", "valueBalanceZat"])) +
        sum(tx["vjoinsplit"], "vpub_newZat") - sum(tx["vjoinsplit"], "vpub_oldZat")
    end
  end

  @doc """
  A v7 transaction's fee entry (ZIP 2002: valuePoolDeltas' bundleType 5), in
  zats: negative in a transaction, which pays it; in a coinbase, the block's
  fees, which it collects. zebra leaves out an entry of 0. nil without
  valuePoolDeltas (before v7).
  """
  def stated(%{"valuePoolDeltas" => deltas}) when is_list(deltas),
    do: Enum.sum(for %{"bundleType" => 5, "valueZat" => zat} <- deltas, do: zat)

  def stated(_tx), do: nil

  @doc """
  What a v7 transaction removes from circulation (ZIP 233: valuePoolDeltas'
  bundleType 6, which takes it from the transaction), in zats; nil when it
  removes nothing.
  """
  def removed(%{"valuePoolDeltas" => deltas}) when is_list(deltas) do
    case Enum.sum(for %{"bundleType" => 6, "valueZat" => zat} <- deltas, do: abs(zat)) do
      0 -> nil
      zat -> zat
    end
  end

  def removed(_tx), do: nil

  defp sum(nil, _key), do: 0
  defp sum(list, key), do: Enum.reduce(list, 0, &(&2 + (&1[key] || 0)))

  # zebra sends these as JSON integers; the struct casts made them floats once.
  defp balance(nil), do: 0
  defp balance(zat) when is_integer(zat), do: zat
  defp balance(zat) when is_float(zat), do: trunc(zat)
end
