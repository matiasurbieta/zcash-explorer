defmodule ZcashExplorerWeb.PageView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Format

  # price/0 lived here reading a :price_cache that is never started, so it
  # raised on every call. Nothing referenced it.

  @words ~w(no one two three four five six seven eight nine ten eleven twelve thirteen
            fourteen fifteen sixteen seventeen eighteen nineteen twenty)

  @doc ~S|A count in words, as the boards write them in prose: 11 is "eleven".|
  def words(n) when n in 0..20, do: Enum.at(@words, n)
  def words(n), do: Format.int(n)

  defp active(rows), do: Enum.filter(rows, &(&1.status == :active))

  @doc ~S|The standfirst's first sentence: "Eleven upgrades are active on mainnet."|
  def active_sentence(rows, network) do
    case length(active(rows)) do
      1 -> "One upgrade is active on #{network}."
      n -> "#{String.capitalize(words(n))} upgrades are active on #{network}."
    end
  end

  @doc """
  The timeline's sentence heading: how many activations landed in the latest
  year, from the activation blocks' times. Without every time it can't count
  a year, so it names the count only.
  """
  def tl_heading(rows) do
    active = active(rows)
    n = length(active)
    year = &DateTime.from_unix!(&1).year

    cond do
      n == 0 ->
        "No upgrade is active yet"

      Enum.all?(active, &is_integer(&1.time)) ->
        latest = year.(List.last(active).time)
        k = Enum.count(active, &(year.(&1.time) == latest))

        cond do
          n == 1 ->
            "One activation, in #{latest}"

          k == n and n == 2 ->
            "Both activations landed in #{latest}"

          k == n ->
            "All #{words(n)} activations landed in #{latest}"

          true ->
            "#{String.capitalize(words(k))} of the #{words(n)} activations landed in #{latest}"
        end

      true ->
        "#{String.capitalize(words(n))} activations by height"
    end
  end

  # The board's box: 224 px tall and at least 1,180 px wide, labels far above
  # (0), near above (66) or below (133) the axis at 132 px. In px of that
  # minimum: a near label's text box, the gap two labels on one level keep,
  # and how far a tick below the axis keeps from a ruler or year label.
  @tl_min 1_180
  @tl_text 80
  @tl_gap 88
  @tl_under 16
  # Where an upgrade with no height sits, past the axis break.
  @tl_slot 96

  @doc """
  The /upgrades timeline, as on the board: `x` is a height's share, in
  percent, of an axis from genesis whose length `m` (millions of blocks) puts
  the highest height, the tip or a scheduled upgrade, at 92%, so labels fit
  and an upgrade without a height (NU8) sits past an axis break at 96%. The
  ruler is labelled every million up to 90%. The tip is a gold mark with its
  label below the axis; NU8 without a height is far above. Every other label
  takes, in height order, the first level with room: near above, below, far
  above. Room is 88 px between labels on one level, a far tick 80 px right of
  a near label (its text), and a tick below the axis 16 px off the ruler's
  and the year's labels. When no level has room the roomiest wins and
  `width`, the box's minimum in px, grows until it has.
  """
  def timeline(rows, tip, tip_time) do
    top = max(Enum.max([tip | for(%{height: h} when is_integer(h) <- rows, do: h)]), 1)
    m = top / 920_000
    x = &Float.round(&1 * 92 / top, 3)

    # labelled up to 90%, and never where the tip's label hangs below the axis
    ticks =
      for k <- 0..trunc(m),
          t = x.(k * 1_000_000),
          t <= 90 and (k == 0 or abs(t - x.(tip)) * @tl_min / 100 >= @tl_under),
          do: {t, if(k == 0, do: "0", else: "#{k}M")}

    year = year_span(active(rows), x)

    fixed = [
      %{name: "Tip", height: tip, kind: :tip, x: x.(tip), time: tip_time, level: :below}
      | for(
          %{height: nil} = r <- rows,
          do: %{name: r.name, height: nil, kind: :tbd, x: @tl_slot, level: :far}
        )
    ]

    under = for({t, _} <- tl_ticks_after_zero(ticks), do: {t, @tl_under}) ++ year_mark(year)

    {labels, tight} =
      rows
      |> Enum.filter(&is_integer(&1.height))
      |> Enum.map(&%{name: &1.name, height: &1.height, kind: &1.status, x: x.(&1.height)})
      |> Enum.sort_by(& &1.x)
      |> Enum.reduce({fixed, 1.0}, fn label, {placed, tight} ->
        rooms = for level <- [:near, :below, :far], do: {level, room(label, level, placed, under)}
        {level, r} = Enum.find(rooms, &(elem(&1, 1) >= 1)) || Enum.max_by(rooms, &elem(&1, 1))
        {[Map.put(label, :level, level) | placed], min(tight, r)}
      end)

    listed =
      for %{height: h} = row when is_integer(h) <- rows,
          do: "#{row.name} #{Format.int(h)}#{if row.status == :scheduled, do: " (scheduled)"}"

    %{
      m: Float.round(m, 6),
      axis: x.(tip),
      ticks: ticks,
      year: year,
      brk: Enum.any?(rows, &is_nil(&1.height)),
      labels: Enum.sort_by(labels, & &1.x),
      # ponytail: a linear axis crowds the newest upgrades as the chain grows
      # (NU8 a few thousand blocks past NU7 widens the box past a 1,440 px
      # column); zoom the axis on recent heights if that bites. Room floors at
      # 1/6, so the box stops at 7,080 px.
      width: ceil(@tl_min / max(tight, 1 / 6)),
      label:
        "Activation heights on a linear scale from genesis: " <>
          Enum.join(listed, "; ") <>
          ". The tip is at #{Format.int(tip)}." <>
          if(Enum.any?(rows, &is_nil(&1.height)),
            do: " NU8 has no height yet, so it sits past an axis break, not to scale.",
            else: ""
          )
    }
  end

  defp tl_ticks_after_zero([_zero | ticks]), do: ticks

  # The latest year's activations, bracketed under the axis, when every
  # activation has its block's time and the year has two or more.
  defp year_span(active, x) do
    if active != [] and Enum.all?(active, &is_integer(&1.time)) do
      year = &DateTime.from_unix!(&1.time).year
      latest = year.(List.last(active))

      case Enum.filter(active, &(year.(&1) == latest)) do
        [first, _ | _] = in_year ->
          {x1, x2} = {x.(first.height), x.(List.last(in_year).height)}
          %{year: latest, x: x1, x2: x2, mid: Float.round((x1 + x2) / 2, 3)}

        _one ->
          nil
      end
    end
  end

  defp year_mark(nil), do: []
  defp year_mark(%{mid: mid}), do: [{mid, 20}]

  # How much room `label` has on `level`, as a share of what it needs at the
  # box's minimum width (1 is enough).
  defp room(label, level, placed, under) do
    pct = &(&1 * 100 / @tl_min)
    gaps = for p <- placed, p.level == level, do: abs(label.x - p.x) / pct.(@tl_gap)

    crossings =
      case level do
        # its tick runs down through the near level, right of the near labels' text
        :far ->
          for p <- placed, p.level == :near, p.x <= label.x, do: (label.x - p.x) / pct.(@tl_text)

        # its text runs right, clear of the far ticks
        :near ->
          for p <- placed, p.level == :far, p.x >= label.x, do: (p.x - label.x) / pct.(@tl_text)

        # its tick runs down past the ruler's and the year's labels
        :below ->
          for {at, px} <- under, do: abs(label.x - at) / pct.(px)
      end

    Enum.min(gaps ++ crossings, fn -> 1_000.0 end)
  end

  # Mainnet's halvings before the tip, at Canopy's and NU6's heights, with
  # those blocks' times; other networks' are not listed.
  @halvings [{"1st", "Canopy", 1_046_400}, {"2nd", "NU6", 2_726_400}]
  def past_halvings(rows, "mainnet", tip) do
    for {nth, name, h} <- @halvings, h <= tip do
      time = Enum.find_value(rows, &(&1.height == h && &1.time))
      %{nth: nth, name: name, height: h, time: time}
    end
  end

  def past_halvings(_rows, _network, _tip), do: []

  # A UTC date that Preferences can show as a local date or unix seconds.
  defp date(assigns) do
    ~H"""
    <time datetime={@unix |> DateTime.from_unix!() |> DateTime.to_iso8601()} data-date><%= Format.date(@unix) %></time>
    """
  end

  # Testnet coins are TAZ, as everywhere else in the explorer.
  defp unit("mainnet"), do: "ZEC"
  defp unit(_testnet), do: "TAZ"

  # What each upgrade changed, in the board's words. NU8 points at its card's
  # proposals while they show; any other upgrade without words here (NU6.1,
  # NU6.2, an active NU8, a name zebra adds later) at the ZIP index.
  defp what_changed(%{name: "NU8", props: true} = assigns) do
    ~H"""
    <span class="tag tag-planned">Draft</span><a href="#nu-h">Proposals listed above</a>
    """
  end

  defp what_changed(assigns) do
    ~H"""
    <%= case @name do %>
      <% "Overwinter" -> %>Transaction expiry
      <% "Sapling" -> %><.sw id="sapling" />Sapling shielded pool
      <% "Blossom" -> %>75 s blocks
      <% "Heartwood" -> %>Shielded coinbase
      <% "Canopy" -> %>Dev fund, first halving
      <% "NU5" -> %><.sw id="orchard" />Orchard pool, unified addresses
      <% "NU6" -> %><.sw id="lockbox" />Lockbox and Zcash Community Grants (ZCG) streams, second halving
      <% "NU6.3" -> %><.sw id="ironwood" />Ironwood pool; <.sw id="orchard" />Orchard spend-only
      <% "NU7" -> %>25 s blocks, Network Sustainability Mechanism (NSM), <.sw id="sprout" />Sprout frozen
      <% name -> %><a href="https://zips.z.cash/">See the ZIP index<span class="sr"> for <%= name %></span></a>
    <% end %>
    """
  end

  defp download_icon(assigns) do
    ~H"""
    <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2v8M4.5 7 8 10.5 11.5 7M3 13.5h10"></path></svg>
    """
  end
end
