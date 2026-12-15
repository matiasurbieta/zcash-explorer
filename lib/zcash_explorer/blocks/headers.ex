defmodule ZcashExplorer.Blocks.Headers do
  @moduledoc """
  Light block summaries for a height range, as the /blocks page and
  /api/v1/blocks list them.

  Bots poll /blocks continuously and every miss used to cost a getblock plus a
  getblockheader per listed block through the single Zcashex process, which
  pushed responses past nginx's 36 s proxy_read_timeout. Now it is one
  getblock(h, 1) per block (it already carries time and difficulty), and
  Cachex.fetch/3 collapses concurrent callers onto one computation.
  """

  # zebra finalizes blocks deeper than this; a listing entirely below it can't
  # change, so it is kept for the cache-wide hour instead of 15 s.
  @reorg_window 100

  @doc "Summaries from `from_block` down to `to_block`, newest first."
  def range(to_block, from_block) do
    key = "block_headers:#{to_block}:#{from_block}"

    case Cachex.fetch(:app_cache, key, fn -> {:commit, fetch(to_block, from_block)} end) do
      # Only the run that computed the value sets the TTL. Refreshing it on
      # every hit would slide the expiry forward under steady traffic and the
      # listing would never refresh. This Cachex version ignores a per-commit
      # ttl, so without it the entry would inherit the cache-wide 1h default.
      {:commit, headers} ->
        unless final?(from_block), do: Cachex.expire(:app_cache, key, :timer.seconds(15))
        headers

      {:ok, headers} ->
        headers

      _ ->
        []
    end
  end

  @doc "Whether `height` is past the reorg window at the cached tip."
  def final?(height) do
    case tip() do
      tip when is_integer(tip) -> height <= tip - @reorg_window
      _ -> false
    end
  end

  @doc "The tip the metrics warmer saw last, or nil on a cold cache."
  def tip, do: ZcashExplorer.Cache.field("metrics", "blocks")

  defp fetch(to_block, from_block) do
    to_block..from_block
    |> Task.async_stream(&summary/1,
      max_concurrency: System.schedulers_online() * 2,
      ordered: false,
      timeout: 20_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, {:ok, header}} -> [header]
      _ -> []
    end)
    |> Enum.sort_by(& &1["height"], :desc)
  end

  # The txid list and the Equihash solution are most of the reply and nothing
  # listed reads them.
  defp summary(height) do
    with {:ok, %{} = block} <- Zcashex.getblock(height, 1) do
      {:ok,
       block
       |> Map.take(~w(hash height time size difficulty confirmations previousblockhash))
       |> Map.put("tx_count", length(block["tx"] || []))}
    end
  end
end
