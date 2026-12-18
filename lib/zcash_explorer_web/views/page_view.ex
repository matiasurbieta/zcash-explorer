defmodule ZcashExplorerWeb.PageView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.BlockView

  # price/0 lived here reading a :price_cache that is never started, so it
  # raised on every call. Nothing referenced it.

  @doc """
  getpeerinfo as /nodes counts it: `%{peers, inbound, outbound, ping_ms}`,
  nil on a cold cache. Never the addresses: publishing them told anyone
  where this node's peers are. zebra gives addr, inbound and, once
  measured, pingtime (seconds); `ping_ms` is the median of those, or nil.
  """
  def peers(nodes) when is_list(nodes) do
    inbound = Enum.count(nodes, &(&1["inbound"] == true))
    pings = nodes |> Enum.map(& &1["pingtime"]) |> Enum.filter(&is_number/1) |> Enum.sort()

    %{
      peers: length(nodes),
      inbound: inbound,
      outbound: length(nodes) - inbound,
      ping_ms: median_ms(pings)
    }
  end

  def peers(_cold), do: nil

  defp median_ms([]), do: nil

  defp median_ms(sorted) do
    n = length(sorted)
    mid = Enum.at(sorted, div(n, 2))
    median = if rem(n, 2) == 1, do: mid, else: (Enum.at(sorted, div(n, 2) - 1) + mid) / 2
    round(median * 1000)
  end

  @doc ~S|The node's software from getinfo's subversion: "/Zebra:8.0.0/" is "Zebra 8.0.0"; nil otherwise.|
  def software(%{"subversion" => sub}) when is_binary(sub) do
    case Regex.run(~r{^/([^:/]+):([^/(]+)}, sub) do
      [_, name, version] -> "#{name} #{version}"
      nil -> nil
    end
  end

  def software(_info), do: nil

  @doc ~S|getblockchaininfo's chain by name: "main" is "Mainnet"; another id as zebra gives it.|
  def chain_name(%{"chain" => "main"}), do: "Mainnet"
  def chain_name(%{"chain" => "test"}), do: "Testnet"
  def chain_name(%{"chain" => "regtest"}), do: "Regtest"
  def chain_name(%{"chain" => chain}) when is_binary(chain), do: chain
  def chain_name(_metrics), do: nil

  @doc "The CSP every response carries, as `[{directive, [value]}]`, and the referrer policy."
  def policy do
    headers = ZcashExplorerWeb.Plugs.SecurityHeaders.headers()

    csp =
      for d <- String.split(headers["content-security-policy"], ";", trim: true) do
        [name | values] = String.split(d)
        {name, values}
      end

    {csp, headers["referrer-policy"]}
  end

  @doc "The same two headers as one would read them in the browser's network panel."
  def policy_text do
    headers = ZcashExplorerWeb.Plugs.SecurityHeaders.headers()

    "content-security-policy: #{headers["content-security-policy"]}\n" <>
      "referrer-policy: #{headers["referrer-policy"]}"
  end

  defp active(rows), do: Enum.filter(rows, &(&1.status == :active))

  @doc "Whether the NU7 before → after card shows: while NU7 is active."
  def nu7_card?(rows), do: Enum.any?(rows, &(&1.name == "NU7" and &1.status == :active))

  # The card's subsidy per block after NU7.
  @nu7_subsidy 52_083_333

  @doc "Whether the NU7 card already prints `zat` as the subsidy after NU7 (the halving card's Now, until the halving)."
  def in_nu7_table?(rows, zat), do: zat == @nu7_subsidy and nu7_card?(rows)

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

  # A UTC date that Preferences can show as a local date or unix seconds.
  defp date(assigns) do
    ~H"""
    <time datetime={@unix |> DateTime.from_unix!() |> DateTime.to_iso8601()} data-date><%= Format.date(@unix) %></time>
    """
  end

  # The 21 million coin cap, in zats.
  @cap 2_100_000_000_000_000

  @doc """
  /pools' supply checks on `Home.privacy/1`'s figures: `sum` of the pools
  against the supply (`exact`), no pool below zero (ZIP 209), and the supply
  within the cap, with the share `issued` of it.
  """
  def supply_checks(%{pools: pools, supply: supply}) do
    sum = Enum.sum(for {_id, zat} <- pools, do: zat)

    %{
      sum: sum,
      exact: sum == supply,
      positive: Enum.all?(pools, fn {_id, zat} -> zat >= 0 end),
      capped: supply <= @cap,
      issued: Format.percent(supply, @cap),
      issued_w: BlockView.pct(supply, @cap)
    }
  end

  @doc """
  The line under a pool's status tag on /pools: the height of the upgrade the
  tag names ("Frozen since NU7", from `Upgrades.list/1`), or a few words; nil
  for none.
  """
  def pool_note("transparent", _tag, _upgrades), do: "addresses and amounts visible"
  def pool_note(id, _tag, _upgrades) when id in ~w(lockbox fdldf), do: elem(pool_key(id), 1)

  def pool_note(_id, tag, upgrades) do
    with [_, name] <- Regex.run(~r/ since (\S+)$/, tag || ""),
         %{height: height} when is_integer(height) <- Enum.find(upgrades, &(&1.name == name)) do
      height
    else
      _ -> nil
    end
  end

  # A supply check's mark: a tick, or a cross when it fails.
  defp check_mark(assigns) do
    ~H"""
    <svg class="ic" width="16" height="16" viewBox="0 0 16 16" role="img" aria-label={if @ok, do: "Pass", else: "Fail"}><path d={if @ok, do: "M3 8.5l3 3L13 4.5", else: "M4 4l8 8M12 4l-8 8"}></path></svg>
    """
  end

  # Testnet coins are TAZ, as everywhere else in the explorer.
  defp unit("mainnet"), do: "ZEC"
  defp unit(_testnet), do: "TAZ"

  # What each upgrade changed, in the board's words. NU7 points at its
  # before → after card while it shows; any other upgrade without words here
  # (NU6.1, NU6.2, a name zebra adds later) at the ZIP index.
  defp what_changed(%{name: "NU7", nu7_card: true} = assigns) do
    ~H"""
    <.sw id="sprout" />Sprout frozen · <a href="#nu7-h">before → after below</a>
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
      <% "NU6" -> %><.key_tip id="kt-lockbox" key={pool_key("lockbox")}><span><.sw id="lockbox" />Lockbox</span></.key_tip> and Zcash Community Grants (ZCG) streams, second halving
      <% "NU6.3" -> %><.sw id="ironwood" />Ironwood pool; <.sw id="orchard" />Orchard spend-only
      <% "NU7" -> %>25 s blocks, Network Sustainability Mechanism (NSM), <.sw id="sprout" />Sprout frozen
      <% "NU8" -> %><.key_tip id="kt-fdldf" key={pool_key("fdldf")}><span><.sw id="fdldf" />Future Dev and Legal Defense Fund</span></.key_tip> in place of the ZCG stream, v7 transactions
      <% name -> %><a href="https://zips.z.cash/">See the ZIP index<span class="sr"> for <%= name %></span></a>
    <% end %>
    """
  end

  @doc """
  A failed broadcast in plain words. `message` is the node's, or the RPC
  client's (an atom's name such as "econnrefused", or "Unknown error.")
  when the node never answered. zebra's own phrases come from its mempool
  errors (zebrad/src/components/mempool/error.rs and storage.rs); "already"
  alone also appears in a refusal ("…has already spent some of its inputs").
  """
  def broadcast_error(message) do
    cond do
      message =~ ~r/^[a-z_]+$/ or message == "Unknown error." ->
        "The node did not answer. Try again in a minute: sending the same transaction twice does no harm."

      message =~ ~r/already exists in mempool|already queued for download/i ->
        "The node already has this transaction."

      message =~ ~r/committed to the best chain/i ->
        "This transaction is already in a block."

      message =~
          ~r/already spent some of its inputs|inputs were spent, or nullifiers were revealed/i ->
        "The node refused the transaction: another transaction already spends the same funds."

      message =~ ~r/hex|digit|character|string length|decode|deserializ|parse|io error|buffer/i ->
        "The node could not read this as a transaction. Check that the whole raw transaction was pasted, in hex."

      true ->
        "The node refused the transaction, so it was not sent."
    end
  end

  @doc "Why /vk did not start a scan, in plain words (a spending key has its own alert)."
  def vk_error(:not_vk), do: "This is not a Sapling viewing key: one starts with zxviews."

  def vk_error(:height),
    do: "The birthday height is a block height: a whole number, like 2000000."

  def vk_error(:busy), do: "Ten scans are running already. Try again in a few minutes."
  def vk_error(:not_started), do: "The scan could not start. Try again in a few minutes."

  @doc ~S|The scan container's limits from the config, in words: `{"0.2", "2,048 MB"}`. Docker's k, m and g are kB, MB and GB.|
  def vk_limits do
    conf = Application.get_env(:zcash_explorer, Zcashex)

    mem =
      case Regex.run(~r/^(\d+)([kmg])b?$/i, conf[:vk_mem] || "") do
        [_, n, unit] -> "#{Format.int(String.to_integer(n))} #{String.upcase(unit)}B"
        _ -> conf[:vk_mem]
      end

    {conf[:vk_cpus], mem}
  end

  # /api's Example: what GET /api/v1/tx/:txid answered for this transaction
  # on mainnet (a test holds it to the endpoint's answer for the same one).
  @api_example_txid "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"
  @api_example """
  {
    "txid": "#{@api_example_txid}",
    "summary": "Deshielding: 70.00000000 ZEC left the Ironwood pool to 1 transparent output. The shielded sender stays private.",
    "kind": "deshielding",
    "pools": ["ironwood"],
    "height": 3674455,
    "block_hash": "00000000007286b7d9e4080b8f21ff657158d973e2b8f20d36221d1e7c648a3b",
    "time": 1797214293,
    "status": "final",
    "fee_zat": 170000,
    "size": 536254,
    "transparent_in": [],
    "transparent_out": [
      {"n": 0, "address": "t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9", "value_zat": 7000000000}
    ],
    "hidden_by_design": ["sender", "notes_spent", "memo", "amounts_inside_the_pool"]
  }
  """

  @doc "/api's Endpoints table: `{path, query, returns, kept for}`, in the router's spelling."
  def api_endpoints do
    [
      {"/api/v1/tx/:txid", nil,
       "One transaction: its sentence, kind, pools, height, status, fee, transparent inputs and outputs, and what is hidden by design.",
       "1 day once final; 15 s confirmed; 5 s pending"},
      {"/api/v1/block/:hash_or_height", nil,
       "One block by hash or height: header fields, the reward and who received it, the fees, the txids.",
       "1 day once final; 15 s before"},
      {"/api/v1/blocks", "?before=&limit=",
       "Block summaries, newest first. limit goes up to 50; 20 when left out.",
       "15 s; 1 day when before is given and every block listed is final"},
      {"/api/v1/address/:addr", nil, "A transparent address: balance, received and sent.",
       "15 s"},
      {"/api/v1/address/:addr/txs", "?before=&limit=",
       "Its transactions, newest first, each with the net amount for the address, the fee, kind and status. limit goes up to 50; 25 when left out.",
       "15 s; 1 day when before is given and every row is final"},
      {"/api/v1/address/:addr/utxos", nil,
       "Its unspent outputs, their count and total. For an address with more than 1,000 transactions utxos is null, with the reason.",
       "15 s"},
      {"/api/v1/mempool", nil,
       "The transactions waiting in this node’s mempool: kind, sentence, size, fee, expiry height.",
       "5 s"},
      {"/api/v1/pools", nil,
       "The value pools at the tip: each pool in zats, the supply, the shielded total.", "15 s"},
      {"/api/v1/upgrades", nil,
       "Network upgrades: activation height, status and time; for a scheduled one, an estimate at 25 s per block.",
       "15 s"},
      {"/api/v1/supply", "?q=",
       "zebra’s valuePools array. ?q=totalSupply and ?q=circulatingSupply answer one number, as plain text.",
       "15 s"},
      {"/api/v1/blockchain-info", nil, "zebra’s getblockchaininfo, with the node’s build.",
       "15 s"}
    ]
  end

  def api_example_txid, do: @api_example_txid
  def api_example, do: String.trim(@api_example)

  @doc "JSON text in the code block's colours (6.15): keys, strings and numbers."
  def json_marks(json) do
    escaped = json |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()

    ~r/(&quot;[^&]*&quot;)(:?)|\b(\d+)\b/
    |> Regex.replace(escaped, fn
      _all, "", "", number -> ~s(<span class="n">#{number}</span>)
      _all, text, "", _ -> ~s(<span class="s">#{text}</span>)
      _all, key, ":", _ -> ~s(<span class="k">#{key}</span>:)
    end)
    |> Phoenix.HTML.raw()
  end
end
