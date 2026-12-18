defmodule ZcashExplorer.Home do
  @moduledoc """
  Home's figures, all read from the cache, so a reload makes no node call:
  the blocks from RecentBlocks, the chain from MetricsWarmer, and the rest
  from this warmer, once a minute: the hashrate, the block subsidy at the tip,
  the next halving, the pools at NU6.3's activation block and the pools at
  the last 31 day marks (`pool_history/3`).

  Each figure is a pure function of cached values. A figure over the recent
  blocks covers only the blocks RecentBlocks holds (21 when warm), so the page
  names it by that window ("Last 21 blocks"). nil means "Not available".
  """
  use Cachex.Warmer

  alias ZcashExplorer.{Cache, Format, Upgrades}
  alias ZcashExplorer.Blocks.{PostQuantum, Reward, Stats}
  alias ZcashExplorer.Transactions.Kind

  @shielded ~w(sprout sapling orchard ironwood)
  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT): a block with
  # 100 confirmations is final.
  @final 100
  # /pools' history: a sample every 3,456 blocks (a day at 25 s), 31 of them.
  @day 3_456
  @samples 31

  # A minute once warm. Cachex runs a warmer's first execute before the cache
  # can be read by name, so at boot the metrics read as missing: until the
  # subsidy is in, the next run comes after 5 s, not a minute.
  def interval, do: if(Cache.get("subsidy"), do: :timer.seconds(60), else: :timer.seconds(5))

  def execute(_state) do
    case Cache.get("metrics") do
      %{"blocks" => tip} = metrics when is_integer(tip) ->
        # It keeps its answer a day ("next_halving"); this keeps it warm.
        _ = Upgrades.next_halving(tip)

        pairs = [
          {"networksolps", solps(Zcashex.getnetworksolps())},
          {"subsidy", subsidy(tip, Zcashex.getblocksubsidy(tip))},
          # Fetched once, then rewritten every run so the cache's one-hour
          # expiry never drops it.
          {"nu63_pools", Cache.get("nu63_pools") || nu63_pools(metrics)},
          # Each sample is fetched once; rewritten for the same reason.
          {"pool_history",
           pool_history(Cache.get("pool_history") || %{}, tip, &Zcashex.getblock(&1, 1))}
        ]

        {:ok, for({key, value} <- pairs, value != nil, do: {key, value})}

      _cold ->
        :ignore
    end
  end

  defp solps({:ok, solps}) when is_integer(solps), do: solps
  defp solps(_error), do: nil

  defp subsidy(tip, {:ok, %{} = subsidy}), do: {tip, subsidy}
  defp subsidy(_tip, _error), do: nil

  # The pools at NU6.3's activation block (from the upgrades list): kept once
  # the block is final; until then asked again.
  defp nu63_pools(%{"upgrades" => %{}} = metrics) do
    with %{height: h, status: :active} <-
           Enum.find(Upgrades.list(metrics), &(&1.name == "NU6.3")),
         {:ok, %{"valuePools" => [_ | _], "confirmations" => c} = block} when c >= @final <-
           Zcashex.getblock(h, 1) do
      Map.take(block, ~w(height time valuePools))
    else
      _ -> nil
    end
  end

  defp nu63_pools(_metrics), do: nil

  @doc """
  The pools at the last #{@samples} day marks (heights that are multiples of
  3,456) that are final at `tip`, as `%{height => %{time, supply, pools,
  shielded, share}}` (`privacy/1` of the block: getblock(h, 1) carries the
  chain's valuePools and chainSupply at that block). `known` is the map so
  far: a final block does not change, so only the marks it lacks are asked
  for with `fetch.(height)`, 4 at a time. That is 31 calls on a cold cache
  and one a day after. A mark the node did not give is asked again next run.
  """
  def pool_history(known, tip, fetch) do
    last = div(tip - @final + 1, @day) * @day
    heights = for i <- (@samples - 1)..0//-1, last - i * @day > 0, do: last - i * @day
    missing = heights -- Map.keys(known)

    fetched =
      missing
      |> Task.async_stream(fetch, max_concurrency: 4, timeout: 30_000, on_timeout: :kill_task)
      |> Enum.zip(missing)
      |> Enum.flat_map(fn
        {{:ok, {:ok, %{"time" => time} = block}}, h} ->
          with %{} = p <- privacy(block),
               do: [{h, p |> Map.delete(:removed) |> Map.put(:time, time)}]

        _failed ->
          []
      end)

    known |> Map.take(heights) |> Map.merge(Map.new(fetched))
  end

  @doc """
  `pool_history/3`'s samples oldest first as `[{height, sample}]`, once all
  #{@samples} are in; nil until then, so a chart never has a hole.
  """
  def history(samples \\ Cache.get("pool_history"))

  def history(%{} = samples) when map_size(samples) == @samples, do: Enum.sort(samples)
  def history(_incomplete), do: nil

  @doc """
  Everything Home draws, from the cache only. `blocks` is the window, a pushed
  one when given (RecentBlocks pushes it before the cache has it).
  """
  def figures(blocks \\ Cache.get("recent_blocks", [])) do
    metrics = Cache.get("metrics") || %{}

    %{
      blocks: blocks,
      # getblockchaininfo's height: the pools, difficulty and size are at it
      tip: metrics["blocks"],
      latest: latest_by_kind(blocks),
      mix: mix(blocks),
      interval: interval(blocks),
      # the last 3,456 blocks, once the store holds them all
      day: Stats.day(),
      privacy: privacy(metrics),
      post_quantum: PostQuantum.figure(Cache.get("post_quantum")),
      since_nu63: since_nu63(Cache.get("nu63_pools"), metrics),
      new_coins: new_coins(Cache.get("subsidy")),
      next_halving: next_halving(Cache.get("next_halving"), metrics["blocks"]),
      next_upgrade: next_upgrade(metrics),
      nu8: Upgrades.nu8(metrics),
      hashrate: Cache.get("networksolps"),
      difficulty: metrics["difficulty"],
      size_on_disk: metrics["size_on_disk"]
    }
  end

  @doc """
  The newest transaction of each kind in `blocks` (newest first), for
  "Recent transactions": each block's example (`RecentBlocks.slim/1`) with
  its "height". No coinbase: every block has one, and the board lists none.
  """
  def latest_by_kind(blocks) do
    for(
      %{"height" => h, "txs" => txs} <- blocks,
      %{"kind" => kind} = tx <- txs,
      kind != :coinbase,
      do: Map.put(tx, "height", h)
    )
    |> Enum.uniq_by(& &1["kind"])
  end

  @doc """
  The window's transactions by kind, coinbase aside, and how many touched a
  shielded pool (every kind but transparent): the board's "49.2% of
  transactions touched a shielded pool", over `blocks` blocks.
  """
  def mix(blocks) do
    counts =
      Enum.reduce(blocks, %{}, fn block, sum ->
        Map.merge(sum, block["kinds"] || %{}, fn _kind, a, b -> a + b end)
      end)

    total = Enum.sum(for {kind, n} <- counts, kind != :coinbase, do: n)
    shielded = total - Map.get(counts, :transparent, 0)

    %{
      blocks: length(blocks),
      total: total,
      kinds: for(kind <- Kind.all(), kind != :coinbase, do: {kind, Map.get(counts, kind, 0)}),
      shielded: shielded,
      share: if(total > 0, do: Format.percent(shielded, total, 1))
    }
  end

  @doc """
  Seconds between consecutive blocks of the window (20 intervals for 21
  blocks), as `%{count, mean, median, p90, max}`: the mean and median rounded
  to tenths, `p90` the interval 9 in 10 stay within, `max` the longest. nil
  without two consecutive blocks. Block times are the miners' clocks, so one
  interval can be negative.
  """
  def interval(blocks) do
    gaps =
      for [%{"height" => h, "time" => t}, %{"height" => below, "time" => s}] <-
            Enum.chunk_every(blocks, 2, 1, :discard),
          below == h - 1,
          do: t - s

    case Enum.sort(gaps) do
      [] ->
        nil

      sorted ->
        n = length(sorted)
        middle = Enum.slice(sorted, div(n - 1, 2), 2 - rem(n, 2))

        %{
          count: n,
          mean: tenths(Enum.sum(sorted), n),
          median: tenths(Enum.sum(middle), length(middle)),
          p90: Enum.at(sorted, div(n * 9 + 9, 10) - 1),
          max: List.last(sorted)
        }
    end
  end

  # sum / n rounded half up to tenths, in integers.
  defp tenths(sum, n), do: Integer.floor_div(sum * 20 + n, 2 * n) / 10

  @doc """
  The supply by pool from getblockchaininfo, in zats: `%{supply, pools,
  shielded, share, removed}`. `pools` are `{id, zat}` in valuePools' order;
  shielded is Sprout, Sapling, Orchard and Ironwood, and `share` its part of
  chainSupply (28.85% on Dec 14). `removed` is what the protocol holds outside
  the supply (`nsmValueBalance`, ZIP 234), nil when zebra doesn't report it.
  nil without the pools.
  """
  def privacy(%{"valuePools" => [_ | _] = pools, "chainSupply" => supply} = metrics) do
    pools = for %{"id" => id} = pool <- pools, listed?(pool), do: {id, zat(pool)}
    shielded = Enum.sum(for {id, z} <- pools, id in @shielded, do: z)

    if zat(supply) > 0 do
      %{
        supply: zat(supply),
        pools: pools,
        shielded: shielded,
        share: Format.percent(shielded, zat(supply)),
        removed: if(nsm = metrics["nsmValueBalance"], do: zat(nsm))
      }
    end
  end

  def privacy(_metrics), do: nil

  # zebra 8.0 lists a pool it does not track yet ("fdldf": 0 ZEC, not
  # monitored); a pool that holds nothing and is not monitored is left out.
  defp listed?(%{"monitored" => false} = pool), do: zat(pool) != 0
  defp listed?(_pool), do: true

  @doc """
  Orchard since NU6.3: its value at the activation block (`nu63_pools`, the
  cached getblock valuePools) against the tip's, as `%{height, time, then,
  now, change}`; `change` reads "−93.5%". nil when either is missing.
  """
  def since_nu63(%{"valuePools" => at_nu63} = block, %{"valuePools" => [_ | _] = at_tip}) do
    with then when is_integer(then) and then > 0 <- orchard(at_nu63),
         now when is_integer(now) <- orchard(at_tip) do
      sign = if now < then, do: "−", else: "+"

      %{
        height: block["height"],
        time: block["time"],
        then: then,
        now: now,
        change: sign <> Format.percent(abs(now - then), then, 1)
      }
    end
  end

  def since_nu63(_block, _metrics), do: nil

  @doc """
  Each of `privacy/1`'s pools against the block `nu63_pools` holds, in zats:
  `[{id, then, change}]`, a pool zebra did not list then counting from 0.
  """
  def changes(%{"valuePools" => then}, %{pools: pools}) do
    for {id, now} <- pools do
      was = Enum.find_value(then, 0, &(&1["id"] == id && zat(&1)))
      {id, was, now - was}
    end
  end

  defp orchard(pools), do: Enum.find_value(pools, &(&1["id"] == "orchard" && zat(&1)))

  @doc """
  New coins per block at the tip, from the cached `{height,
  getblocksubsidy}`: `%{height, total, rows}` with `Reward.split/1`'s rows
  (the miner, then the streams and lockboxes zebra lists). nil when not cached.
  """
  def new_coins({height, %{} = subsidy}) do
    {total, rows} = Reward.split(subsidy)
    %{height: height, total: total, rows: rows}
  end

  def new_coins(_missing), do: nil

  @doc "The cached next halving `{height, subsidy after, subsidy now}`, unless the tip reached it."
  def next_halving({height, _after, _now} = halving, tip) when is_integer(tip) and height > tip,
    do: halving

  def next_halving(_halving, _tip), do: nil

  @doc "The first upgrade not active yet, `:none` when zebra lists none, or nil without the upgrades."
  def next_upgrade(%{"upgrades" => %{}} = metrics),
    do: Enum.find(Upgrades.list(metrics), :none, &(&1.status != :active))

  def next_upgrade(_metrics), do: nil

  # zebra's integer field, else the float one (as /api/v1/supply reads them).
  defp zat(%{"chainValueZat" => zat}) when is_integer(zat), do: zat
  defp zat(%{"chainValue" => zec}) when is_number(zec), do: round(zec * 100_000_000)
  defp zat(_), do: 0
end
