defmodule ZcashExplorerWeb.PoolChart do
  @moduledoc """
  The geometry of /pools' history charts: the shielded pools stacked, and
  their share of the supply, at `Home.history/1`'s 31 final samples and now.

  Every position is a percentage of the plot: x by block height from the
  first sample to the tip, y down from the axis' top. So the drawing
  stretches to any width while its labels stay HTML text, readable on a
  phone. Positions are floats; every amount printed is the node's integer.
  """
  alias ZcashExplorer.Format

  # Stacked from the bottom in the board's order when equal; otherwise the
  # largest pool now sits at the bottom.
  @shielded ~w(ironwood sapling orchard sprout)

  @doc """
  `history` is `[{height, sample}]` oldest first and `now` the tip's
  `Home.privacy/1`, at height `tip` and time `as_of`. `upgrades` are
  `Upgrades.list/1`'s rows: those activated inside the chart are marked.

  Returns `%{points, from, stack, share, marks, dates}` (`from` is the first
  sample's time):
    * `points`: `[{height, sample}]` oldest first, the last one now;
    * `stack`: `%{ticks: [{label, y}], bands: [%{id, clip, zat, mid, tall}]}`,
      a band's `clip` being its outline as a CSS polygon, `zat` its value
      now, `mid` its middle at the right edge and `tall` its height there;
    * `share`: `%{ticks: [{label, y}], d, first: {label, y}, now: {label, y}}`,
      `d` being the line as an SVG path in a 100 × 100 box;
    * `marks`: `[%{name, height, x}]`; `dates`: `[{time, x}]` for the x axis.
  """
  def build(history, tip, now, as_of, upgrades) do
    points = history ++ [{tip, Map.put(now, :time, as_of)}]
    {first, %{time: from}} = hd(points)
    x = fn h -> (h - first) * 100 / (tip - first) end
    xs = for {h, _} <- points, do: x.(h)

    %{
      points: points,
      from: from,
      stack: stack(points, xs),
      share: share(points, xs),
      marks:
        for(
          %{status: :active, height: h, name: name} <- upgrades,
          h > first and h <= tip,
          do: %{name: name, height: h, x: x.(h)}
        ),
      # every tenth sample, 3 or 4 dates that fit a phone; none where "now" goes
      dates:
        for(
          {{_h, %{time: time}}, x} <- Enum.zip(points, xs) |> Enum.take_every(10),
          x < 90,
          do: {time, x}
        )
    }
  end

  defp stack(points, xs) do
    {_tip, newest} = List.last(points)

    ids =
      for {id, _zat} <- Enum.sort_by(newest.pools, fn {_id, zat} -> -zat end),
          id in @shielded,
          do: id

    top = points |> Enum.map(fn {_h, s} -> s.shielded end) |> Enum.max()
    step = step(top)
    lines = max(div(top + step - 1, step), 1)
    max = step * lines
    y = fn zat -> 100 - zat * 100 / max end

    {bands, _top} =
      Enum.map_reduce(ids, List.duplicate(0, length(points)), fn id, base ->
        upper = for {{_h, s}, b} <- Enum.zip(points, base), do: b + zat(s, id)
        {low, high} = {List.last(base), List.last(upper)}

        outline =
          Enum.zip(xs, upper) ++ Enum.reverse(Enum.zip(xs, base))

        {%{
           id: id,
           clip:
             "polygon(" <>
               Enum.map_join(outline, ",", fn {x, v} -> "#{n(x)}% #{n(y.(v))}%" end) <> ")",
           zat: high - low,
           mid: y.((low + high) / 2),
           tall: (high - low) * 100 / max
         }, upper}
      end)

    %{ticks: for(i <- 0..lines, do: {axis(i * step), y.(i * step)}), bands: bands}
  end

  defp zat(%{pools: pools}, id), do: Enum.find_value(pools, 0, fn {i, z} -> i == id && z end)

  # Between axis lines: the first of 1, 2, 5 × 10^k zats that needs at most 6 to reach `top`.
  defp step(top) do
    raw = max(top, 6) / 6
    unit = :math.pow(10, floor(:math.log10(raw)))
    round(Enum.find([1, 2, 5, 10], &(&1 * unit >= raw)) * unit)
  end

  # 300,000,000,000,000 zats is "3M"; 50,000,000,000,000 is "500k".
  defp axis(0), do: "0"

  defp axis(zat) do
    zec = div(zat, 100_000_000)

    cond do
      zec >= 1_000_000 -> Format.secs(zec / 1_000_000) <> "M"
      zec >= 1_000 -> Format.secs(zec / 1_000) <> "k"
      true -> Format.zec_short(zat)
    end
  end

  # The axis runs over whole percents around the shares, at least one apart.
  defp share(points, xs) do
    values = for {_h, s} <- points, do: s.shielded * 100 / s.supply
    low = floor(Enum.min(values))
    high = max(ceil(Enum.max(values)), low + 1)
    y = fn v -> (high - v) * 100 / (high - low) end
    line = Enum.zip(xs, Enum.map(values, y))
    label = fn {_h, s} -> s.share end

    %{
      ticks: for(v <- Enum.uniq([high, div(high + low, 2), low]), do: {"#{v}%", y.(v)}),
      d: "M" <> Enum.map_join(line, "L", fn {x, y} -> "#{n(x)} #{n(y)}" end),
      first: {label.(hd(points)), elem(hd(line), 1)},
      now: {label.(List.last(points)), elem(List.last(line), 1)}
    }
  end

  defp n(x), do: :erlang.float_to_binary(x / 1, decimals: 2)
end
