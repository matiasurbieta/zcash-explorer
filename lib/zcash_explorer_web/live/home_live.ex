defmodule ZcashExplorerWeb.HomeLive do
  @moduledoc """
  Home, the v2 Main board. One process per visitor and no timers: the band
  (the strip and the chain lane with its next-block card) is pushed from the
  warmers' `recent_blocks` and `mempool` topics; the paper renders once, in
  mount, from `ZcashExplorer.Home.figures/0` (read again only while it was
  read cold). Everything comes from the cache, so a visit asks the node
  nothing.
  """
  use ZcashExplorerWeb, :live_view

  alias ZcashExplorer.{Cache, Format, Home, Upgrades}
  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.{BlockView, Strip}

  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT).
  @reorg_window 99
  # Zcash's block size limit, for the next-block card.
  @max_block 2_000_000
  # Display order (spec 4.2); an id zebra adds later comes last.
  @pools ~w(ironwood sapling orchard sprout transparent lockbox)
  @shielded ~w(ironwood sapling orchard sprout)

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "recent_blocks")
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "mempool")
    end

    now = System.os_time(:second)
    figures = Home.figures()

    {:ok,
     socket
     |> assign(
       v21: true,
       live: true,
       page_title: "Zcash Explorer - Search the Zcash Blockchain",
       unit: if(mainnet?(), do: "ZEC", else: "TAZ"),
       blocks: figures.blocks,
       mempool: Strip.mempool(Cache.get("raw_mempool")),
       fresh: nil
     )
     |> paper(figures, now)
     |> push_strip(now)}
  end

  # Pushed before the warmers write the cache, so the band is built from the
  # message, never read back.
  @impl true
  def handle_info({:recent_blocks, blocks}, socket) do
    fresh = with %{"height" => h} <- List.first(socket.assigns.blocks), do: h
    now = System.os_time(:second)

    {:noreply,
     socket
     |> assign(blocks: blocks, fresh: fresh)
     |> reread(fn -> Home.figures(blocks) end, now)
     |> push_strip(now)}
  end

  def handle_info({:raw_mempool, txs}, socket) do
    now = System.os_time(:second)

    {:noreply,
     socket
     |> assign(mempool: Strip.mempool(txs))
     |> reread(&Home.figures/0, now)
     |> push_strip(now)}
  end

  # The paper, everything under the band, renders from these alone, so a push
  # that leaves them re-sends none of it.
  defp paper(socket, figures, now) do
    {blocks, f} = Map.pop(figures, :blocks)

    if f == socket.assigns[:f],
      do: socket,
      else: assign(socket, f: f, head: head(blocks), as_of: now)
  end

  # A paper read cold (a deploy rejoins open tabs before the warmers have
  # run, or the node was down) is read again on each push until it is warm,
  # so it does not keep "Not available" until a reload.
  defp reread(socket, figures, now) do
    %{head: head, f: f} = socket.assigns

    cold =
      head == nil or Enum.any?([:privacy, :hashrate, :new_coins, :next_halving], &(f[&1] == nil))

    if cold, do: paper(socket, figures.(), now), else: socket
  end

  defp push_strip(socket, now),
    do: assign(socket, strip: Strip.build(socket.assigns.blocks, socket.assigns.mempool, now))

  # The newest block at mount, for the paper's statuses and estimates.
  defp head([%{"height" => h, "time" => t} | _]), do: %{height: h, time: t}
  defp head(_cold), do: nil

  defp mainnet?, do: Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet"

  ## The band

  defp next_block(%{mempool: %{bytes: bytes}} = assigns) do
    assigns =
      assign(assigns,
        w: min(bytes * 100 / @max_block, 100),
        share: Format.percent(bytes, @max_block, 1)
      )

    ~H"""
    <li class="lane-next">
      <p class="eyebrow">Next block</p>
      <p class="lane-nt num"><%= Format.int(@mempool.count) %> tx · <%= Format.int(@mempool.bytes) %> B</p>
      <span class="lane-fill" aria-hidden="true"><i style={"--w:#{@w}"}></i></span>
      <p class="lane-nc num"><%= @share %> of 2 MB · ≈ 25 s</p>
    </li>
    """
  end

  defp next_block(assigns) do
    ~H"""
    <li class="lane-next">
      <p class="eyebrow">Next block</p>
      <p class="lane-nt">Not available</p>
    </li>
    """
  end

  defp lane_block(assigns) do
    %{block: b, tip: tip, fresh: fresh} = assigns
    n = tip - b["height"] + 1
    age = max(System.os_time(:second) - b["time"], 0)

    assigns =
      assign(assigns,
        n: n,
        age: age,
        kinds: for(k <- Kind.all(), (c = (b["kinds"] || %{})[k] || 0) > 0, do: {k, c}),
        new: is_integer(fresh) and b["height"] > fresh
      )

    ~H"""
    <li id={"lb-#{@block["height"]}"} class={["lane-blk", @n == 1 && "lane-tip", @new && "new"]}>
      <a href={"/blocks/#{@block["hash"]}"}>
        <span class="lane-h"><span class="num">#<%= Format.int(@block["height"]) %></span><%= if @n == 1 do %><span class="eyebrow">Tip</span><% end %></span>
        <span class="minibar" aria-hidden="true"><%= for {kind, c} <- @kinds do %><i class={BlockView.tile_class(kind)} style={"--w:#{c}"}></i><% end %></span>
        <span class="lane-t num"><%= Format.int(@block["tx_count"]) %> tx · <%= Format.int(@block["size"]) %> B</span>
        <span class="lane-m num"><time datetime={iso(@block["time"])} data-age={@age}><%= Format.age(@age) %></time><span class="sr"> ago</span><span class="lane-c"><.meter n={@n} /><%= @n %> of 100<span class="sr"> confirmations</span></span></span>
        <span class="sr"><%= kinds_text(@kinds) %></span>
      </a>
    </li>
    """
  end

  defp meter(assigns) do
    assigns = assign(assigns, on: min(div(assigns.n + 9, 10), 10))

    ~H"""
    <span class="meter" aria-hidden="true"><%= for i <- 1..10 do %><i class={i <= @on && "on"}></i><% end %></span>
    """
  end

  # "Coinbase only", "Coinbase, 1 fully shielded, 5 transparent"
  defp kinds_text([{:coinbase, 1}]), do: "Coinbase only"

  defp kinds_text(kinds) do
    Enum.map_join(kinds, ", ", fn
      {:coinbase, 1} -> "Coinbase"
      {kind, n} -> "#{n} #{String.downcase(Kind.label(kind))}"
    end)
  end

  # "… 78 more blocks inside the reorg window …", then Final up to #H.
  defp final_marker(assigns) do
    [%{"height" => tip} | _] = assigns.blocks
    final = max(tip - @reorg_window, 0)
    more = List.last(assigns.blocks)["height"] - final - 1
    assigns = assign(assigns, final: final, more: more)

    ~H"""
    <div class="lane-final">
      <span>
        <%= if @more > 0 do %><span class="lane-more">… <%= Format.int(@more) %> more <%= if @more == 1, do: "block", else: "blocks" %> inside the reorg window …</span><% end %>
        <span class="eyebrow">Final</span>
        <a class="num" href={"/blocks/#{@final}"}>up to #<%= Format.int(@final) %></a>
        <span class="lane-nc">past zebra’s 99-block reorg window</span>
      </span>
    </div>
    """
  end

  ## The paper

  defp privacy(assigns) do
    p = assigns.privacy

    assigns =
      if p do
        pools =
          Enum.sort_by(p.pools, fn {id, _} -> Enum.find_index(@pools, &(&1 == id)) || 99 end)

        zat = fn id -> Enum.find_value(pools, 0, fn {i, z} -> i == id && z end) end
        inside = for {id, z} <- pools, id in @shielded, do: {id, z}

        assign(assigns,
          pools: pools,
          inside: inside,
          transparent: zat.("transparent"),
          lockbox: zat.("lockbox")
        )
      else
        assigns
      end

    ~H"""
    <section class="sec" aria-labelledby="privacy-h">
      <div class="pv">
        <div class="pv-main">
          <h2 id="privacy-h" class="eyebrow">Privacy today</h2>
          <%= if @privacy do %>
          <p class="display-xl num"><%= @privacy.share %></p>
          <p class="standfirst num">of all <%= @unit %> is shielded: <%= whole(@privacy.shielded) %> of <%= whole(@privacy.supply) %> <%= @unit %>.</p>
          <p class="prov num">getblockchaininfo.valuePools<%= if @tip do %> · tip #<%= Format.int(@tip) %><% end %></p>
          <% else %>
          <p class="na">Not available</p>
          <% end %>
        </div>
        <div class="pv-side">
          <h3 class="eyebrow">Since NU6.3</h3>
          <%= if s = @since do %>
          <p class="figure num">Orchard <%= s.change %></p>
          <div class="nu63" role="img" aria-label={"Orchard pool: #{millions(s.then)} million #{@unit} #{if s.time, do: "on #{day(s.time)}, "}at NU6.3, and #{millions(s.now)} million #{@unit} today, #{Format.percent(s.now, s.then, 1)} of the earlier amount"}>
            <span class="nu63-l num"><%= if s.time, do: day(s.time), else: "NU6.3" %> · <%= millions(s.then) %>M</span><span class="nu63-b"><i class="p-orchard hatch" style="--w:100"></i></span>
            <span class="nu63-l num">Today · <%= millions(s.now) %>M</span><span class="nu63-b"><i class="p-orchard hatch" style={"--w:#{BlockView.pct(s.now, s.then)}"}></i></span>
          </div>
          <% else %>
          <p class="figure">Orchard</p>
          <p class="na">Not available</p>
          <% end %>
          <%= if @privacy && @privacy.ironwood_share do %><p class="takeaway num">Ironwood holds <%= @privacy.ironwood_share %> of shielded <%= @unit %>.</p><% end %>
        </div>
      </div>
      <%= if @privacy do %>
      <div class="supply">
        <h3 class="sr">Supply by pool</h3>
        <div class="cap-row"><p class="cap-l">Shielded</p><p class="prov num">chainSupply · valuePools<%= if @tip do %> at tip #<%= Format.int(@tip) %><% end %></p></div>
        <div class="pbar-bracket" aria-hidden="true"><i style={"--w:#{w(@privacy.shielded, @privacy)}"}></i><i style={"--w:#{w(@transparent, @privacy)}"}></i><i class="lb" style={"--w:#{w(@lockbox, @privacy)}"}></i></div>
        <div class="pbar" role="img" aria-label={"Supply by pool: " <> Enum.map_join(@pools, ", ", fn {id, z} -> "#{name(id)} #{Format.percent(z, @privacy.supply)}#{aside(id)}" end)}>
          <span class="pbar-g" style={"--w:#{w(@privacy.shielded, @privacy)}"}><%= for {id, z} <- @inside do %><span class={swatch(id)} style={"--w:#{w(z, @privacy)}"}></span><% end %></span>
          <span class="hollow" style={"--w:#{w(@transparent, @privacy)}"}><span>Transparent · <%= Format.percent(@transparent, @privacy.supply) %> · public</span></span>
          <span class="p-lockbox dots" style={"--w:#{w(@lockbox, @privacy)}"}></span>
        </div>
        <div class="ruler" aria-hidden="true"><%= for x <- [0, 25, 50, 75, 100] do %><span class="num" style={"--x:#{x}"}><%= x %>%</span><% end %></div>
        <%= if @privacy.shielded > 0 do %>
        <svg class="lens-link" viewBox="0 0 100 28" preserveAspectRatio="none" aria-hidden="true"><path d={"M.05 2V28M#{w(@privacy.shielded, @privacy)} 2 99.95 28"} vector-effect="non-scaling-stroke"></path></svg>
        <p class="lens-cap num">Inside the shielded <%= @privacy.share %> <.derived /></p>
        <div class="pbar lens" aria-hidden="true"><%= for {id, z} <- @inside do %><span class={swatch(id)} style={"--w:#{BlockView.pct(z, @privacy.shielded)}"}></span><% end %></div>
        <div class="lens-key num">
          <%= for {id, z} <- Enum.take(@inside, 1) do %><span><.sw id={id} /><%= name(id) %> <b><%= inside(z, @privacy.shielded) %></b></span><% end %>
          <span class="lens-rest"><%= for {id, z} <- Enum.drop(@inside, 1) do %><span><.sw id={id} /><%= name(id) %> <b><%= inside(z, @privacy.shielded) %></b></span><% end %></span>
        </div>
        <% end %>
        <ul class="pools" role="list">
          <%= for {id, z} <- @pools do %>
          <li>
            <p class="pool"><.sw id={id} /><%= name(id) %></p>
            <p class="num"><.zec zat={z} group={true} /><span class="unit"><%= @unit %></span></p>
            <p class="num"><%= Format.percent(z, @privacy.supply) %></p>
            <%= case pool_status(id) do %><% {tag, class} -> %><p class="pool-st"><span class={["tag", class]}><%= tag %></span></p><% nil -> %><% end %>
          </li>
          <% end %>
        </ul>
      </div>
      <% end %>
    </section>
    """
  end

  defp aside("orchard"), do: " spend-only"
  defp aside("sprout"), do: " frozen"
  defp aside("lockbox"), do: " not circulating"
  defp aside(_id), do: ""

  # A pool's share of the supply, for a style's data.
  defp w(zat, %{supply: supply}), do: BlockView.pct(zat, supply)

  # Inside the shielded value: 1 decimal, 2 under 1% (Sprout's 0.25%).
  defp inside(zat, shielded),
    do: Format.percent(zat, shielded, if(zat * 100 < shielded, do: 2, else: 1))

  defp name(id), do: String.capitalize(id)
  defp whole(zat), do: Format.int(div(zat + 50_000_000, 100_000_000))
  defp day(unix), do: unix |> DateTime.from_unix!() |> Calendar.strftime("%b %-d")

  # 377,213,432,000,000 zats is "3.77" (million ZEC).
  defp millions(zat) do
    h = div(zat + 500_000_000_000, 1_000_000_000_000)
    "#{div(h, 100)}." <> String.pad_leading("#{rem(h, 100)}", 2, "0")
  end

  defp mix(assigns) do
    m = assigns.mix
    kinds = for {kind, n} <- m.kinds, n > 0, do: {kind, n}

    assigns =
      assign(assigns,
        bar: for({kind, n} <- kinds, kind != :transparent, do: {kind, n}),
        transparent: m.total - m.shielded
      )

    ~H"""
    <section class="sec" aria-labelledby="mix-h">
      <div class="sh">
        <div><p class="eyebrow">Last <%= @mix.blocks %> <%= if @mix.blocks == 1, do: "block", else: "blocks" %></p><h2 id="mix-h"><%= if @mix.share do %><%= @mix.share %> of transactions touched a shielded pool<% else %>No transactions besides the coinbase<% end %></h2></div>
        <p class="prov num">getblock · <%= @mix.blocks %> <%= if @mix.blocks == 1, do: "block", else: "blocks" %> · <%= Format.int(@mix.total) %> non-coinbase (<%= Format.int(@mix.with_coinbase) %> with coinbase) · exact · as of <.clock unix={@as_of} /></p>
      </div>
      <%= if @mix.share do %>
      <div class="mix">
        <p class="cap-l num">Touched a shielded pool · <%= Format.int(@mix.shielded) %> <%= if @mix.shielded == 1, do: "tx", else: "txs" %> · <%= @mix.share %></p>
        <div class="pbar-bracket" aria-hidden="true"><i style={"--w:#{@mix.shielded}"}></i><i style={"--w:#{@transparent}"}></i></div>
        <div class="pbar mixbar" role="img" aria-label={"Last #{@mix.blocks} blocks, #{Format.int(@mix.total)} non-coinbase transactions: " <> Enum.map_join(@mix.kinds, ", ", fn {k, n} -> "#{String.downcase(Kind.label(k))} #{Format.int(n)} (#{Format.percent(n, @mix.total, 1)})" end)}>
          <%= if @bar != [] do %><span class="pbar-g" style={"--w:#{@mix.shielded}"}><%= for {kind, n} <- @bar do %><span class={BlockView.tile_class(kind)} style={"--w:#{n}"}></span><% end %></span><% end %>
          <%= if @transparent > 0 do %><span class="hollow" style={"--w:#{@transparent}"}><span>Transparent · <%= Format.percent(@transparent, @mix.total, 1) %></span></span><% end %>
        </div>
        <ul class="kinds-key" role="list">
          <%= for {kind, n} <- @mix.kinds do %>
          <li><.kind_glyph kind={kind} size={2} /><span><span class="kk-n"><%= Kind.label(kind) %></span><span class="kk-v num"><%= Format.int(n) %> · <%= Format.percent(n, @mix.total, 1) %></span></span></li>
          <% end %>
        </ul>
      </div>
      <% end %>
    </section>
    """
  end

  defp recent(assigns) do
    tip = assigns.tip
    rows = for tx <- assigns.latest, do: Map.put(tx, "n", tip - tx["height"] + 1)
    first_final = Enum.find_index(rows, &(&1["n"] >= 100))

    assigns =
      assign(assigns,
        rows: rows,
        # the dashed line under the last row inside the reorg window
        fin: if(first_final && first_final > 0, do: first_final - 1),
        final: tip - @reorg_window
      )

    ~H"""
    <section aria-labelledby="recent-h">
      <div class="sh">
        <div><p class="eyebrow">Latest</p><h2 id="recent-h">Recent transactions</h2></div>
        <p class="prov num">Examples by kind from the last <%= @blocks %> <%= if @blocks == 1, do: "block", else: "blocks" %> · getblock · as of <.clock unix={@as_of} /></p>
      </div>
      <%= if @rows == [] do %>
      <p class="na recent-na">No transactions besides the coinbase in these blocks.</p>
      <% else %>
      <div class="scroll-x recent-t">
        <table class="t">
          <caption class="sr">Recent transactions</caption>
          <thead><tr><th scope="col">Kind</th><th scope="col">Summary</th><th scope="col">Txid</th><th scope="col" class="r">Block</th><th scope="col">Status</th></tr></thead>
          <tbody>
            <%= for {tx, i} <- Enum.with_index(@rows) do %>
            <% {main, more} = lines(tx["summary"], tx["kind"]) %>
            <tr class={i == @fin && "fin"}>
              <td><div class="kind-cell"><.kind_stamp kind={tx["kind"]} /><%= if tx["kind"] == :transparent do %><span class="stamp stamp-struck">Shielded<span class="sr"> (not shielded)</span></span><% end %></div></td>
              <td><div><.zec_sentence parts={main} unit={@unit} /></div><%= if more do %><div class="small"><%= more %></div><% end %></td>
              <th scope="row"><a class="mono" href={"/transactions/#{tx["txid"]}"}><%= Format.short_hash(tx["txid"]) %></a></th>
              <td class="r"><a class="num" href={"/blocks/#{tx["height"]}"}>#<%= Format.int(tx["height"]) %></a></td>
              <td><.status_stamp status={if tx["n"] >= 100, do: :final, else: {:confirmed, tx["n"]}} /></td>
            </tr>
            <% end %>
          </tbody>
        </table>
      </div>
      <%= if @fin do %>
      <p class="small fin-note"><svg width="24" height="8" viewBox="0 0 24 8" aria-hidden="true"><path d="M0 4h24"></path></svg> Finality line: rows above it are inside zebra’s 99-block reorg window; final at ≤ #<%= Format.int(@final) %>.</p>
      <% end %>
      <% end %>
    </section>
    """
  end

  # The board's two lines: the sentence, then its last clause muted ("The
  # recipient stays private."); a transparent row adds its one fix.
  defp lines(parts, kind) do
    {main, more} =
      with text when is_binary(text) <- List.last(parts),
           [_ | _] = matches <- :binary.matches(text, ". ") do
        {at, _} = List.last(matches)

        {List.replace_at(parts, -1, binary_part(text, 0, at)),
         binary_part(text, at + 2, byte_size(text) - at - 2)}
      else
        _ -> {parts, nil}
      end

    if kind == :transparent,
      do: {main, Enum.join([more, "Next time, receive to a shielded or unified address."], " ")},
      else: {main, more}
  end

  defp issue(assigns) do
    ~H"""
    <section class="issue" aria-labelledby="issue-h">
      <div class="issue-main">
        <div class="cap-row"><h2 id="issue-h" class="eyebrow">New coins per block</h2><%= if @coins do %><p class="prov num">getblocksubsidy · at tip #<%= Format.int(@coins.height) %></p><% end %></div>
        <%= if c = @coins do %>
        <p class="fig-v num"><.zec zat={c.total} /><span class="fig-u"><%= @unit %> issued with every block</span></p>
        <div class="split-bar" role="img" aria-label={"Block subsidy at the tip: " <> Enum.map_join(c.rows, ", ", &"#{&1.name} #{Format.zec_plain(&1.zat)} #{@unit} (#{Format.percent(&1.zat, c.total, 0)})")}>
          <%= for row <- c.rows do %><span class={BlockView.row_mark(row)} style={"--w:#{BlockView.pct(row.zat, c.total)}"}></span><% end %>
        </div>
        <ul class="split-key" role="list">
          <%= for row <- c.rows do %>
          <li><span class="pool"><span class={["sw", BlockView.row_mark(row)]} aria-hidden="true"></span><%= row.name %></span><span class="num"><.zec zat={row.zat} /><span class="unit"><%= @unit %></span> · <%= Format.percent(row.zat, c.total, 0) %></span></li>
          <% end %>
        </ul>
        <% else %>
        <p class="na">Not available</p>
        <% end %>
      </div>
      <div class="issue-side">
        <p class="eyebrow">Next halving</p>
        <%= if @halving && @head do %>
        <% {height, _after, _now} = @halving %>
        <p class="fig-v num"><span class="z">#</span><%= Format.int(height) %></p>
        <p class="fig-c halv-c">≈ <%= Upgrades.month_phrase(Upgrades.estimate(height, @head.height, @head.time)) %> <span class="tag tag-derived plain">≈ 25 s/block</span></p>
        <% else %>
        <p class="na">Not available</p>
        <% end %>
      </div>
    </section>
    """
  end

  defp glance(assigns) do
    ~H"""
    <section class="front-side" aria-labelledby="glance-h">
      <.section_head eyebrow="Network" id="glance-h" title="At a glance" prov="own zebra node" />
      <div class="eq glance">
        <.figure label="Hashrate" caption="networksolps · Equihash solutions per second"><%= if @f.hashrate do %><% {v, u} = solps(@f.hashrate) %><%= v %><span class="fig-u"><%= u %></span><% else %><span class="na">Not available</span><% end %></.figure>
        <.figure label="Difficulty" caption={if @tip, do: "At tip ##{Format.int(@tip)}"}><%= if is_number(@f.difficulty) do %><span class="num"><%= tenths(@f.difficulty) %></span><% else %><span class="na">Not available</span><% end %></.figure>
        <.figure label="Chain on disk" caption="size_on_disk · own zebra node"><%= if is_integer(@f.size_on_disk) do %><% [v, u] = String.split(Format.gb(@f.size_on_disk)) %><span class="num"><%= v %></span><span class="fig-u"><%= u %></span><% else %><span class="na">Not available</span><% end %></.figure>
        <.figure label={if @f.interval, do: "Block interval (last #{@f.mix.blocks} blocks)", else: "Block interval"} caption="Target 25 s"><%= if i = @f.interval do %><span class="num"><%= one(i.mean) %></span><span class="fig-u">s mean</span><span class="num fig-2"><%= one(i.median) %></span><span class="fig-u">s median</span><% else %><span class="na">Not available</span><% end %></.figure>
        <.figure label="Next upgrade" caption={upgrade_caption(@f.next_upgrade)}><%= if u = @f.next_upgrade do %><span class="fig-tag"><%= u.name %><%= unless u.height do %><span class="tag tag-planned">Height TBD</span><% end %></span><% else %><span class="na">Not available</span><% end %></.figure>
      </div>
    </section>
    """
  end

  defp upgrade_caption(nil), do: nil

  defp upgrade_caption(%{name: name, height: h}) do
    [h && "At ##{Format.int(h)}", name == "NU8" && "Closes Sapling deposits (ZIP 219, draft)"]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  # Equihash solutions per second, scaled: 36,935,868,762 is {"36.94", "Gsol/s"}.
  defp solps(s) do
    {d, unit} =
      Enum.find(
        [{1.0e12, "Tsol/s"}, {1.0e9, "Gsol/s"}, {1.0e6, "Msol/s"}, {1.0e3, "ksol/s"}],
        {1, "sol/s"},
        fn {d, _} -> s >= d end
      )

    {:erlang.float_to_binary(s / d, decimals: 2), unit}
  end

  defp tenths(d) do
    t = round(d * 10)
    "#{Format.int(div(t, 10))}.#{rem(t, 10)}"
  end

  defp one(x), do: :erlang.float_to_binary(x / 1, decimals: 1)

  defp clock(assigns) do
    ~H"""
    <time datetime={iso(@unix)} data-clock><%= Format.clock(@unix) %></time>
    """
  end

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()
end
