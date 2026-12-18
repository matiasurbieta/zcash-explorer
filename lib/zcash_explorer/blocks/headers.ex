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

  @doc """
  `{:ok, summaries}` from `from_block` down to `to_block`, newest first, or
  `:error`. A listing is whole or not at all: a height that fails is asked
  for once more, and if any still fails nothing is returned or cached. Only
  heights above both the cached tip and every block the node gave may fail
  and be left out: not mined yet, as the newer-page link can ask for.
  """
  def range(to_block, from_block) do
    key = "block_headers:#{to_block}:#{from_block}"

    case Cachex.fetch(
           :app_cache,
           key,
           ZcashExplorer.SlowLog.carry(fn -> fetch(to_block, from_block) end)
         ) do
      # Only the run that computed the value sets the TTL. Refreshing it on
      # every hit would slide the expiry forward under steady traffic and the
      # listing would never refresh. This Cachex version ignores a per-commit
      # ttl, so without it the entry would inherit the cache-wide 1h default.
      {:commit, headers} ->
        unless final?(from_block), do: Cachex.expire(:app_cache, key, :timer.seconds(15))
        {:ok, headers}

      {:ok, headers} ->
        {:ok, headers}

      {:ignore, result} ->
        result

      _ ->
        :error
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
    tip = tip()
    {headers, failed} = summaries(Enum.to_list(to_block..from_block))

    # Asked again: only a quick refusal, among blocks the node did give, of a
    # height it should have. A second wait on a timeout would pass nginx's;
    # a listing that failed whole means the node is down.
    {again, given_up} =
      Enum.split_with(failed, fn {height, slow?} ->
        headers != [] and not slow? and not above?(height, tip)
      end)

    {retried, failed_again} = summaries(Enum.map(again, &elem(&1, 0)))
    headers = Enum.sort_by(headers ++ retried, & &1["height"], :desc)
    newest = headers |> Enum.map(& &1["height"]) |> Enum.max(fn -> -1 end)

    if Enum.all?(given_up ++ failed_again, fn {h, _} -> above?(h, tip) and h > newest end),
      do: {:commit, headers},
      else: {:ignore, :error}
  end

  defp above?(height, tip), do: is_integer(tip) and height > tip

  # {summaries, [{height, slow?}]} for the heights that failed
  defp summaries(heights) do
    heights
    |> Task.async_stream(&summary/1,
      max_concurrency: System.schedulers_online() * 2,
      timeout: 20_000,
      on_timeout: :kill_task
    )
    |> Enum.zip(heights)
    |> Enum.reduce({[], []}, fn
      {{:ok, {:ok, header}}, _height}, {ok, failed} -> {[header | ok], failed}
      {result, height}, {ok, failed} -> {ok, [{height, slow?(result)} | failed]}
    end)
  end

  defp slow?({:exit, :timeout}), do: true
  defp slow?({:ok, {:error, "timeout"}}), do: true
  defp slow?(_result), do: false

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
