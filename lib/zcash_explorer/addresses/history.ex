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

  alias ZcashExplorer.Transactions.{Fee, Kind, Prevouts}

  @first_window 1_000
  @max_calls 13
  @concurrency 8
  # Input lookups stop starting this long after they start (the rows
  # themselves are fetched first, uncached): a page of sweeps made
  # 1,119 node calls and passed nginx's 36 s. Rows not reached read "Not
  # available"; the funding outputs already resolved stay cached for a reload.
  @budget 15_000
  # And no later than this after the page starts: fetching 50 sweeps can take
  # 20 s on a busy node, and with the lookups a page passed nginx's 36 s.
  @page_budget 20_000

  @doc """
  Rows below height `before` (exclusive), newest first, with `next_before` for
  the next page (nil when the history ends here).

  Each row is the transaction (inputs resolved by Prevouts) plus `delta_zat`
  (outputs to the address minus inputs from it; nil when an input could not be
  resolved) and `fee_zat` (`Fee.zat/1`).

  `own_inputs: true` (the address page and its CSV, which show no fee)
  resolves only the inputs funded by the address's own transactions, as wide
  rows always do, and keeps only those inputs and the outputs that pay it: the net stays exact
  and rows carry no `fee_zat`. Without it
  (the API, which returns fees) every input of a row is resolved.

  Tests replace the node with `txids: fn addr, start, stop`, `tx: fn txid` and
  `outputs: fn txid` in `opts`. `walk:` hands over a `walk/4` already made
  from the same `before`, so the address page counts and lists with one walk.
  """
  def page(addr, before, limit, opts \\ []) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)

    opts =
      opts
      |> Keyword.put_new(:page_end, System.monotonic_time(:millisecond) + @page_budget)
      |> Keyword.put(:below, before)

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
          {:ok, ids} ->
            {{:ok, Enum.reverse(ids), start == 1}, {start - 1, size * 2, calls - 1}}

          # zebra refuses a window with more than 100,000 matches: halve it and ask again.
          {:error, "more than " <> _} when size > 1 ->
            {{:ok, [], false}, {stop, div(size, 2), calls}}

          error ->
            {error, {0, size, 0}}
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

  # A sweep can spend hundreds of outputs (a mining pool's address had rows of
  # 600 to 1,600 inputs: one page asked the node for tens of thousands of
  # funding transactions and timed out on both hosts). Up to @max_funding
  # funding transactions, every input is resolved, as the fee needs. Past
  # that, only the inputs this address could have owned are: those whose
  # funding transaction is in the address's own history, read with one
  # getaddresstxids call for the page. The net stays exact and the fee reads
  # as unknown.
  @max_funding 25

  # A CSV asks for 1,000 rows. Fetched at once, a wide address's transactions
  # passed the request's memory cap and the CSV answered 503 (testnet: 900 of
  # 901 in two days to Dec 24; mainnet: 1 in 4). In batches only one batch's
  # transactions are held; the rows the page and its CSV keep are small.
  @batch 100

  defp fetch(ids, addr, opts) do
    lookups_end = System.monotonic_time(:millisecond) + @budget
    deadline = Keyword.get(opts, :deadline, min(lookups_end, opts[:page_end] || lookups_end))

    # Batches come newest first: the first that needs the address's history
    # reads it up to a height that covers the older ones, once for the page.
    {rows, _mine} =
      ids
      |> Enum.chunk_every(@batch)
      |> Enum.flat_map_reduce(:unread, &fetch_batch(&1, addr, &2, deadline, opts))

    rows
  end

  defp fetch_batch(ids, addr, mine, deadline, opts) do
    tx = Keyword.get(opts, :tx, &Zcashex.getrawtransaction(&1, 1))
    outputs = Keyword.get(opts, :outputs, &Prevouts.outputs/1)
    own? = Keyword.get(opts, :own_inputs, false)

    # The page and its CSV read the address's history at the first spend that
    # arrives, every row being below `before`, so each spend drops strangers'
    # inputs as it comes (own_only/2). The API reads it once a batch has a wide row.
    {raws, mine} =
      ids
      |> Task.async_stream(fn id -> lean(tx.(id), own? && addr) end,
        max_concurrency: @concurrency,
        timeout: 12_000,
        on_timeout: :kill_task
      )
      |> Enum.flat_map_reduce(mine, fn
        {:ok, {:ok, %{} = raw}}, mine ->
          mine =
            if own? and mine == :unread and spends?(raw),
              do: own_txids(addr, opts[:below] - 1, opts),
              else: mine

          {[own_only(raw, own? && mine)], mine}

        _failed, mine ->
          {[], mine}
      end)

    mine =
      if mine == :unread and Enum.any?(raws, &spends?/1) and Enum.any?(raws, &wide?/1),
        do:
          own_txids(addr, raws |> Enum.map(&(&1["height"] || 0)) |> Enum.max(fn -> 0 end), opts),
        else: mine

    # Each row gets the few of its own funding txids, not `mine`: a closure or
    # message carrying the address's whole history (up to 100,000 txids) was
    # copied into every row and input Task.
    rows =
      raws
      |> Enum.map(fn raw -> {raw, if(is_struct(mine, MapSet), do: own_inputs(raw, mine))} end)
      |> Task.async_stream(
        fn {raw, wanted} -> raw |> row(addr, outputs, wanted, own?, deadline) |> shown(own?) end,
        max_concurrency: @concurrency,
        timeout: 30_000,
        on_timeout: :kill_task
      )
      |> Enum.flat_map(fn
        {:ok, row} -> [row]
        _ -> []
      end)

    {rows, mine}
  end

  # The page and its CSV (own_inputs) read only the fields `shown/2` keeps.
  # The whole transactions, and every task's copy of them, held 150 to 376 MB
  # per page on testnet's wide transactions, and the explorer was killed at
  # its 2 GB limit (Dec 21). Both are cut in the task, before the copy.
  # Of the outputs only those paying the address stay, its kind read from them
  # all first: a payout address's 1,000 rows had 2,000 outputs each (200 to
  # 480 MB) and a testnet one's 6,000 (2.4 GB), so its CSV was refused (Dec 24).
  # Without the others the fee can't be counted: the page shows none.
  defp lean({:ok, %{} = raw}, addr) when is_binary(addr) do
    paying =
      raw
      |> Kind.outputs()
      |> Enum.filter(&match?(%{"scriptPubKey" => %{"addresses" => [^addr]}}, &1))
      |> Enum.map(&lean_output/1)

    {:ok,
     raw
     |> Map.delete("hex")
     |> Map.replace_lazy("vin", &Enum.map(&1, fn input -> Map.delete(input, "scriptSig") end))
     |> Map.merge(%{"kind" => Kind.of(raw), "vout" => paying, "pqvout" => []})}
  end

  defp lean(result, _addr), do: result

  # Strangers' inputs don't count toward the net, so they go as each
  # transaction arrives, before a batch's are held together: sweeps of
  # ~10,000 inputs, 1 in 100 the address's own, held 2.3 MB each, and 13 CSVs
  # still passed the cap (Dec 25). Not in the task: `mine` would be copied
  # into each one. Without the address's history every input stays, to be resolved.
  defp own_only(raw, %MapSet{} = mine),
    do:
      Map.replace_lazy(
        raw,
        "vin",
        &Enum.filter(&1, fn input -> MapSet.member?(mine, input["txid"]) end)
      )

  defp own_only(raw, _no_history), do: raw

  defp lean_output(%{"scriptPubKey" => %{} = script} = output),
    do: %{output | "scriptPubKey" => Map.take(script, ["addresses"])}

  defp lean_output(output), do: output

  defp shown(row, true),
    do: Map.take(row, ~w(txid height confirmations blocktime time delta_zat kind))

  defp shown(row, false), do: row

  # A page that wants only the net, with the address's history at hand,
  # skips the funding transactions of strangers' inputs. Without that history
  # (more than zebra's 100,000-match cap) it resolves them as the API does.
  # `wanted`: the row's funding txids that are the address's own, or nil
  # without the address's history.
  defp row(raw, addr, outputs, wanted, own?, deadline) do
    budget = max(deadline - System.monotonic_time(:millisecond), 0)

    if wide?(raw) or (own? and wanted != nil) do
      # Without the address's history (the node did not answer), nothing is resolved and the net is unknown.
      own = fn txid -> if wanted && MapSet.member?(wanted, txid), do: outputs.(txid), else: [] end
      raw = Prevouts.enrich(raw, own, budget)

      Map.merge(raw, %{
        "delta_zat" => wanted && delta(raw, addr, wanted),
        "fee_zat" => Fee.zat(raw)
      })
    else
      raw = Prevouts.enrich(raw, outputs, budget)
      Map.merge(raw, %{"delta_zat" => delta(raw, addr, nil), "fee_zat" => Fee.zat(raw)})
    end
  end

  defp spends?(raw), do: Enum.any?(Kind.inputs(raw), &is_binary(&1["txid"]))

  defp wide?(raw) do
    raw
    |> Kind.inputs()
    |> Enum.map(& &1["txid"])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> length() >
      @max_funding
  end

  defp own_inputs(raw, mine) do
    for %{"txid" => txid} <- Kind.inputs(raw),
        MapSet.member?(mine, txid),
        into: MapSet.new(),
        do: txid
  end

  # Every txid of the address up to `top`, at or above the newest row: a funding transaction is never newer than its spend.
  defp own_txids(addr, top, opts) do
    txids = Keyword.get(opts, :txids, &Zcashex.getaddresstxids/3)

    case top > 0 && txids.(addr, 1, top) do
      {:ok, ids} -> MapSet.new(ids)
      _ -> nil
    end
  end

  # `mine` nil: every input must be resolved. Otherwise only those funded by
  # the address's own transactions. Post-quantum inputs and outputs count for
  # the receiver's lookup string, which Kind gives them as their address.
  defp delta(tx, addr, mine) do
    inputs =
      Enum.filter(Kind.inputs(tx), fn input ->
        Map.has_key?(input, "txid") and (mine == nil or MapSet.member?(mine, input["txid"]))
      end)

    if Enum.all?(inputs, &is_integer(&1["valueSat"])) do
      received =
        tx
        |> Kind.outputs()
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
