defmodule ZcashExplorer.Transactions.Fee do
  @moduledoc """
  The fee a transaction paid, in zats, from the raw getrawtransaction map.

  One rule for every shape: what enters (transparent inputs, plus each
  shielded pool's value balance, plus Sprout's vpub_new) minus what leaves
  (transparent outputs, plus Sprout's vpub_old). A positive value balance is
  value leaving a pool into the transaction, so it counts as input.

  Transparent inputs carry no value in zebra's reply: `Prevouts.enrich/2` adds
  `valueSat` first. An input it could not resolve leaves the fee unknown
  (nil), never a wrong number. A coinbase pays no fee (nil too).
  """

  def zat(%{"vin" => [%{"coinbase" => _} | _]}), do: nil
  # NU8 (ZIP 248): a v7 coinbase has an empty vin and a top-level `coinbase` object.
  def zat(%{"coinbase" => %{}}), do: nil
  # ponytail: v7 adds post-quantum inputs (pqvin) this rule does not count, so
  # the fee stays unknown rather than wrong, and a block holding one is never
  # "whole" (cached 15 s, not a day). Read v7's explicit fee once one is captured.
  def zat(%{"version" => version}) when is_integer(version) and version >= 7, do: nil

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

  defp sum(nil, _key), do: 0
  defp sum(list, key), do: Enum.reduce(list, 0, &(&2 + (&1[key] || 0)))

  # zebra sends these as JSON integers; the struct casts made them floats once.
  defp balance(nil), do: 0
  defp balance(zat) when is_integer(zat), do: zat
  defp balance(zat) when is_float(zat), do: trunc(zat)
end
