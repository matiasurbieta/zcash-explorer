defmodule ZcashExplorer.Upgrades do
  @moduledoc """
  The network upgrades /upgrades lists: zebra's list from getblockchaininfo,
  each activation block's time and the next halving. The RPC functions are
  arguments, so tests pass fakes.
  """

  # NU7's target spacing; every estimate here assumes it.
  @spacing 25
  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT): a block with
  # 100 confirmations is final.
  @final 100
  # 2^23 blocks, about 6.6 years at 25 s: longer than a halving interval
  # (5,040,000 blocks since NU7), so the next halving is always inside.
  @span 8_388_608
  @nu8 %{name: "NU8", height: nil, status: :not_scheduled}

  @doc """
  zebra's upgrades in height order, each `%{name, height, status}` with status
  `:active` or `:scheduled`. zebra keys them by consensus branch id and lists
  only upgrades that have a height, so the order comes from the heights, and
  NU8 has a row of its own (`:not_scheduled`) until zebra lists it.
  """
  def list(%{"upgrades" => upgrades}) do
    rows =
      for {_branch_id, %{"name" => name, "activationheight" => height} = upgrade} <- upgrades,
          is_integer(height) do
        status = if upgrade["status"] == "active", do: :active, else: :scheduled
        %{name: name, height: height, status: status}
      end

    rows = Enum.sort_by(rows, & &1.height)
    if Enum.any?(rows, &(&1.name == "NU8")), do: rows, else: rows ++ [@nu8]
  end

  @doc "NU8's status as `list/1` gives it, or nil without zebra's upgrades."
  def nu8(%{"upgrades" => %{}} = metrics),
    do: Enum.find(list(metrics), &(&1.name == "NU8")).status

  def nu8(_metrics), do: nil

  @doc """
  The time (unix seconds) of block `height`, or nil when the node can't answer
  or the block is above `tip`. zebra takes the height as a string. Kept with
  no expiry once the block is final; inside the reorg window it is asked again.
  """
  def activation_time(height, tip, header_fun \\ &Zcashex.getblockheader/1)
  def activation_time(height, tip, _header_fun) when height > tip, do: nil

  def activation_time(height, tip, header_fun) do
    key = "upgrade_time:#{height}"

    fallback = fn ->
      case header_fun.(Integer.to_string(height)) do
        {:ok, %{"time" => time}} when is_integer(time) ->
          {if(tip - height + 1 >= @final, do: :commit, else: :ignore), time}

        _error ->
          {:ignore, nil}
      end
    end

    case Cachex.fetch(:app_cache, key, ZcashExplorer.SlowLog.carry(fallback)) do
      # Without this the entry would take the cache-wide one-hour expiry.
      {:commit, time} ->
        Cachex.persist(:app_cache, key)
        time

      {_ok_or_ignore, time} when is_integer(time) ->
        time

      _ ->
        nil
    end
  end

  @doc """
  The next halving after `tip`, as `{height, total block subsidy after it,
  total block subsidy at the tip}` (zats), or nil when the node can't answer.
  A binary search over getblocksubsidy, whose total never rises with height,
  up to the highest height the node answers for: about 25 calls, kept for a
  day, and searched again once the tip reaches the cached height.

  zebra's getblocksubsidy errors below the first halving (Canopy, #1,046,400),
  where the founders' reward applied. This search asks only for the tip and
  heights above it, never below it; Phase 8 must handle that error for old
  blocks.
  """
  def next_halving(tip, subsidy_fun \\ &Zcashex.getblocksubsidy/1) do
    with {:ok, {height, _, _}} when height <= tip <- Cachex.get(:app_cache, "next_halving"),
         do: Cachex.del(:app_cache, "next_halving")

    case Cachex.fetch(
           :app_cache,
           "next_halving",
           ZcashExplorer.SlowLog.carry(fn -> search(tip, subsidy_fun) end)
         ) do
      {:commit, found} ->
        Cachex.expire(:app_cache, "next_halving", :timer.hours(24))
        found

      {:ok, found} ->
        found

      _ignored ->
        nil
    end
  end

  defp search(tip, subsidy_fun) do
    total = fn height ->
      case subsidy_fun.(height) do
        {:ok, %{"totalblocksubsidy" => zec}} when is_number(zec) -> round(zec * 100_000_000)
        _error -> nil
      end
    end

    with now when is_integer(now) <- total.(tip),
         {hi, last} when last < now <- known(total, tip, @span),
         {height, after_it} <- bisect(total, now, tip, {hi, last}) do
      {:commit, {height, after_it, now}}
    else
      _ -> {:ignore, nil}
    end
  end

  # The highest of tip + span, + span/2, … the node answers for, with its
  # total. zebra 8.0 answers only up to its NSM reissuance height (#8,939,663
  # on mainnet in Dec 2026) beyond the block after the tip: "the block
  # subsidy is only known up to the block after the best chain tip from the
  # NSM reissuance height".
  defp known(_total, _tip, 0), do: nil

  defp known(total, tip, span) do
    case total.(tip + span) do
      nil -> known(total, tip, div(span, 2))
      last -> {tip + span, last}
    end
  end

  # `lo`'s total is not below `now`; `found` is the lowest height seen whose
  # total is. Halve the gap until they touch.
  defp bisect(_total, _now, lo, {hi, _} = found) when hi - lo == 1, do: found

  defp bisect(total, now, lo, {hi, _} = found) do
    mid = div(lo + hi, 2)

    case total.(mid) do
      nil -> nil
      below when below < now -> bisect(total, now, lo, {mid, below})
      _ -> bisect(total, now, mid, found)
    end
  end

  @doc "When block `target` is due (unix seconds), from the tip's time at 25 s per block."
  def estimate(target, tip, tip_time), do: tip_time + (target - tip) * @spacing

  @doc ~S|A month in thirds, for far estimates: "early Nov 2028" (days 1-10), "mid", "late" (21 on).|
  def month_phrase(unix) do
    date = unix |> DateTime.from_unix!() |> DateTime.to_date()

    third =
      cond do
        date.day <= 10 -> "early"
        date.day <= 20 -> "mid"
        true -> "late"
      end

    third <> " " <> Calendar.strftime(date, "%b %Y")
  end
end
