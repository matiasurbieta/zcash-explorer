defmodule ZcashExplorer.Blocks.PostQuantum do
  @moduledoc """
  The post-quantum coins (ZIP 273) not spent yet. zebra keeps them inside the
  transparent pool and reports no total of their own, so this counts them:
  from NU8's activation block on, each `pqvout` adds a coin and each `pqvin`
  removes the one it spends.

  Only final blocks are read (100 confirmations: zebra can't reorg them), so
  nothing counted is ever undone; the figure is "as of" the last final block.
  The count lives under "post_quantum" as `%{"height" => last block read,
  "final" => that tick's last final block, "coins" => %{"txid:n" => zat}}`.

  The same blocks give the ZIP 233 removals, which zebra adds to
  nsmValueBalance with the fees' share but never lists: `"removals" =>
  [[txid, height, zat]]`, oldest first.

  Every 100 blocks the count is also given to `Blocks.Stats` to keep, so
  with a `DATA_DIR` a new container goes on from there; without one it counts
  again from NU8 (about 3,456 blocks a day of chain, at most 500 per tick).
  Each block read is also shown to the store, which keeps the rows of the
  last day: blocks it then does not ask for.

  ponytail: the whole coins map is written at once; give each coin its own
  row if it grows to megabytes.
  """
  use Cachex.Warmer
  require Logger

  alias ZcashExplorer.{Cache, Upgrades}
  alias ZcashExplorer.Blocks.Stats
  alias ZcashExplorer.Transactions.Fee

  @batch 500
  @final 100

  def interval, do: :timer.seconds(15)

  def execute(_state) do
    metrics = Cache.get("metrics") || %{}

    with tip when is_integer(tip) <- metrics["blocks"],
         %{height: nu8, status: :active} <- nu8(metrics) do
      state =
        Cache.get("post_quantum") || kept(nu8) ||
          %{"height" => nu8 - 1, "coins" => %{}, "removals" => []}

      counted = advance(state, tip - @final + 1, &read(&1, tip))

      if div(counted["height"], 100) > div(state["height"], 100),
        do: Stats.keep("post_quantum", counted)

      {:ok, [{"post_quantum", counted}]}
    else
      _ -> :ignore
    end
  end

  defp nu8(%{"upgrades" => %{}} = metrics),
    do: Enum.find(Upgrades.list(metrics), &(&1.name == "NU8"))

  defp nu8(_metrics), do: nil

  # The count a previous run kept: only final blocks are in it, so it stands.
  # One kept before the removals were listed is counted again from NU8.
  defp kept(nu8) do
    case Stats.kept("post_quantum") do
      %{"height" => h, "coins" => %{}, "removals" => rows} = state
      when is_integer(h) and h >= nu8 - 1 and is_list(rows) ->
        state

      _none ->
        nil
    end
  end

  defp read(h, tip) do
    with {:ok, %{"tx" => _} = block} = answer <- Zcashex.getblock(h, 2) do
      Stats.note(block, tip)
      answer
    end
  end

  @doc """
  Reads the blocks after `state`'s up to `final` (at most #{@batch}, 4 at a
  time, `fetch.(height)` being getblock at verbosity 2) and folds their
  transactions in, in height order. It stops at the first block it could not
  read, so the next tick starts there.
  """
  def advance(%{"height" => from} = state, final, fetch) do
    heights = Enum.to_list((from + 1)..min(final, from + @batch)//1)

    heights
    |> Task.async_stream(fetch, max_concurrency: 4, timeout: 30_000, on_timeout: :kill_task)
    # Lazy: Enum.zip would hold a whole batch of full blocks in memory.
    |> Stream.zip(heights)
    |> Enum.reduce_while(state, fn
      {{:ok, {:ok, %{"tx" => txs}}}, h}, acc ->
        {:cont,
         acc
         |> Map.merge(%{"height" => h, "coins" => fold(acc["coins"], txs)})
         |> Map.update("removals", removed(txs, h), &(&1 ++ removed(txs, h)))}

      {other, h}, acc ->
        Logger.warning("post-quantum count stopped at ##{h}: #{inspect(other)}")
        {:halt, acc}
    end)
    |> Map.put("final", final)
  end

  @doc """
  One block's transactions applied to `coins`: each spends first, then adds
  its outputs, so a coin created and spent in the same block comes and goes.
  A `pqvin` spends only a post-quantum coin, and every one of those was
  created since NU8, so each is in `coins`.
  """
  def fold(coins, txs) do
    Enum.reduce(txs, coins, fn tx, coins ->
      coins = Enum.reduce(tx["pqvin"] || [], coins, &Map.delete(&2, key(&1["txid"], &1["vout"])))

      Enum.reduce(
        tx["pqvout"] || [],
        coins,
        &Map.put(&2, key(tx["txid"], &1["n"]), &1["valueZat"])
      )
    end)
  end

  defp key(txid, n), do: "#{txid}:#{n}"

  @doc "A block's ZIP 233 removals, as `[txid, height, zat]`."
  def removed(txs, height),
    do: for(tx <- txs, zat <- List.wrap(Fee.removed(tx)), do: [tx["txid"], height, zat])

  @doc """
  The removals read: `%{zat, rows, height}`, rows newest first, once the
  count has caught up with the final blocks; nil before.
  """
  def removals(%{"height" => h, "final" => final, "removals" => rows})
      when h >= final and is_list(rows),
      do: %{zat: Enum.sum(for [_, _, zat] <- rows, do: zat), rows: Enum.reverse(rows), height: h}

  def removals(_state), do: nil

  @doc """
  What a page shows: `%{zat, coins, height}`, once the count has caught up
  with the final blocks; nil while it is still counting, or without one.
  """
  def figure(%{"height" => h, "final" => final, "coins" => coins}) when h >= final,
    do: %{zat: Enum.sum(Map.values(coins)), coins: map_size(coins), height: h}

  def figure(_state), do: nil
end
