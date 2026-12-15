defmodule ZcashExplorer.Blocks.RecentBlocks do
  @moduledoc """
  Keeps the last #{21} blocks and builds the home page's recent blocks and
  recent transactions from them.

  This replaces two warmers that each re-fetched the same 21 full blocks every
  15s, the second one also calling getrawtransaction for 20 transactions the
  verbosity-2 blocks already contained. Now a tick costs one getbestblockhash
  while the tip stands still, and getblockcount plus one getblock for the tip
  and one per new block when it moves.

  Blocks near the tip can be reverted by a reorg (zebra finalizes only beyond
  99 blocks), so cached blocks are re-checked every tick: walking down from the
  freshly fetched tip, a block whose `previousblockhash` doesn't match the cached
  block below it means that cached block left the best chain, and it is fetched
  again. When the best hash changes the tip itself is re-fetched, so a
  competing block at the same height is caught too.
  """
  use Cachex.Warmer
  require Logger

  alias ZcashExplorer.Cache
  alias ZcashExplorerWeb.BlockView

  @window 21
  @recent_txs 20

  def interval, do: :timer.seconds(15)

  def execute(_state) do
    with {:ok, best} <- Zcashex.getbestblockhash(),
         [_ | _] = blocks <-
           update(
             Cache.get("recent_blocks", []),
             best,
             &Zcashex.getblockcount/0,
             &Zcashex.getblock(&1, 2)
           ) do
      block_cache = Enum.map(blocks, &block_summary/1)
      transaction_cache = recent_transactions(blocks)

      # The home page LiveViews used to re-read the cache every second per
      # viewer; they now get the lists pushed once per tick, reorgs included.
      Phoenix.PubSub.broadcast(
        ZcashExplorer.PubSub,
        "recent_blocks",
        {:recent_blocks, block_cache, transaction_cache}
      )

      {:ok,
       [
         {"recent_blocks", blocks},
         {"block_cache", block_cache},
         {"transaction_cache", transaction_cache}
       ]}
    else
      other ->
        Logger.error("Error while warming the recent blocks cache. #{inspect(other)}")
        :ignore
    end
  end

  @doc """
  The window for the node's best block hash `best`. Between blocks the head
  has not moved and nothing is fetched (this used to re-fetch the tip at
  verbosity 2, up to ~600 KB, every 15 s); otherwise the window is refreshed
  up to the current tip.
  """
  def update([%{"hash" => best} | _] = cached, best, _tip, _fetch), do: cached

  def update(cached, _best, tip, fetch) do
    with {:ok, tip} <- tip.(), do: refresh(cached, tip, fetch)
  end

  @doc """
  Brings `cached` (blocks, newest first) up to `tip`, fetching blocks with
  `fetch.(height)`, and returns the window newest first. A failed fetch keeps
  whatever was cached for that height.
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
      {:ok, %{} = block} -> Map.put(blocks, h, drop_raw_hex(block))
      _ -> blocks
    end
  end

  # The raw hex doubles the size of every transaction and nothing here reads it.
  defp drop_raw_hex(block) do
    Map.update(block, "tx", [], fn txs ->
      Enum.map(txs, fn
        %{} = tx -> Map.delete(tx, "hex")
        txid -> txid
      end)
    end)
  end

  defp block_summary(block) do
    block = Zcashex.Block.from_map(block)

    %{
      "height" => block.height,
      "size" => block.size,
      "hash" => block.hash,
      "time" => BlockView.mined_time(block.time),
      "tx_count" => BlockView.transaction_count(block.tx),
      "output_total" => BlockView.output_total(block.tx)
    }
  end

  defp recent_transactions(blocks) do
    blocks
    |> Enum.flat_map(&(&1["tx"] || []))
    |> Enum.take(@recent_txs)
    |> Enum.map(fn tx ->
      tx = Zcashex.Transaction.from_map(tx)

      %{
        "txid" => tx.txid,
        "block_height" => tx.height,
        "time" => BlockView.mined_time(tx.time),
        "tx_out_total" => BlockView.tx_out_total(tx),
        "size" => tx.size,
        "type" => BlockView.tx_type(tx)
      }
    end)
  end
end
