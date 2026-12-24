defmodule ZcashExplorer.Transactions.Kind do
  @moduledoc """
  The kind of a transaction (spec 4.3) and the shielded pools it touched, from
  the raw getrawtransaction map.

  A pool counts as touched when the transaction carries its parts: Sprout
  JoinSplits, Sapling spends or outputs, Orchard or Ironwood actions. Never by
  value, so a Sapling transaction whose value balance is 0 still touched
  Sapling (the old classifier called it "unknown").
  """

  alias ZcashExplorer.Addresses.Unified

  # Spec 4.3's fixed order, sealed to open. The ids are the board's class and
  # filter names (k-fully, value="migration").
  @kinds [:coinbase, :fully, :migration, :shielding, :deshielding, :mixed, :transparent]
  @labels %{
    coinbase: "Coinbase",
    fully: "Fully shielded",
    migration: "Pool migration",
    shielding: "Shielding",
    deshielding: "Deshielding",
    mixed: "Mixed",
    transparent: "Transparent"
  }

  @doc "The 7 kinds in the order bars, legends and filters list them."
  def all, do: @kinds

  def label(kind), do: Map.fetch!(@labels, kind)

  def of(%{"vin" => [%{"coinbase" => _} | _]}), do: :coinbase
  # NU8 (ZIP 248): a v7 coinbase has no inputs and a top-level coinbase object.
  def of(%{"coinbase" => %{}}), do: :coinbase

  def of(tx) do
    # outputs/1 would write each post-quantum output's string, unused here.
    case {pools(tx), inputs(tx) != [], (tx["vout"] || []) ++ (tx["pqvout"] || []) != []} do
      {[], _in, _out} -> :transparent
      {_pools, true, true} -> :mixed
      {_pools, true, false} -> :shielding
      {_pools, false, true} -> :deshielding
      {[_one], false, false} -> :fully
      {_several, false, false} -> :migration
    end
  end

  @doc """
  The transparent inputs of `tx`: since NU8 (v7) also the post-quantum ones
  (`pqvin`, ZIP 273), which spend outputs that carry a commitment instead of
  an address.
  """
  def inputs(tx), do: (tx["vin"] || []) ++ (tx["pqvin"] || [])

  @doc """
  The transparent outputs of `tx`, the post-quantum ones (`pqvout`) last, as
  zebra numbers them. A post-quantum output's address is its receiver's lookup
  string (`Unified.lookup/2`), as zebra's address index names it.
  """
  def outputs(tx) do
    network = Application.get_env(:zcash_explorer, Zcashex)[:zcash_network]

    (tx["vout"] || []) ++
      for out <- tx["pqvout"] || [] do
        case Unified.lookup(out, network) do
          nil -> out
          lookup -> Map.put_new(out, "scriptPubKey", %{"addresses" => [lookup]})
        end
      end
  end

  @doc ~S|The pools `tx` touched, as valuePools ids in spec 4.2's order: `["ironwood"]`.|
  def pools(tx) do
    for {id, parts} <- [
          {"ironwood", get_in(tx, ["ironwood", "actions"])},
          {"sapling", (tx["vShieldedSpend"] || []) ++ (tx["vShieldedOutput"] || [])},
          {"orchard", get_in(tx, ["orchard", "actions"])},
          {"sprout", tx["vjoinsplit"]}
        ],
        parts not in [nil, []],
        do: id
  end

  @doc """
  Zats that entered `pool` in `tx`; negative when value left it. A value
  balance counts the other way (positive is value leaving the pool), and
  Sprout's vpub_old enters the pool while vpub_new leaves it.
  """
  def change(tx, "sprout"),
    do: Enum.sum(for j <- tx["vjoinsplit"] || [], do: j["vpub_oldZat"] - j["vpub_newZat"])

  def change(tx, "sapling"), do: -(tx["valueBalanceZat"] || 0)
  def change(tx, pool), do: -(get_in(tx, [pool, "valueBalanceZat"]) || 0)
end
