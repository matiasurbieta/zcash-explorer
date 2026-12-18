defmodule ZcashExplorer.Blocks.RecentBlocks do
  @moduledoc """
  Keeps the last #{21} blocks, slimmed to what Home, the strip and the
  upgrade estimates read, and pushes them on the `recent_blocks` topic when the
  head changes.

  A tick costs one getbestblockhash while the tip stands still, and
  getblockcount plus one getblock for the tip and one per new block when it
  moves. Each tick's window also goes to `Blocks.Stats`, which keeps a row
  per block for the 24-hour figures: no call of its own.

  Blocks near the tip can be reverted by a reorg (zebra finalizes only beyond
  99 blocks), so cached blocks are re-checked every tick: walking down from the
  freshly fetched tip, a block whose `previousblockhash` doesn't match the cached
  block below it means that cached block left the best chain, and it is fetched
  again. When the best hash changes the tip itself is re-fetched, so a
  competing block at the same height is caught too.
  """
  use Cachex.Warmer
  require Logger

  alias ZcashExplorer.Blocks.Stats
  alias ZcashExplorer.Cache
  alias ZcashExplorer.Transactions.{Kind, Summary}

  @window 21
  # Examples kept per block, for Home's "Recent transactions".
  @examples 10

  def interval, do: :timer.seconds(15)

  def execute(_state) do
    cached = Cache.get("recent_blocks", [])

    with {:ok, best} <- Zcashex.getbestblockhash(),
         [_ | _] = blocks <-
           update(cached, best, &Zcashex.getblockcount/0, &Zcashex.getblock(&1, 2)) do
      # Home's lane is pushed once per new head, reorgs included; a tick
      # that finds the same head pushes nothing.
      if head(blocks) != head(cached),
        do:
          Phoenix.PubSub.broadcast(
            ZcashExplorer.PubSub,
            "recent_blocks",
            {:recent_blocks, blocks}
          )

      # Every tick, so the store also sees when it may start its backfill.
      Stats.feed(blocks)

      # Rewritten every tick even when unchanged, so the cache's one-hour
      # expiry never drops it.
      {:ok, [{"recent_blocks", blocks}]}
    else
      other ->
        Logger.error("Error while warming the recent blocks cache. #{inspect(other)}")
        :ignore
    end
  end

  defp head([%{"hash" => hash} | _]), do: hash
  defp head(_empty), do: nil

  @doc """
  The window for the node's best block hash `best`. Between blocks the head
  has not moved and nothing is fetched; otherwise the window is refreshed up
  to the current tip.
  """
  def update([%{"hash" => best} | _] = cached, best, _tip, _fetch), do: cached

  def update(cached, _best, tip, fetch) do
    with {:ok, tip} <- tip.(), do: refresh(cached, tip, fetch)
  end

  @doc """
  Brings `cached` (blocks, newest first) up to `tip`, fetching blocks with
  `fetch.(height)` (getblock at verbosity 2), and returns the window newest
  first, each block `slim/1`. A failed fetch keeps whatever was cached for
  that height.
  """
  def refresh(cached, tip, fetch) do
    low = max(tip - @window + 1, 0)
    known = for %{"height" => h} = block <- cached, h in low..tip, into: %{}, do: {h, block}

    low..tip
    |> Enum.reduce(known, fn h, blocks ->
      if h == tip or not Map.has_key?(blocks, h), do: put_fetched(blocks, h, fetch), else: blocks
    end)
    |> relink(tip, low, fetch)
    |> Map.values()
    |> Enum.sort_by(& &1["height"], :desc)
  end

  defp relink(blocks, h, low, _fetch) when h <= low, do: blocks

  defp relink(blocks, h, low, fetch) do
    case {blocks[h], blocks[h - 1]} do
      {%{"previousblockhash" => parent}, %{"hash" => hash}} when parent != hash ->
        blocks |> put_fetched(h - 1, fetch) |> relink(h - 1, low, fetch)

      _ ->
        relink(blocks, h - 1, low, fetch)
    end
  end

  defp put_fetched(blocks, h, fetch) do
    case fetch.(h) do
      {:ok, %{} = block} -> Map.put(blocks, h, slim(block))
      _ -> blocks
    end
  end

  @doc """
  A getblock(h, 2) answer as the window keeps it: the header fields, the
  count of each `Transactions.Kind`, and up to #{@examples} transactions as
  `%{"txid", "kind", "size", "summary"}` (the summary is `Summary.parts/3`
  without the kind). The first transaction of each kind is always among them,
  so every kind in the window has an example. A full block at verbosity 2 runs
  to megabytes; this is a few kB.
  """
  def slim(%{"tx" => txs} = block) do
    unit = if mainnet?(), do: "ZEC", else: "TAZ"
    # zebra may leave a block's transactions without their height, which the
    # coinbase sentence names.
    txs = for tx <- txs, do: {Kind.of(tx), Map.put(tx, "height", block["height"])}
    firsts = Enum.uniq_by(txs, &elem(&1, 0))
    examples = firsts ++ Enum.take(txs -- firsts, @examples - length(firsts))

    %{
      "height" => block["height"],
      "hash" => block["hash"],
      "previousblockhash" => block["previousblockhash"],
      "time" => block["time"],
      "size" => block["size"],
      "tx_count" => length(txs),
      "kinds" => Enum.frequencies_by(txs, &elem(&1, 0)),
      "txs" =>
        for {kind, tx} <- examples do
          %{
            "txid" => tx["txid"],
            "kind" => kind,
            "size" => tx["size"],
            "summary" => Summary.parts(tx, nil, kind: false, unit: unit)
          }
        end
    }
  end

  defp mainnet?, do: Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet"
end
