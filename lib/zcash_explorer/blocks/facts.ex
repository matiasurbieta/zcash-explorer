defmodule ZcashExplorer.Blocks.Facts do
  @moduledoc """
  The block page's facts, from the raw getblock(h, 2) map and its
  transactions: interval, fill, the kinds and pools of the lead and the
  filters, and each pool's net change. The coinbase text is
  `TransactionView.coinbase_text/1`, as on the transaction page.
  """
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind

  # Zcash's consensus limit on a block's size.
  @max_size 2_000_000
  # Spec 4.2's display order; any id zebra adds goes last, by its raw id.
  @pools ~w(ironwood sapling orchard sprout transparent lockbox)

  @doc "Seconds since the previous block (its header or block map); nil without one."
  def interval(%{"time" => time}, %{"time" => previous})
      when is_integer(time) and is_integer(previous),
      do: time - previous

  def interval(_block, _previous), do: nil

  @doc """
  The target spacing at `height`, in seconds: on mainnet 150 until Blossom
  (#653,600), 75 until NU7 (#3,543,405), then 25. Other networks moved at
  heights of their own: nil there.
  """
  def target(height) do
    if Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet" do
      cond do
        height < 653_600 -> 150
        height < 3_543_405 -> 75
        true -> 25
      end
    end
  end

  @doc "The block's size as a share of the 2,000,000 B limit: `1.96%`."
  def full(%{"size" => size}), do: Format.percent(size, @max_size)

  @doc "The kinds present in `txs`, with their counts, in spec 4.3's order: `[coinbase: 1, …]`."
  def kinds(txs) do
    counts = Enum.frequencies_by(txs, &Kind.of/1)
    for kind <- Kind.all(), counts[kind], do: {kind, counts[kind]}
  end

  @doc ~S|The shielded pools `txs` touched, with how many touched each: `[{"ironwood", 3}, …]`.|
  def pools(txs) do
    counts = txs |> Enum.flat_map(&Kind.pools/1) |> Enum.frequencies()
    for pool <- @pools, counts[pool], do: {pool, counts[pool]}
  end

  @doc ~S|Every pool's net change in zats (valuePools' valueDeltaZat), in spec 4.2's order: `[{"ironwood", 3280866050}, …]`.|
  def pool_changes(block) do
    for(%{"id" => id, "valueDeltaZat" => zat} <- block["valuePools"] || [], do: {id, zat})
    |> Enum.sort_by(fn {id, _zat} ->
      {Enum.find_index(@pools, &(&1 == id)) || length(@pools), id}
    end)
  end
end
