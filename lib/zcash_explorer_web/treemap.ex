defmodule ZcashExplorerWeb.Treemap do
  @moduledoc """
  The block page's tile map (BlockFinal2): a tile per transaction, its area by
  size in bytes, each floored at a quarter of an equal share (total / 4n) so
  the smallest stay clickable. The coinbase and the transparent transactions
  fill a column on the left; those that touched a shielded pool fill the rest,
  under the board's "Touched a shielded pool" bracket. Each side keeps spec
  4.3's kind order, then block order, and is squarified (Bruls, Huizing and
  van Wijk) toward tiles twice as wide as tall, as wide as their label
  plates; that draws the board's own layout of #3,674,502.
  """
  alias ZcashExplorer.Transactions.Kind

  @open [:coinbase, :transparent]
  @aspect 2

  @doc """
  `%{left, floor, tiles}` for `txs` (getblock(h, 2)'s, in block order) laid
  out in a `w`×`h` box: `left` is the open column's width and `floor` the
  smallest weight in bytes. Each tile is `%{n, tx, kind, x, y, w, h}`, `n`
  counting from 1 in block order. Positions and sizes are % of the box.
  """
  def layout(txs, w \\ 1280, h \\ 360)
  def layout([], _w, _h), do: %{left: 0.0, floor: 0, tiles: []}

  def layout(txs, w, h) do
    floor = max(div(Enum.sum(Enum.map(txs, &bytes/1)), 4 * length(txs)), 1)
    rank = Map.new(Enum.with_index(Kind.all()))

    items =
      for {tx, n} <- Enum.with_index(txs, 1),
          do: %{n: n, tx: tx, kind: kind(tx), weight: max(bytes(tx), floor)}

    total = Enum.sum(Enum.map(items, & &1.weight))
    items = items |> Enum.map(&Map.put(&1, :area, &1.weight * w * h / total))

    {open, shielded} =
      items |> Enum.sort_by(&{rank[&1.kind], &1.n}) |> Enum.split_with(&(&1.kind in @open))

    left = w * Enum.sum(Enum.map(open, & &1.weight)) / total

    tiles =
      for t <- fill(open, [], {0, 0, left, h}) ++ fill(shielded, [], {left, 0, w - left, h}),
          do: %{t | x: t.x * 100 / w, y: t.y * 100 / h, w: t.w * 100 / w, h: t.h * 100 / h}

    %{left: left * 100 / w, floor: floor, tiles: tiles}
  end

  # The mempool's entries carry their kind, nil until read (drawn last).
  defp kind(%{"kind" => kind}), do: kind
  defp kind(tx), do: Kind.of(tx)

  defp bytes(tx), do: tx["size"] || div(byte_size(tx["hex"] || ""), 2)

  # Grow a strip along the box's shorter side while its worst tile gets
  # closer to @aspect, then lay it and go on in what is left.
  defp fill([], [], _box), do: []
  defp fill([], row, box), do: elem(lay(row, box), 0)
  defp fill([item | rest], [], box), do: fill(rest, [item], box)

  defp fill([item | rest] = items, row, box) do
    if worst(row ++ [item], box) <= worst(row, box) do
      fill(rest, row ++ [item], box)
    else
      {tiles, box} = lay(row, box)
      tiles ++ fill(items, [], box)
    end
  end

  # How far the strip's worst tile is from @aspect (1 is exact).
  defp worst(row, {_x, _y, w, h}) do
    t = Enum.sum(Enum.map(row, & &1.area)) / min(w, h)

    Enum.max(
      for %{area: a} <- row do
        ratio = if w >= h, do: t * t / a, else: a / (t * t)
        max(ratio / @aspect, @aspect / ratio)
      end
    )
  end

  # A column at the left of a wide box, a row across the top of a tall one.
  defp lay(row, {x, y, w, h}) do
    t = Enum.sum(Enum.map(row, & &1.area)) / min(w, h)

    if w >= h do
      {tiles, _y} = Enum.map_reduce(row, y, &{tile(&1, x, &2, t, &1.area / t), &2 + &1.area / t})
      {tiles, {x + t, y, w - t, h}}
    else
      {tiles, _x} = Enum.map_reduce(row, x, &{tile(&1, &2, y, &1.area / t, t), &2 + &1.area / t})
      {tiles, {x, y + t, w, h - t}}
    end
  end

  defp tile(item, x, y, w, h),
    do: item |> Map.take([:n, :tx, :kind]) |> Map.merge(%{x: x, y: y, w: w, h: h})
end
