defmodule ZcashExplorer.Mempool.MempoolWarmer do
  @moduledoc """
  Keeps the node's mempool, `getrawmempool true` as a list of
  `%{"txid", "info"}`, and pushes it on the `mempool` topic every tick.

  Each transaction is read once, with getrawtransaction, the first tick it is
  seen: its `"kind"` (`Transactions.Kind`), its `"summary"`
  (`Summary.parts/3` without the kind, as RecentBlocks keeps it) and its
  `"expiry"` height join its entry and are carried from tick to tick while it
  waits, so the node is asked at most once per new transaction, and at most
  #{50} times a tick. An entry without `"kind"` has not been read yet; one
  whose read failed keeps a nil kind and is not asked for again.
  """
  use Cachex.Warmer
  require Logger

  alias ZcashExplorer.Cache
  alias ZcashExplorer.Transactions.{Kind, Summary}

  @per_tick 50
  @at_a_time 8
  @facts ~w(kind summary expiry)

  def interval, do: :timer.seconds(5)

  def execute(_state) do
    case Zcashex.getrawmempool(true) do
      {:ok, raw} when is_map(raw) ->
        txs = entries(raw, Cache.get("raw_mempool", []), &Zcashex.getrawtransaction(&1, 1))
        Phoenix.PubSub.broadcast(ZcashExplorer.PubSub, "mempool", {:raw_mempool, txs})
        {:ok, [{"raw_mempool", txs}]}

      other ->
        Logger.error("Error while warming the mempool cache: #{inspect(other)}")
        :ignore
    end
  end

  @doc """
  The entries for `raw` (getrawmempool true's map), given the last tick's
  entries `seen`: those already read keep their facts, up to #{@per_tick} of
  the others are read with `fetch.(txid)` (getrawtransaction, verbose),
  #{@at_a_time} at a time, and whatever left the mempool is dropped.
  """
  def entries(raw, seen, fetch) do
    read =
      for %{"txid" => id, "kind" => _} = tx <- seen, is_map_key(raw, id), into: %{} do
        {id, Map.take(tx, @facts)}
      end

    new = raw |> Map.keys() |> Enum.reject(&is_map_key(read, &1)) |> Enum.take(@per_tick)

    fresh =
      new
      |> Task.async_stream(fetch,
        max_concurrency: @at_a_time,
        timeout: 15_000,
        on_timeout: :kill_task
      )
      |> Enum.zip_with(new, fn answer, id -> {id, facts(answer)} end)
      |> Map.new()

    for {id, info} <- raw do
      Map.merge(%{"txid" => id, "info" => info}, read[id] || fresh[id] || %{})
    end
  end

  # Anyone can send the node a transaction, and a shape this code has not
  # met shows up here before it is in a block: it must not stop the warmer.
  defp facts({:ok, {:ok, %{} = tx}}) do
    %{
      "kind" => Kind.of(tx),
      "summary" => Summary.parts(tx, nil, kind: false, unit: unit()),
      "expiry" => tx["expiryheight"]
    }
  rescue
    error ->
      Logger.error("Mempool transaction not summarized: #{inspect(error)}")
      %{"kind" => nil}
  end

  # Gone between the two calls (mined or expired), or the node did not
  # answer: the row shows what getrawmempool gave.
  defp facts(_failed), do: %{"kind" => nil}

  defp unit,
    do:
      if(Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet",
        do: "ZEC",
        else: "TAZ"
      )
end
