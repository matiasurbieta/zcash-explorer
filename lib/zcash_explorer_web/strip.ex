defmodule ZcashExplorerWeb.Strip do
  @moduledoc """
  The status strip's figures, read only from the warmers' cache, so drawing it
  never calls the node. nil while the cache holds no blocks (the node is
  booting); any other figure the cache lacks is left out, never shown as 0.
  """
  alias ZcashExplorer.{Cache, Format}

  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT); below that a
  # block is final.
  @reorg_window 99
  # A tip older than this turns the strip into the "node may be behind" warning.
  @stale_after 600
  @shielded_pools ~w(sprout sapling orchard ironwood)

  def current(now \\ System.os_time(:second)) do
    case Cache.get("recent_blocks") do
      [%{"height" => tip, "time" => time} | _] when is_integer(tip) and is_integer(time) ->
        %{
          tip: tip,
          final: max(tip - @reorg_window, 0),
          time: time |> DateTime.from_unix!() |> DateTime.to_iso8601(),
          age: max(now - time, 0),
          stale: now - time > @stale_after,
          mempool: mempool(Cache.get("raw_mempool")),
          shielded: shielded(Cache.get("metrics")),
          peers: count(Cache.get("zcash_nodes")),
          # "as of": when these figures were read
          as_of: now
        }

      _ ->
        nil
    end
  end

  defp mempool(txs) when is_list(txs),
    do: %{
      count: length(txs),
      bytes: Enum.sum(for %{"info" => %{"size" => s}} <- txs, is_integer(s), do: s)
    }

  defp mempool(_), do: nil

  defp count(peers) when is_list(peers), do: length(peers)
  defp count(_), do: nil

  defp shielded(%{"valuePools" => [_ | _] = pools, "chainSupply" => supply}) do
    shielded = Enum.sum(for %{"id" => id} = pool <- pools, id in @shielded_pools, do: zat(pool))
    if zat(supply) > 0, do: Format.percent(shielded, zat(supply))
  end

  defp shielded(_), do: nil

  # Same reading as /api/v1/supply: zebra's integer field, else the float one.
  defp zat(%{"chainValueZat" => zat}) when is_integer(zat), do: zat
  defp zat(%{"chainValue" => zec}) when is_number(zec), do: round(zec * 100_000_000)
  defp zat(_), do: 0
end
