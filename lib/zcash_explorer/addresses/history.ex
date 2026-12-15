defmodule ZcashExplorer.Addresses.History do
  @moduledoc """
  One page of a transparent address's history, newest first, with the node
  work bounded per request.

  `getaddresstxids` is asked for windows walking back from `before`: 1,000
  blocks, then 2,000, 4,000 and so on, so the 12th call reaches genesis and an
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
  @max_calls 12
  @concurrency 8

  @doc """
  Rows below height `before` (exclusive), newest first, with `next_before` for
  the next page (nil when the history ends here).

  Each row is the transaction (inputs resolved by Prevouts) plus `delta_zat`
  (outputs to the address minus inputs from it; nil when an input could not be
  resolved) and `fee_zat` (`Fee.zat/1`).

  Tests replace the node with `txids: fn addr, start, stop`, `tx: fn txid` and
  `outputs: fn txid` in `opts`.
  """
  def page(addr, before, limit, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)

    with {:ok, ids, exhausted?} <- collect(addr, before - 1, txids) |> take_until(limit),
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

  @doc "The newest txids below `before`, up to `limit`, without fetching any transaction."
  def txids(addr, before, limit, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)

    with {:ok, ids, _exhausted?} <- collect(addr, before - 1, txids) |> take_until(limit) do
      {:ok, Enum.take(ids, limit)}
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
