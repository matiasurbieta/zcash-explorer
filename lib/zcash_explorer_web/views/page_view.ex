defmodule ZcashExplorerWeb.PageView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Format

  # price/0 lived here reading a :price_cache that is never started, so it
  # raised on every call. Nothing referenced it.

  # A label's row, and the rows whose last label must be at least 8 points to
  # its left: a dn2 tick runs down through the dn row, past its labels' text.
  @tl_rows [{"up", ~w(up)}, {"dn2", ~w(dn2 dn)}, {"dn", ~w(dn)}]

  @doc """
  The /upgrades timeline, as on the board: `x` is a height's share, in
  percent, of an axis from genesis that puts the tip at 88% and every listed
  height at or under 94%. The axis line runs to the tip, so NU8 without a
  height, at 94%, sits past it. In height order, each label takes the first
  row with 8 points of room (see @tl_rows), or else the roomiest; `width`, the
  box's minimum in px, starts at 900 and grows until every such room spans
  72 px (8 points of 900 px), so a crowded timeline scrolls in its box instead
  of running a tick through a label.
  """
  def timeline(rows, tip) do
    # ponytail: a linear axis crowds the latest upgrades as the chain grows; with
    # NU8 near #3,685,000 the box outgrows a 1,440 px page's column around
    # #4,020,000 and scrolls there too. Zoom the axis on recent heights then.
    scale = Enum.max([1, tip / 0.88 | for(%{height: h} when is_integer(h) <- rows, do: h / 0.94)])
    x = &Float.round(&1 * 100 / scale, 2)

    {labels, {_last, tight}} =
      rows
      |> Enum.map(&%{name: &1.name, x: if(&1.height, do: x.(&1.height), else: 94)})
      |> Enum.sort_by(& &1.x)
      |> Enum.map_reduce({%{}, 8}, fn label, {last, tight} ->
        room = fn {_row, after_rows} ->
          Enum.min(for r <- after_rows, do: label.x - Map.get(last, r, -1_000))
        end

        {row, _} = pick = Enum.find(@tl_rows, &(room.(&1) >= 8)) || Enum.max_by(@tl_rows, room)
        {Map.put(label, :row, row), {Map.put(last, row, label.x), min(tight, room.(pick))}}
      end)

    listed =
      for %{height: h} = row when is_integer(h) <- rows,
          do: "#{row.name} #{Format.int(h)}#{if row.status == :scheduled, do: " (scheduled)"}"

    %{
      axis: x.(tip),
      # ponytail: room floors at 1 point, so the box stops at 7,200 px; four
      # upgrades within 1% of the axis (never on mainnet) would still touch.
      width: ceil(7_200 / max(tight, 1)),
      labels: labels,
      label:
        "Activation heights from genesis to the tip at #{Format.int(tip)}: " <>
          Enum.join(listed, "; ") <>
          "." <> if(Enum.any?(rows, &is_nil(&1.height)), do: " NU8 has no height yet.", else: "")
    }
  end

  defp status_word(:active), do: "Active"
  defp status_word(:scheduled), do: "Scheduled"
  defp status_word(:not_scheduled), do: "Not scheduled"

  # A UTC date that Preferences can show as a local date or unix seconds.
  defp date(assigns) do
    ~H"""
    <time datetime={@unix |> DateTime.from_unix!() |> DateTime.to_iso8601()} data-date><%= Format.date(@unix) %></time>
    """
  end

  # Testnet coins are TAZ, as everywhere else in the explorer.
  defp unit("mainnet"), do: "ZEC"
  defp unit(_testnet), do: "TAZ"

  # What each upgrade changed, in the board's words. NU8 points at the drafts
  # line while it is shown; any other upgrade without words here (NU6.1, NU6.2,
  # an active NU8, a name zebra adds later) at the ZIP index.
  defp what_changed(%{name: "NU8", drafts: true} = assigns) do
    ~H"""
    <a href="#nu8-drafts">Draft ZIPs</a>
    """
  end

  defp what_changed(assigns) do
    ~H"""
    <%= case @name do %>
      <% "Overwinter" -> %>Transaction expiry
      <% "Sapling" -> %><.pool id="sapling" name="Sapling" /> shielded pool
      <% "Blossom" -> %>75 s blocks
      <% "Heartwood" -> %>Shielded coinbase
      <% "Canopy" -> %>Dev fund, first halving
      <% "NU5" -> %><.pool id="orchard" name="Orchard" /> pool, unified addresses
      <% "NU6" -> %><.pool id="lockbox" name="Lockbox" /> and Zcash Community Grants streams, second halving
      <% "NU6.3" -> %><.pool id="ironwood" name="Ironwood" /> pool, <.pool id="orchard" name="Orchard" /> spend-only
      <% "NU7" -> %>25 s blocks, Network Sustainability Mechanism, <.pool id="sprout" name="Sprout" /> frozen
      <% name -> %><a href="https://zips.z.cash/">ZIP index<span class="sr"> for <%= name %></span></a>
    <% end %>
    """
  end

  defp pool(assigns) do
    ~H"""
    <span class="sw-name"><i class={"sw p-#{@id}"} aria-hidden="true"></i><%= @name %></span>
    """
  end
end
