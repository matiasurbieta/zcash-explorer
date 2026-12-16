defmodule ZcashExplorerWeb.Strip do
  @moduledoc """
  The status strip's figures, read only from the warmers' cache, so drawing it
  never calls the node. nil while the cache holds no blocks (the node is
  booting); any other figure the cache lacks is left out, never shown as 0.
  """
  alias ZcashExplorer.{Cache, Home}

  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT); below that a
  # block is final.
  @reorg_window 99
  # A tip older than this turns the strip into the "node may be behind" warning.
  @stale_after 600

  def current(now \\ System.os_time(:second)),
    do: build(Cache.get("recent_blocks"), mempool(Cache.get("raw_mempool")), now)

  @doc """
  The strip for `blocks` (RecentBlocks' window, newest first) and `mempool`
  (`mempool/1`'s summary). Home builds it from what the warmers push, since
  they push before the cache holds it.
  """
  def build(blocks, mempool, now) do
    case blocks do
      [%{"height" => tip, "time" => time} | _] when is_integer(tip) and is_integer(time) ->
        %{
          tip: tip,
          final: max(tip - @reorg_window, 0),
          time: time |> DateTime.from_unix!() |> DateTime.to_iso8601(),
          age: max(now - time, 0),
          stale: now - time > @stale_after,
          mempool: mempool,
          shielded: shielded(Cache.get("metrics")),
          peers: count(Cache.get("zcash_nodes")),
          # "as of": when these figures were read
          as_of: now
        }

      _ ->
        nil
    end
  end

  @doc "getrawmempool's transactions as `%{count, bytes}`; nil when not cached."
  def mempool(txs) when is_list(txs),
    do: %{
      count: length(txs),
      bytes: Enum.sum(for %{"info" => %{"size" => s}} <- txs, is_integer(s), do: s)
    }

  def mempool(_), do: nil

  defp count(peers) when is_list(peers), do: length(peers)
  defp count(_), do: nil

  defp shielded(metrics) do
    with %{share: share} <- Home.privacy(metrics), do: share
  end
end
