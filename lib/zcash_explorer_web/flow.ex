defmodule ZcashExplorerWeb.Flow do
  @moduledoc """
  Geometry of the transaction page's flow diagram (the v2 Transaction board;
  spec 7). Three columns: transparent inputs, then the shielded pools the
  transaction touched (the transaction itself when it touched none), then
  transparent outputs and the fee. Every strand runs between a side column and
  the middle one, its width following its value, so none joins an input to an
  output: a transaction never says which input paid which output.

  `layout/1` is the wide drawing (viewBox 1280 wide, 1:1 at 1440 px) and
  `tall/1` the phone's, top to bottom (358 wide, MobileTx). Coordinates are SVG
  user units at the boards' scale, so text set in px keeps its size.
  """
  alias ZcashExplorer.Transactions.{Fee, Kind}

  @width 1280
  # Inputs span x 0..288, the middle 432..752, outputs and the fee 944..1280.
  @in_w 288
  @mid_x 432
  @mid_w 320
  @out_x 944
  # Column heads sit above y 60. A node is 72 high and 20 apart; an empty
  # column is one 70-high box with a caption under it. A pool box is 180 high
  # and keeps 60 under it for its net value balance; a transaction box is 96.
  @top 60
  @node 72
  @gap 20
  @empty 70
  @caption 40
  @pool 180
  @plain 96
  @label 60
  @cap 24
  # The phone's: 358 wide, boxes 266 wide (the fee's 358) and 12 apart, the
  # fee's dotted line in the lane at x 314.
  @tall_w 358
  @tall_box 266
  @tall_pool 132
  @tall_plain 64
  @tall_node 70
  @tall_gap 12

  @doc """
  The rows of transaction `tx` (after `Prevouts.enrich/2`) as `{from, to}`,
  each row `%{kind, label, value, class}`; `fee` is `Fee.zat/1`. A pool row
  also has its `id`, an output its `n`, the fee `derived` (false when a v7
  transaction states it). A post-quantum input or output (v7, ZIP 273) is
  `kind: :pq`, and value removed from circulation (ZIP 233) `kind: :removed`
  after the outputs: neither has an address to name. A pool is one row valued by its
  public net change, never by its notes: on the left when value left it (or
  it had no net change, and no value), on the right when value entered it.
  Every row is listed, so the From → To list on the page can use them too.
  """
  def sides(tx, fee) do
    changes = for pool <- Kind.pools(tx), do: {pool, Kind.change(tx, pool)}
    entered = for {pool, zat} <- changes, zat > 0, do: pool(pool, zat)

    outputs =
      for(out <- tx["vout"] || [], do: row(:address, address(out), out["valueZat"])) ++
        for(out <- tx["pqvout"] || [], do: row(:pq, "Post-quantum output", out["valueZat"]))

    outputs =
      Enum.zip_with(outputs, Kind.outputs(tx), &Map.put(&1, :n, &2["n"])) ++
        for zat <- List.wrap(Fee.removed(tx)), do: row(:removed, "Removed from circulation", zat)

    {inputs, fee} =
      if Kind.of(tx) == :coinbase do
        total = Enum.sum(for row <- entered ++ outputs, do: row.value)
        {[%{row(:coinbase, "Coinbase", total) | class: "k-coinbase"}], []}
      else
        {for(vin <- tx["vin"] || [], do: row(:address, vin["address"], vin["valueSat"])) ++
           for(pq <- tx["pqvin"] || [], do: row(:pq, "Post-quantum input", pq["valueSat"])),
         [
           %{
             kind: :fee,
             label: "Fee",
             value: fee,
             class: "fl-fee",
             derived: is_nil(Fee.stated(tx))
           }
         ]}
      end

    left = for {pool, zat} <- changes, zat <= 0, do: pool(pool, if(zat < 0, do: -zat))
    {left ++ inputs, entered ++ outputs ++ fee}
  end

  @doc """
  The wide drawing of `sides/2`'s rows:

      %{width, height, c, from, mid, to, strands, empty}

  `from` are the inputs (or the coinbase), `to` the outputs then the fee, each
  at most #{@cap} rows and then one "+N more" row; a node is its row plus
  `x, y, w, h, cy` (its box and middle) and `t`, its strand's width (2 to
  48 by value; 2 when unknown). `mid` are the pool boxes, `dir: :out` or
  `:in`, or one `kind: :tx` box when no pool was touched; strands meet on the
  first box's middle line `c`. `empty` lists the sides with nothing to draw,
  as `{:from | :to, y}` (a box with a caption). A strand is
  `%{side, t, class, d}`: `d` a closed path between a side column and the
  middle, or for the fee an open path, drawn as a dotted 2 px line.
  """
  def layout({from, to}) do
    %{inputs: inputs, mid: mid, outputs: outputs, fee: fee, peak: peak} = parts(from, to)
    inputs = for n <- inputs, do: Map.put(n, :t, width(n.value, peak))
    outputs = for n <- outputs, do: Map.put(n, :t, width(n.value, peak))
    band_in = Enum.sum(for n <- inputs, do: n.t)
    band_out = Enum.sum(for n <- outputs, do: n.t)

    first = if hd(mid).kind == :tx, do: @plain, else: @pool
    first = max(first, max(band_in, band_out) + 64)
    hin = block(length(inputs))
    hout = block(length(outputs))
    c = @top + div(Enum.max([first, hin, hout]), 2)

    inputs = column(inputs, 0, @in_w, c - div(hin, 2))
    outputs = column(outputs, @out_x, @width - @out_x, c - div(hout, 2))
    out_end = c + div(hout, 2) + if(outputs == [], do: @caption, else: 0)
    y = out_end + @gap

    fee =
      for n <- fee, do: Map.merge(n, %{x: @out_x, y: y, w: @width - @out_x, h: 64, cy: y + 32})

    {mid, mid_end} =
      mid
      |> Enum.with_index()
      |> Enum.map_reduce(c - div(first, 2), fn {box, i}, y ->
        h = if i == 0, do: first, else: @pool
        label = if box.kind == :pool, do: @label, else: 0

        {Map.merge(box, %{x: @mid_x, y: y, w: @mid_w, h: h, cy: y + div(h, 2)}),
         y + h + label + @gap}
      end)

    fee_strands =
      for n <- fee do
        y0 = min(c + div(band_out, 2) + 48, c + div(first, 2) - 18)
        x = div(@mid_x + @mid_w + @out_x, 2)
        d = "M#{@mid_x + @mid_w} #{y0}C#{x} #{y0} #{x} #{n.cy} #{@out_x} #{n.cy}"
        %{side: :to, t: 2, class: "fl-fee", d: d}
      end

    source = if inputs == [], do: hd(mid).class, else: Enum.max_by(inputs, &(&1.value || 0)).class

    strands =
      band(inputs, @in_w, @mid_x, c, :from, & &1.class) ++
        band(outputs, @out_x, @mid_x + @mid_w, c, :to, fn _ -> source end) ++ fee_strands

    bottoms = [
      c + div(hin, 2) + if(inputs == [], do: @caption, else: 0),
      mid_end - @gap,
      out_end | for(n <- fee, do: n.y + n.h)
    ]

    %{
      width: @width,
      height: Enum.max(bottoms),
      c: c,
      from: inputs,
      mid: mid,
      to: outputs ++ for(n <- fee, do: Map.put(n, :t, 2)),
      strands: strands,
      empty:
        for(
          {side, list, h} <- [{:from, inputs, hin}, {:to, outputs, hout}],
          list == [],
          do: {side, c - div(h, 2)}
        )
    }
  end

  @doc """
  The phone's drawing, top to bottom (MobileTx): the inputs, one strand into
  the middle, the pool boxes (or the transaction's), one strand out to the
  outputs, the fee below them with its dotted line in the lane at the right,
  then the notes. Each strand carries its side's total, so its width is to
  the same scale as the others (`peak` zats are 48 wide).

      %{width, height, peak, from, mid, to, fee, strands, line, notes}

  `strands` are `%{x, y, w, h, class}` rects, `line` the fee's
  `%{x, y0, y1}` (or nil) and `notes` the y of the first note line.
  """
  def tall({from, to}) do
    %{inputs: inputs, mid: mid, outputs: outputs, fee: fee} = parts(from, to)
    sum_in = total(inputs)
    sum_out = total(outputs)

    peak =
      Enum.max([
        1 | for(v <- [sum_in, sum_out | Enum.map(fee ++ mid, & &1.value)], is_integer(v), do: v)
      ])

    {inputs, y} = tall_column(inputs, if(inputs == [], do: 0, else: 24), @tall_box)

    strand_in =
      if inputs == [], do: [], else: [tall_strand(sum_in, peak, y, 40, hd(inputs).class)]

    y = if inputs == [], do: y, else: y + 40

    {mid, mid_end} =
      Enum.map_reduce(mid, y, fn box, y ->
        h = if box.kind == :tx, do: @tall_plain, else: @tall_pool
        {Map.merge(box, %{x: 0, y: y, w: @tall_w, h: h}), y + h + @tall_gap}
      end)

    mid_end = mid_end - @tall_gap
    source = if inputs == [], do: hd(mid).class, else: hd(inputs).class

    {strand_out, y} =
      if outputs == [],
        do: {[], mid_end},
        else: {[tall_strand(sum_out, peak, mid_end, 56, source)], mid_end + 56}

    # Without a fee (a coinbase) no line runs down the right: the boxes take
    # the width, so a payee's name fits beside the address.
    {outputs, y} = tall_column(outputs, y, if(fee == [], do: @tall_w, else: @tall_box))
    fee = for n <- fee, do: Map.merge(n, %{x: 0, y: y + 30, w: @tall_w, h: 64})
    line = for n <- fee, do: %{x: 314, y0: mid_end, y1: n.y}
    notes = if fee == [], do: y + 30, else: hd(fee).y + 64 + 30

    %{
      width: @tall_w,
      height: notes + 2 * 18 + 12,
      peak: peak,
      from: inputs,
      mid: mid,
      to: outputs,
      fee: List.first(fee),
      strands: strand_in ++ strand_out,
      line: List.first(line),
      notes: notes
    }
  end

  # The rows split by column, capped, with the scale's peak: the largest
  # public value of any row.
  defp parts(from, to) do
    {pools_out, inputs} = Enum.split_with(from, &(&1.kind == :pool))
    {pools_in, rest} = Enum.split_with(to, &(&1.kind == :pool))
    {fee, outputs} = Enum.split_with(rest, &(&1.kind == :fee))

    mid =
      for(p <- pools_out, do: Map.put(p, :dir, :out)) ++
        for(p <- pools_in, do: Map.put(p, :dir, :in))

    %{
      inputs: cap(inputs),
      mid:
        if(mid == [],
          do: [%{kind: :tx, label: "Transaction", value: nil, class: "fl-tx"}],
          else: mid
        ),
      outputs: cap(outputs),
      fee: fee,
      peak: Enum.max([1 | for(%{value: v} <- from ++ to, is_integer(v), do: v)])
    }
  end

  defp row(kind, label, value),
    do: %{kind: kind, label: label, value: value, class: "p-transparent"}

  defp pool(pool, value),
    do: %{
      kind: :pool,
      id: pool,
      label: String.capitalize(pool) <> " pool",
      value: value,
      class: "p-" <> pool
    }

  defp address(out),
    do:
      List.first(get_in(out, ["scriptPubKey", "addresses"]) || []) ||
        get_in(out, ["scriptPubKey", "type"])

  defp cap(rows) when length(rows) <= @cap, do: rows

  defp cap(rows) do
    {shown, rest} = Enum.split(rows, @cap)

    shown ++
      [%{kind: :more, label: "+#{length(rest)} more", value: total(rest), class: hd(rest).class}]
  end

  # The rows' value, or nil when one is unknown.
  defp total(rows) do
    values = for row <- rows, do: row.value
    if Enum.all?(values, &is_integer/1), do: Enum.sum(values)
  end

  defp width(v, peak) when is_integer(v), do: min(max(div(v * 48 + div(peak, 2), peak), 2), 48)
  defp width(_unknown, _peak), do: 2

  defp block(0), do: @empty
  defp block(n), do: n * @node + (n - 1) * @gap

  defp column(rows, x, w, y0) do
    rows
    |> Enum.map_reduce(y0, fn row, y ->
      {Map.merge(row, %{x: x, y: y, w: w, h: @node, cy: y + div(@node, 2)}), y + @node + @gap}
    end)
    |> elem(0)
  end

  # One side's strands, stacked on the middle box's edge around `c`.
  defp band(nodes, x_side, x_mid, c, side, class) do
    top = c - div(Enum.sum(for n <- nodes, do: n.t), 2)

    nodes
    |> Enum.map_reduce(top, fn n, b ->
      a = n.cy - div(n.t, 2)
      {x0, y0, x1, y1} = if side == :from, do: {x_side, a, x_mid, b}, else: {x_mid, b, x_side, a}
      x = div(x0 + x1, 2)

      d =
        "M#{x0} #{y0}C#{x} #{y0} #{x} #{y1} #{x1} #{y1}V#{y1 + n.t}" <>
          "C#{x} #{y1 + n.t} #{x} #{y0 + n.t} #{x0} #{y0 + n.t}Z"

      {%{side: side, t: n.t, class: class.(n), d: d}, b + n.t}
    end)
    |> elem(0)
  end

  defp tall_column(rows, y0, w) do
    Enum.map_reduce(rows, y0, fn row, y ->
      {Map.merge(row, %{x: 0, y: y, w: w, h: @tall_node}), y + @tall_node + @tall_gap}
    end)
    |> then(fn {nodes, y} -> {nodes, if(nodes == [], do: y, else: y - @tall_gap)} end)
  end

  # A strand down the middle of the boxes' column, `value` wide to scale.
  defp tall_strand(value, peak, y, h, class) do
    t = width(value, peak)
    %{x: div(@tall_box - t, 2), y: y, w: t, h: h, class: class}
  end
end
