defmodule ZcashExplorerWeb.Components do
  @moduledoc """
  Function components shared by layouts and pages, drawn to the v2 design
  system (section numbers are its). LiveView 0.17: plain `~H`, no attr/slot
  declarations, `<%= if %>` and `<%= for %>`, plain `<a>`.
  """
  use Phoenix.Component

  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind

  @doc """
  The status strip (5.1). `strip` is `ZcashExplorerWeb.Strip.current/0`. With
  nil it is an empty shell that app.js fills from GET /strip, so a cached page
  never carries a tip, a count or an age. The strip holds both the figures and
  the "node may be behind" warning; the `stale` class shows one of them, so
  app.js can flip it without knowing the copy. The warning is not a live
  region: its age ticks, and app.js announces the change to stale once
  instead. "Live" and its dot are always here and show only under a header
  marked `data-live` (LiveView pages) while the LiveView is connected, so one
  cached fragment serves every page.

  The row's height must not depend on its contents: the shell reserves it
  before the fetch, and a page that moved when the strip arrived would jump.
  So the figures come in two groups that never wrap: one line from 1280 px,
  the groups on two lines below that (as the 768 boards draw them), and
  under 600 px MobileTx's mini strip, the first group's tip and final height.
  The warning keeps the same lines, the provenance on the second.

  With `live={true}` it is a LiveView's own strip (Home), which it pushes: a
  band of its own, marked `data-live`, that app.js never fetches, and a
  landmark of its own, since it sits outside the header. A strip with
  figures needs `live` either way.
  """
  def strip(%{strip: nil, live: true} = assigns) do
    ~H"""
    <div class="strip band" data-live></div>
    """
  end

  def strip(%{strip: nil} = assigns) do
    ~H"""
    <div class="strip" data-strip-src="/strip"></div>
    """
  end

  def strip(assigns) do
    ~H"""
    <div class={["strip", @live && "band", @strip.stale && "stale"]} data-strip-src={unless @live, do: "/strip"} data-live={@live} role={@live && "region"} aria-label={@live && "Network status"}>
      <div class="wrap strip-row num">
        <i class="live-dot st-dot" aria-hidden="true"></i>
        <span class="st-a">
          <span class="st-tip">Tip <a href={"/blocks/#{@strip.tip}"}>#<%= Format.int(@strip.tip) %></a> · <.age strip={@strip} /><span class="ago"> ago</span> <span class="z">(target 25 s)</span></span>
          <span class="si st-final"><svg class="dash" viewBox="0 0 14 8" aria-hidden="true"><path d="M0 4h14"></path></svg> Final up to <a href={"/blocks/#{@strip.final}"}>#<%= Format.int(@strip.final) %></a></span>
          <%= if @strip.mempool do %>
            <span class="si">Mempool <a href="/mempool"><%= Format.int(@strip.mempool.count) %> tx</a><%= if @strip.mempool.count > 0 do %> · <%= Format.kb(@strip.mempool.bytes) %><% end %></span>
          <% end %>
        </span>
        <span class="st-b">
          <%= if @strip.shielded do %>
            <span class="si">Shielded <b><%= @strip.shielded %></b></span>
          <% end %>
          <%= if @strip.peers do %>
            <span class="si st-peers"><%= Format.int(@strip.peers) %> <%= if @strip.peers == 1, do: "peer", else: "peers" %></span>
          <% end %>
          <span class="st-end"><i class="live-dot" aria-hidden="true"></i><span class="live">Live</span> <span>own zebra node · as of <.as_of strip={@strip} /></span></span>
        </span>
      </div>
      <div class="wrap strip-row strip-warn">
        <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2 14.5 13.5h-13z"></path><path d="M8 6.5v3M8 11.5h.01"></path></svg><span class="st-w">The node may be behind: last block <.age strip={@strip} /> ago<span class="st-w2"> (target 25 s). Figures may be out of date.</span></span>
        <span class="st-end"><i class="st-sq" aria-hidden="true"></i><span>Stale · own zebra node · as of <.as_of strip={@strip} /></span></span>
      </div>
    </div>
    """
  end

  defp as_of(assigns) do
    ~H"""
    <time datetime={iso(@strip.as_of)} data-clock><%= Format.clock(@strip.as_of) %></time>
    """
  end

  # data-age is the age the server saw; app.js counts on from it, so a device
  # with a wrong clock still shows the right age.
  defp age(assigns) do
    ~H"""
    <time datetime={@strip.time} data-age={@strip.age}><%= Format.age(@strip.age) %></time>
    """
  end

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  @doc """
  `zat` as ZEC with 8 decimals, the trailing zeros muted. The caller adds the
  unit. `group` puts thousands separators in the whole part (Home's pools).
  """
  def zec(assigns) do
    {significant, zeros} = Format.zec(assigns.zat)

    significant =
      if assigns[:group],
        do: String.replace(significant, ~r/\d(?=(\d{3})+\.)/, "\\0,"),
        else: significant

    assigns = assign(assigns, significant: significant, zeros: zeros)

    ~H"""
    <%= @significant %><%= if @zeros != "" do %><span class="z"><%= @zeros %></span><% end %>
    """
  end

  @doc """
  `Transactions.Summary.parts/3` with each amount's trailing zeros muted.
  With `unit` ("ZEC"), the unit right after an amount is set small and muted,
  as Home's table draws it; the transaction page keeps it full size.
  """
  def zec_sentence(assigns) do
    assigns = assign(assigns, parts: small_unit(assigns.parts, assigns[:unit]))

    ~H"""
    <%= for part <- @parts do %><%= case part do %><% {:zec, zat} -> %><span class="num"><.zec zat={zat} /></span><% {:unit, unit} -> %><span class="unit"><%= unit %></span><% text -> %><%= text %><% end %><% end %>
    """
  end

  defp small_unit(parts, nil), do: parts

  defp small_unit([{:zec, _} = amount, text | parts], unit) when is_binary(text) do
    case String.split(text, " " <> unit, parts: 2) do
      ["", rest] -> [amount, {:unit, unit}, rest | small_unit(parts, unit)]
      _ -> [amount | small_unit([text | parts], unit)]
    end
  end

  defp small_unit([part | parts], unit), do: [part | small_unit(parts, unit)]
  defp small_unit([], _unit), do: []

  @doc """
  6.1: the section rule, an eyebrow, the sentence heading (an h2 with `id`,
  for the section's aria-labelledby) and, at the right, the provenance line.
  """
  def section_head(assigns) do
    assigns = assign_new(assigns, :prov, fn -> nil end)

    ~H"""
    <div class="sh">
      <div><p class="eyebrow"><%= @eyebrow %></p><h2 id={@id}><%= @title %></h2></div>
      <%= if @prov do %><p class="prov num"><%= @prov %></p><% end %>
    </div>
    """
  end

  # 6.4: each kind's input and output cell, sealed to open.
  @cells %{
    coinbase: {:diamond, :open},
    fully: {"k-fully", "k-fully"},
    migration: {"p-orchard", "p-ironwood"},
    shielding: {:open, "k-shielding"},
    deshielding: {"k-deshielding", :open},
    mixed: {:half, :half},
    transparent: {:open, :open}
  }

  @doc "6.4: the kind stamp, the turnstile glyph and the kind's name."
  def kind_stamp(assigns) do
    ~H"""
    <span class="stamp"><.kind_glyph kind={@kind} /><%= Kind.label(@kind) %></span>
    """
  end

  @doc "The turnstile glyph: 18×12 in stamps, `size={2}` (36×24) in legends."
  def kind_glyph(assigns) do
    {left, right} = Map.fetch!(@cells, assigns.kind)
    assigns = assigns |> assign_new(:size, fn -> 1 end) |> assign(left: left, right: right)

    ~H"""
    <svg class="glyph" width={18 * @size} height={12 * @size} viewBox="0 0 18 12" aria-hidden="true"><.cell fill={@left} x={0} /><.cell fill={@right} x={10} /></svg>
    """
  end

  defp cell(%{fill: :diamond} = assigns) do
    ~H"""
    <path class="k-coinbase" d="M4 2.5 7 6 4 9.5 1 6Z"></path>
    """
  end

  defp cell(%{fill: :half} = assigns) do
    ~H"""
    <rect class="o" x={@x + 0.5} y=".5" width="7" height="11" rx="1"></rect><rect class="k-mixed hf" x={@x + 1} y="1" width="3" height="10"></rect>
    """
  end

  defp cell(%{fill: :open} = assigns) do
    ~H"""
    <rect class="o" x={@x + 0.5} y=".5" width="7" height="11" rx="1"></rect>
    """
  end

  defp cell(assigns) do
    ~H"""
    <rect class={@fill} x={@x + 0.5} y=".5" width="7" height="11" rx="1"></rect>
    """
  end

  @doc """
  6.3: the status stamp. `status` is `:pending` (with an optional `expiry`
  height), `{:confirmed, n}` (n of 100, with the 10-cell meter: ceil(n/10)
  cells), `:final` or `:replaced`.
  """
  def status_stamp(%{status: :final} = assigns) do
    ~H"""
    <span class="stamp stamp-final"><svg viewBox="0 0 12 12" aria-hidden="true"><path d="M2 6.5l2.5 2.5L10 3.5"></path></svg>Final</span>
    """
  end

  def status_stamp(%{status: {:confirmed, n}} = assigns) do
    assigns = assign(assigns, n: n, on: div(n + 9, 10))

    ~H"""
    <span class="stamp stamp-confirmed"><span class="meter" aria-hidden="true"><%= for i <- 1..10 do %><%= if i <= @on do %><i class="on"></i><% else %><i></i><% end %><% end %></span>Confirmed <%= @n %> of 100</span>
    """
  end

  def status_stamp(%{status: :pending} = assigns) do
    assigns = assign_new(assigns, :expiry, fn -> nil end)

    ~H"""
    <span class="stamp stamp-pending"><span class="ring" aria-hidden="true"></span>Pending<%= if @expiry do %><span class="aux">· expires #<%= Format.int(@expiry) %></span><% end %></span>
    """
  end

  def status_stamp(%{status: :replaced} = assigns) do
    ~H"""
    <span class="stamp stamp-warn">Replaced by reorg</span>
    """
  end

  @doc "6.5: a pool's swatch (12 px, with its mark: hatch, dots or open) alone."
  def sw(assigns) do
    ~H"""
    <span class={["sw", swatch(@id)]} aria-hidden="true"></span>
    """
  end

  # The valuePools ids spec 4.2 names, and NU8's lockbox (ZIP 1018).
  # post-quantum: a unified address's PQ receiver (ZIP 273), a transparent one.
  @pools ~w(ironwood sapling orchard sprout transparent post-quantum lockbox fdldf)

  @doc ~S|A pool's name: spec 4.2's for the ids it names, NU8's lockbox's, else zebra's raw id, never a guess.|
  def pool_name("fdldf"), do: "Future Dev and Legal Defense Fund"
  def pool_name(id) when id in @pools, do: String.capitalize(id)
  def pool_name(id), do: id

  @doc "`{id, zat}` pools in display order (spec 4.2, NU8's lockbox after the Lockbox); an id zebra adds later comes last."
  def sort_pools(pools),
    do: Enum.sort_by(pools, fn {id, _} -> Enum.find_index(@pools, &(&1 == id)) || 99 end)

  @doc """
  6.5: a pool's swatch and name, a raw id in mono, and its status tag when
  given (12 px after it, centred).
  """
  def pool(assigns) do
    assigns = assign(assigns, tag: assigns[:tag], raw: assigns.id not in @pools)

    ~H"""
    <%= if @tag do %><span class="pool-tag"><.pool id={@id} /> <span class="tag"><%= @tag %></span></span><% else %><span class="pool"><.sw id={@id} /><%= if @raw do %><span class="mono"><%= @id %></span><% else %><%= pool_name(@id) %><% end %></span><% end %>
    """
  end

  @doc "A pool's mark classes: its fill and, for Orchard, Sprout and the lockboxes, its pattern."
  def swatch("orchard"), do: "p-orchard hatch"
  def swatch("sprout"), do: "p-sprout dots"
  def swatch("lockbox"), do: "p-lockbox dots"
  def swatch("fdldf"), do: "p-fdldf dots"
  def swatch("post-quantum"), do: "p-transparent"
  def swatch(id), do: "p-#{id}"

  @doc "A block height as the boards print it outside headings: \"#3,674,455\" with the sign muted."
  def height(assigns) do
    ~H|<span class="z">#</span><%= Format.int(@h) %>|
  end

  @doc "6.2: the copy icon and, for 1.2 s after a copy, the check (app.js swaps them)."
  def copy_icons(assigns) do
    ~H"""
    <svg class="ic i-copy" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><rect x="5" y="5" width="9" height="9" rx="1.5"></rect><path d="M3 11V3a1 1 0 0 1 1-1h7"></path></svg><svg class="ic i-check" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8.5l3 3L13 4.5"></path></svg>
    """
  end

  @doc "A download link's arrow."
  def download_icon(assigns) do
    ~H"""
    <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2v8M4.5 7 8 10.5 11.5 7M3 13.5h10"></path></svg>
    """
  end

  @doc "The chevron of a disclosure (`summary.dd`); it turns when the details open."
  def chevron(assigns) do
    ~H"""
    <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M4 6l4 4 4-4"></path></svg>
    """
  end

  @doc """
  6.12 for `Home.mix/1`: the kinds that touched a shielded pool under one
  bracket, transparent open beside them. `span` names the blocks counted
  ("Last 3,456 blocks (24 h)"), for the bar's accessible name.
  """
  def kinds_bar(assigns) do
    m = assigns.mix

    assigns =
      assign(assigns,
        bar: for({kind, n} <- m.kinds, n > 0, kind != :transparent, do: {kind, n}),
        transparent: m.total - m.shielded
      )

    ~H"""
    <p class="cap-l">Touched a shielded pool</p>
    <div class="pbar-bracket" aria-hidden="true"><i style={"--w:#{@mix.shielded}"}></i><i style={"--w:#{@transparent}"}></i></div>
    <div class="pbar mixbar" role="img" aria-label={"#{@span}, #{Format.int(@mix.total)} non-coinbase transactions: " <> Enum.map_join(@mix.kinds, ", ", fn {k, n} -> "#{String.downcase(Kind.label(k))} #{Format.int(n)} (#{Format.percent(n, @mix.total, 1)})" end)}>
      <%= if @bar != [] do %><span class="pbar-g" style={"--w:#{@mix.shielded}"}><%= for {kind, n} <- @bar do %><span class={ZcashExplorerWeb.BlockView.tile_class(kind)} style={"--w:#{n}"}></span><% end %></span><% end %>
      <%= if @transparent > 0 do %><span class="hollow" style={"--w:#{@transparent}"}><span>Transparent</span></span><% end %>
    </div>
    """
  end

  @doc ~S|6.6: computed by this explorer. `text` names an estimate's basis: "≈ 25 s/block".|
  def derived(assigns) do
    assigns = assign_new(assigns, :text, fn -> "derived" end)

    ~H"""
    <span class="tag tag-derived"><%= @text %></span>
    """
  end

  @doc "6.11: a hidden value, printed as a fixed-width hatched seal."
  def seal(assigns) do
    ~H"""
    <span class="seal hatch"><span class="sr">Hidden by design</span></span>
    """
  end

  @doc """
  The QR code of `text`, inline as Pages2 draws it: one path along each run
  of dark modules, on white with a 4-module quiet zone. Each module is a
  whole number of pixels (about 196 px in all), so it stays sharp. `label`
  is its accessible name.
  """
  def qr(assigns) do
    %EQRCode.Matrix{matrix: rows} = EQRCode.encode(assigns.text)
    n = tuple_size(rows) + 8

    path =
      for {row, y} <- rows |> Tuple.to_list() |> Enum.with_index(),
          [{1, x} | _] = run <-
            row |> Tuple.to_list() |> Enum.with_index() |> Enum.chunk_by(&elem(&1, 0)),
          into: "",
          do: "M#{x} #{y}.5h#{length(run)}"

    assigns = assign(assigns, n: n, px: n * max(div(196, n), 2), path: path)

    ~H"""
    <svg class="qr" width={@px} height={@px} viewBox={"-4 -4 #{@n} #{@n}"} role="img" aria-label={@label} shape-rendering="crispEdges"><rect x="-4" y="-4" width={@n} height={@n}></rect><path d={@path}></path></svg>
    """
  end

  @doc """
  6.7: a figure block: the label, the value (the inner block) and a caption.
  `variant` is nil (a static serif figure), `:live` (a value that ticks, in
  sans) or `:kpi` (Display). `heading` makes the label the section's h2.
  """
  def figure(assigns) do
    assigns =
      assigns
      |> assign_new(:variant, fn -> nil end)
      |> assign_new(:caption, fn -> nil end)
      |> assign_new(:heading, fn -> nil end)

    ~H"""
    <div class="fig">
      <%= if @heading do %><h2 class="eyebrow" id={@heading}><%= @label %></h2><% else %><p class="eyebrow"><%= @label %></p><% end %>
      <p class={["fig-v", @variant == :live && "live-value", @variant == :kpi && "kpi"]}><%= render_slot(@inner_block) %></p>
      <%= if @caption do %><p class="fig-c"><%= @caption %></p><% end %>
    </div>
    """
  end

  # The Key (6.19) lives on its marks, as tooltips (key_tip/1): each mark's
  # words are here once. A planned change gets the dashed tag, as every v2
  # board draws Sapling's.
  @key_pools [
    {"ironwood", "Active since NU6.3", nil},
    {"sapling", "Deposits close in NU8", "tag-planned"},
    {"orchard", "Spend-only since NU6.3", nil},
    {"sprout", "Frozen since NU7", nil},
    {"transparent", "Public", nil},
    {"lockbox", "Not circulating", nil},
    {"fdldf", "Not circulating", nil}
  ]
  # What each kind reveals (spec 4.3), in plain words.
  @key_kinds [
    coinbase: "the new coins: who gets them and how much.",
    fully: "only the fee and the pools touched.",
    migration: "the amount crossing between pools; not the owner.",
    shielding: "the public senders and the amount; not the recipient.",
    deshielding: "the amount and the public recipient; not the sender.",
    mixed: "its public parts; the shielded parts stay hidden.",
    transparent: "everything: addresses and amounts."
  ]

  @doc ~S|A pool's status tag and its class, as the Key gives it: `{"Spend-only since NU6.3", nil}`; nil for an id zebra added.|
  def pool_status(id) do
    case List.keyfind(@key_pools, id, 0) do
      {_id, tag, class} -> {tag, class}
      nil -> nil
    end
  end

  @doc """
  The status tag a page prints, given NU8's status (`Upgrades.nu8/1`):
  Sapling's "Deposits close in NU8" only while NU8 is pending. Once NU8 is
  active, or its status unknown, zebra can't say whether ZIP 219 shipped, so
  Sapling has no tag.
  """
  def pool_status("sapling", nu8) when nu8 not in [:scheduled, :not_scheduled], do: nil
  def pool_status(id, _nu8), do: pool_status(id)

  @doc "A kind's Key text for key_tip/1: what it reveals."
  def kind_key(kind), do: {"Reveals", Keyword.fetch!(@key_kinds, kind)}

  @doc "A pool's Key text for key_tip/1: its status tag, and what a lockbox is for. Only for the pools the Key names."
  def pool_key("lockbox"),
    do: {"Not circulating:", "set aside by the protocol to fund future development."}

  def pool_key("fdldf"), do: {"Not circulating:", "set aside by the protocol under ZIP 1018."}

  def pool_key(id), do: {elem(pool_status(id), 0), nil}

  @doc "A status stamp's Key text for key_tip/1, in plain words."
  def status_key(:pending),
    do: {"Not in a block yet:", "it waits in this node's mempool to be mined."}

  def status_key({:confirmed, _n}),
    do:
      {"In a block,",
       "but the network can still replace recent blocks. After 100 confirmations it can't."}

  def status_key(:final), do: {"Final:", "it can no longer be undone."}

  def status_key(:replaced),
    do: {"Not confirmed:", "the block that held it was replaced by another one."}

  @doc "The DERIVED tag's Key text for key_tip/1."
  def derived_key, do: {"Worked out by this explorer", "from the node's data."}

  @doc ~S|The "≈ 25 s/block" tag's Key text for key_tip/1.|
  def estimate_key, do: {"Estimated", "from the 25-second target time between blocks."}

  @doc """
  6.16 on a mark: wraps the mark (the inner block) so its Key text (`key`,
  `{lead, rest}` from kind_key/1, pool_key/1, status_key/1 or derived_key/0)
  shows on hover, keyboard focus and tap, and reaches screen readers once,
  as the mark's description: the box itself is aria-hidden. `id` is unique on
  the page. The wrapper is the focus stop, so it never goes inside a link
  or a control. The box hangs under the mark from a static wrapper, so no
  table or scroll box clips it; app.js keeps it inside the viewport.
  """
  def key_tip(assigns) do
    ~H"""
    <span class="tt mt" tabindex="0" aria-describedby={@id}><%= render_slot(@inner_block) %><span class="tt-box" id={@id} role="tooltip" aria-hidden="true"><b><%= elem(@key, 0) %></b><%= if rest = elem(@key, 1) do %> <span class="l"><%= rest %></span><% end %></span></span>
    """
  end

  @doc "Pages2's search form under an error page's lead. `value` keeps what was typed."
  def search_again(assigns) do
    assigns = assign_new(assigns, :value, fn -> nil end)

    ~H"""
    <form class="nf-search" role="search" aria-label="Search again" action="/search">
      <div class="nf-q">
        <label class="sr" for={@id}>Search by block height, transaction id or address</label>
        <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><circle cx="7" cy="7" r="5"></circle><path d="M11 11l3.5 3.5"></path></svg>
        <input id={@id} name="q" type="search" autocomplete="off" spellcheck="false" placeholder="Height, txid or address" value={@value}>
      </div>
      <button type="submit" class="btn btn-secondary">Search</button>
    </form>
    """
  end

  @doc "The ← Home link that closes an error page."
  def home_link(assigns) do
    ~H"""
    <a class="btn btn-ghost" href="/"><svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M13 8H3M7 4 3 8l4 4"></path></svg>Home</a>
    """
  end
end
