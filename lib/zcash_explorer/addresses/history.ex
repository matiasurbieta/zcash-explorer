defmodule ZcashExplorer.Addresses.History do
  @moduledoc """
  One page of a transparent address's history, newest first, with the node
  work bounded per request.

  `getaddresstxids` is asked for windows walking back from `before`: 1,000
  blocks, then 2,000, 4,000 and so on, so the 13th call reaches genesis (12 covered 4,095,000 blocks; the tip passes that in 2027) and an
  address idle for months still finds its history (ten fixed 1,000-block
  windows covered only ~69 hours at 25 s blocks). The walk stops as soon as a
  page is full. Only the transactions shown are fetched, 8 at a time.

  A page always ends on a block boundary: the rest of the last block's
  transactions for this address are added, so `next_before` (that block's
  height) never splits a block across two pages.

  zebra returns txids in ascending chain order; a page is newest first.
  """

  alias ZcashExplorer.Transactions.{Fee, Prevouts}

  @first_window 1_000
  @max_calls 13
  @concurrency 8

  @doc """
  Rows below height `before` (exclusive), newest first, with `next_before` for
  the next page (nil when the history ends here).

  Each row is the transaction (inputs resolved by Prevouts) plus `delta_zat`
  (outputs to the address minus inputs from it; nil when an input could not be
  resolved) and `fee_zat` (`Fee.zat/1`).

  Tests replace the node with `txids: fn addr, start, stop`, `tx: fn txid` and
  `outputs: fn txid` in `opts`. `walk:` hands over a `walk/4` already made
  from the same `before`, so the address page counts and lists with one walk.
  """
  def page(addr, before, limit, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)

    with {:ok, ids, exhausted?} <- opts[:walk] || walk(addr, before, limit, opts),
         rows when rows != [] or ids == [] <- fetch(Enum.take(ids, limit), addr, opts) do
      if rows == [] or (exhausted? and length(ids) <= limit) do
        {:ok, rows, nil}
      else
        boundary = List.last(rows)["height"]

        with {:ok, block_ids} <- txids.(addr, boundary, boundary) do
          shown = MapSet.new(rows, & &1["txid"])
          rest = block_ids |> Enum.reverse() |> Enum.reject(&MapSet.member?(shown, &1))
          {:ok, rows ++ fetch(rest, addr, opts), boundary}
        end
      end
    else
      [] -> {:error, :unavailable}
      {:error, _} = error -> error
    end
  end

  @doc """
  The txids below `before`, newest first, without fetching any transaction:
  `{:ok, ids, whole?}`. The walk stops at the first window that brings it
  past `limit` ids; `whole?` says it reached genesis, so `ids` is the whole
  history below `before` and its length the address's transaction count.
  """
  def walk(addr, before, limit, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)
    collect(addr, before - 1, txids) |> take_until(limit)
  end

  @doc "The newest txids below `before`, up to `limit`, without fetching any transaction."
  def txids(addr, before, limit, opts \\ []) do
    with {:ok, ids, _whole?} <- walk(addr, before, limit, opts), do: {:ok, Enum.take(ids, limit)}
  end

  @doc """
  Where the page above the one that starts below `before` starts: its own
  `before`, or nil when that page is the first page (at most `limit`
  transactions from `before` up to `tip`, or the node did not answer). The
  windows double upwards as `page/4`'s do downwards; one transaction is
  fetched, for its height. Pages end on block boundaries, so the page found
  never leaves a gap above `before`; it may overlap it by one block.
  """
  def newer(addr, before, limit, tip, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)
    tx = Keyword.get(opts, :tx, &Zcashex.getrawtransaction(&1, 1))

    ids =
      {before, @first_window}
      |> Stream.unfold(fn
        {start, _size} when start > tip ->
          nil

        {start, size} ->
          {txids.(addr, start, min(start + size - 1, tip)), {start + size, size * 2}}
      end)
      |> Enum.reduce_while([], fn
        {:ok, ids}, acc when length(acc) + length(ids) > limit -> {:halt, acc ++ ids}
        {:ok, ids}, acc -> {:cont, acc ++ ids}
        _error, _acc -> {:halt, []}
      end)

    with true <- length(ids) > limit,
         {:ok, %{"height" => height}} <- tx.(Enum.at(ids, limit - 1)) do
      height + 1
    else
      _first_page -> nil
    end
  end

  # A lazy walk over the windows, newest first: each element is
  # {:ok, ids_newest_first, reached_genesis?} or an error.
  defp collect(addr, stop, txids) do
    Stream.unfold({stop, @first_window, @max_calls}, fn
      {stop, _size, calls} when stop < 1 or calls == 0 ->
        nil

      {stop, size, calls} ->
        start = max(stop - size + 1, 1)

        case txids.(addr, start, stop) do
          {:ok, ids} -> {{:ok, Enum.reverse(ids), start == 1}, {start - 1, size * 2, calls - 1}}
          error -> {error, {0, size, 0}}
        end
    end)
  end

  defp take_until(windows, limit) do
    Enum.reduce_while(windows, {:ok, [], true}, fn
      {:ok, ids, genesis?}, {:ok, acc, _} ->
        acc = acc ++ ids

        if length(acc) > limit,
          do: {:halt, {:ok, acc, genesis?}},
          else: {:cont, {:ok, acc, genesis?}}

      {:error, _} = error, _acc ->
        {:halt, error}
    end)
  end

  defp fetch(ids, addr, opts) do
    tx = Keyword.get(opts, :tx, &Zcashex.getrawtransaction(&1, 1))
    outputs = Keyword.get(opts, :outputs)

    ids
    |> Task.async_stream(tx,
      max_concurrency: @concurrency,
      timeout: 12_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, {:ok, %{} = raw}} ->
        raw = if outputs, do: Prevouts.enrich(raw, outputs), else: Prevouts.enrich(raw)
        [Map.merge(raw, %{"delta_zat" => delta(raw, addr), "fee_zat" => Fee.zat(raw)})]

      _ ->
        []
    end)
  end

  defp delta(tx, addr) do
    inputs = Enum.filter(tx["vin"] || [], &Map.has_key?(&1, "txid"))

    if Enum.all?(inputs, &is_integer(&1["valueSat"])) do
      received =
        (tx["vout"] || [])
        |> Enum.filter(&match?(%{"scriptPubKey" => %{"addresses" => [^addr]}}, &1))
        |> Enum.map(&(&1["valueZat"] || 0))
        |> Enum.sum()

      sent =
        inputs
        |> Enum.filter(&(&1["address"] == addr))
        |> Enum.map(& &1["valueSat"])
        |> Enum.sum()

      received - sent
    end
  end
end
