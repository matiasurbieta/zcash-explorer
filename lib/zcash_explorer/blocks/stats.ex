defmodule ZcashExplorer.Blocks.Stats do
  @moduledoc """
  One small row per recent block, `{height, hash, time, size, kinds}`
  (`kinds` being the count of each `Transactions.Kind`), for what the pages
  say about the last 24 hours: #{3_456} blocks at NU7's 25 s.

  The rows sit in an ETS table that pages read directly, so a page asks the
  node nothing. They come from blocks the warmers have read anyway:
  RecentBlocks' window every tick and the final blocks PostQuantum reads.
  Only heights still missing under the tip are asked for, with
  getblock(h, 2), 4 at a time, once the warmers are warm. Rows below
  tip − 2 × 3,456 are dropped: a block a day old still has its 3,456 before it.

  Blocks near the tip can be replaced (zebra's reorg window is 99 blocks). A
  row is keyed by its height, so RecentBlocks' window overwrites the rows of
  the blocks a reorg took, and rows above a lower tip go. A reorg deeper than
  that window shows as a block whose parent is not the row under it: the
  rows under it that are not final are dropped and read again.

  With `DATA_DIR` set to a writable directory the rows are also kept in
  `block_stats.dets` there, so a restart reads only the blocks mined while it
  was down. Without one (or with a file that can't be opened: it is discarded)
  they live in memory and every start reads the day again. The file also keeps
  small values for other modules (`keep/2`, `kept/1`): PostQuantum's count.
  """
  use GenServer
  require Logger

  alias ZcashExplorer.{Cache, Home, Upgrades}
  alias ZcashExplorer.Blocks.PostQuantum
  alias ZcashExplorer.Transactions.Kind

  # Rows written by another layout are discarded with their file.
  @format 1
  # zebra can reorg the last 99 blocks: a block with 100 confirmations is final.
  @final 100

  @doc """
  `opts`: `:dir` (DATA_DIR), and for tests `:name` (also the table's), `:day`
  (the window, 3,456 blocks), `:fetch` (getblock at verbosity 2) and `:ready`
  (whether the backfill may start).
  """
  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: opts[:name] || __MODULE__)

  @doc "The blocks in 24 hours: 3,456 unless the configuration lowers it (a dev server)."
  def day_blocks, do: Application.get_env(:zcash_explorer, :stats_day, 3_456)

  @doc "RecentBlocks' window (slim blocks, newest first): its rows, and the tip they stand under."
  def feed(blocks, name \\ __MODULE__)

  def feed([%{"height" => tip} | _] = blocks, name),
    do: GenServer.cast(name, {:rows, Enum.map(blocks, &entry/1), tip})

  def feed(_none, _name), do: :ok

  @doc "A getblock(h, 2) answer some warmer read anyway, kept as its row when the store still holds that height at `tip`."
  def note(%{"height" => h} = block, tip, name \\ __MODULE__) do
    if h > tip - 2 * day_blocks(), do: GenServer.cast(name, {:rows, [entry(block)], nil})
  end

  @doc "Keeps `value` under `key` across restarts (when there is a file)."
  def keep(key, value, name \\ __MODULE__), do: GenServer.cast(name, {:keep, key, value})

  @doc "What `keep/2` kept under `key`, or nil."
  def kept(key, name \\ __MODULE__), do: lookup(name, {:kept, key})

  @doc """
  `summary/1` of the 3,456 blocks up to the tip, or nil until the store holds
  every one of them.
  """
  def day(name \\ __MODULE__), do: lookup(name, :day)

  @doc "`summary/1` of the 3,456 blocks before block `height`, or nil unless the store holds every one."
  def before(height, name \\ __MODULE__) do
    with n when is_integer(n) <- lookup(name, :window),
         rows when length(rows) == n <- rows(name, height - n, height - 1) do
      summary(rows)
    else
      _ -> nil
    end
  end

  @doc """
  What the pages read of `rows` (maps with "height", "time", "size" and
  "kinds", newest first, consecutive): `%{to, time, blocks, mix, interval,
  size}`, `mix` and `interval` being `Home.mix/1` and `Home.interval/1` over
  them and `size` the blocks' mean and largest size in bytes.
  """
  def summary([%{"height" => to, "time" => time} | _] = rows) do
    sizes = Enum.map(rows, & &1["size"])

    %{
      to: to,
      time: time,
      blocks: length(rows),
      mix: Home.mix(rows),
      interval: Home.interval(rows),
      size: %{mean: div(Enum.sum(sizes), length(rows)), max: Enum.max(sizes)}
    }
  end

  @doc """
  Whether every warmer has its first answer and PostQuantum has caught up
  (it reads getblock(h, 2) 4 at a time too): only then may the backfill ask
  the node for more. Never in tests, where the warmers are off.
  """
  def warm? do
    metrics = Cache.get("metrics")

    Application.get_env(:zcash_explorer, :warmers, true) and
      Enum.all?(~w(recent_blocks raw_mempool zcash_nodes info subsidy), &Cache.get/1) and
      match?(%{"upgrades" => %{}}, metrics) and
      (Upgrades.nu8(metrics) != :active or
         PostQuantum.figure(Cache.get("post_quantum")) != nil)
  end

  # The table is gone while the store restarts: the pages then say nothing.
  defp lookup(name, key) do
    case :ets.lookup(name, key) do
      [{_key, value}] -> value
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  # Rows `low..high` as `summary/1` takes them.
  defp rows(name, low, high) do
    spec = [
      {{:"$1", :_, :"$2", :"$3", :"$4"}, [{:>=, :"$1", low}, {:"=<", :"$1", high}],
       [{{:"$1", :"$2", :"$3", :"$4"}}]}
    ]

    for {h, time, size, kinds} <- Enum.reverse(:ets.select(name, spec)),
        do: %{"height" => h, "time" => time, "size" => size, "kinds" => kinds}
  rescue
    ArgumentError -> []
  end

  # {row, parent hash} of a slim block or of a getblock(h, 2) answer, whose
  # megabytes end here.
  defp entry(%{"tx" => txs} = block),
    do: entry(block |> Map.delete("tx") |> Map.put("kinds", Enum.frequencies_by(txs, &Kind.of/1)))

  defp entry(%{"height" => h, "hash" => hash, "kinds" => kinds} = block),
    do: {{h, hash, block["time"], block["size"], kinds}, block["previousblockhash"]}

  ## The process: the only writer

  @impl true
  def init(opts) do
    # So a stop closes the file.
    Process.flag(:trap_exit, true)
    name = opts[:name] || __MODULE__
    table = :ets.new(name, [:named_table, :ordered_set, :protected, read_concurrency: true])
    day = opts[:day] || day_blocks()
    dets = open(opts[:dir], name)
    if dets, do: ^table = :dets.to_ets(dets, table)
    :ets.insert(table, {:window, day})

    {:ok,
     %{
       table: table,
       dets: dets,
       day: day,
       fetch: opts[:fetch] || (&Zcashex.getblock(&1, 2)),
       ready: opts[:ready] || (&warm?/0),
       tip: nil,
       task: nil
     }}
  end

  defp open(nil, _name) do
    Logger.info("Block stats are kept in memory only: DATA_DIR is not set.")
    nil
  end

  defp open(dir, name) do
    file = Path.join(dir, "block_stats.dets")

    with {:error, reason} <- open_file(file, name),
         _ = File.rm(file),
         {:error, again} <- with({:ok, dets} <- open_file(file, name), do: {:ok, dets, reason}) do
      Logger.warning("Block stats are kept in memory only: #{file}: #{inspect(again)}")
      nil
    else
      {:ok, dets, reason} ->
        Logger.warning("Block stats file #{file} discarded: #{inspect(reason)}")
        dets

      {:ok, dets} ->
        dets
    end
  end

  # dets repairs a file that was not closed; one it can't read, or of another
  # format, is an error here.
  defp open_file(file, name) do
    if File.dir?(Path.dirname(file)) do
      with {:ok, dets} <- :dets.open_file(name, file: String.to_charlist(file)) do
        case {:dets.lookup(dets, :format), :dets.info(dets, :size)} do
          {[{:format, @format}], _size} ->
            {:ok, dets}

          {[], 0} ->
            with :ok <- :dets.insert(dets, {:format, @format}), do: {:ok, dets}

          {other, _size} ->
            :dets.close(dets)
            {:error, {:format, other}}
        end
      end
    else
      # No mkdir: a DATA_DIR that is not there is a volume that is not mounted.
      {:error, :enoent}
    end
  end

  @impl true
  def handle_cast({:rows, entries, tip}, s) do
    s = if tip, do: %{s | tip: tip}, else: s
    if tip, do: drop(s, &(&1 > tip or &1 < tip - 2 * s.day))
    # Oldest first, so each row is checked against the one under it.
    Enum.each(Enum.sort(entries), &insert(s, &1))

    if tip do
      summarize(s)
      {:noreply, backfill(s)}
    else
      {:noreply, s}
    end
  end

  def handle_cast({:keep, key, value}, s) do
    write(s, {{:kept, key}, value})
    {:noreply, s}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, %{task: {ref, asked, started}} = s) do
    summarize(s)
    seconds = System.monotonic_time(:second) - started

    Logger.info(
      "Block stats: asked the node for #{asked} blocks in #{seconds} s; " <>
        "the day is #{if lookup(s.table, :day), do: "whole", else: "not whole yet"}."
    )

    {:noreply, %{s | task: nil}}
  end

  def handle_info(_other, s), do: {:noreply, s}

  @impl true
  def terminate(_reason, %{dets: dets}), do: dets && :dets.close(dets)

  defp insert(%{table: table, tip: tip} = s, {{h, _hash, _time, _size, _kinds} = row, parent}) do
    cond do
      :ets.lookup(table, h) == [row] ->
        :ok

      is_integer(tip) and h < tip - 2 * s.day ->
        :ok

      true ->
        with true <- is_integer(tip),
             [{_h, below, _time, _size, _kinds}] when below != parent <- :ets.lookup(table, h - 1),
             do: drop(s, &(&1 < h and &1 > tip - @final))

        write(s, row)
    end
  end

  defp write(%{table: table, dets: dets}, object) do
    :ets.insert(table, object)
    if dets, do: :dets.insert(dets, object)
  end

  # Deletes the rows whose height `gone?` says so.
  defp drop(%{table: table, dets: dets}, gone?) do
    for h <- :ets.select(table, [{{:"$1", :_, :_, :_, :_}, [], [:"$1"]}]), gone?.(h) do
      :ets.delete(table, h)
      if dets, do: :dets.delete(dets, h)
    end
  end

  # The day's summary, only while every one of its rows is here.
  defp summarize(%{tip: nil}), do: :ok

  defp summarize(%{table: table, tip: tip, day: day}) do
    case rows(table, tip - day + 1, tip) do
      rows when length(rows) == day -> :ets.insert(table, {:day, summary(rows)})
      _incomplete -> :ets.delete(table, :day)
    end
  end

  # One backfill at a time, of the heights missing under the tip. A height
  # the node did not give is missing again at the next feed.
  defp backfill(%{task: nil, tip: tip, table: table, fetch: fetch} = s) do
    missing = for h <- max(tip - s.day + 1, 0)..tip, not :ets.member(table, h), do: h

    if missing != [] and s.ready.() do
      store = self()

      {_pid, ref} =
        spawn_monitor(fn ->
          missing
          |> Task.async_stream(
            fn h -> with {:ok, %{} = block} <- fetch.(h), do: entry(block) end,
            max_concurrency: 4,
            timeout: 30_000,
            on_timeout: :kill_task
          )
          # Sent from here, so they arrive before this process is seen down.
          |> Enum.each(fn
            {:ok, {{_h, _hash, _time, _size, _kinds}, _parent} = entry} ->
              GenServer.cast(store, {:rows, [entry], nil})

            _failed ->
              :ok
          end)
        end)

      %{s | task: {ref, length(missing), System.monotonic_time(:second)}}
    else
      s
    end
  end

  defp backfill(s), do: s
end
