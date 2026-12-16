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
            <span class="si"><%= Format.int(@strip.peers) %> <%= if @strip.peers == 1, do: "peer", else: "peers" %></span>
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

  @doc "6.5: a pool's swatch and name, and its status tag when given (12 px after it, centred)."
  def pool(assigns) do
    assigns = assign_new(assigns, :tag, fn -> nil end)

    ~H"""
    <%= if @tag do %><span class="pool-tag"><span class="pool"><.sw id={@id} /><%= @name %></span> <span class="tag"><%= @tag %></span></span><% else %><span class="pool"><.sw id={@id} /><%= @name %></span><% end %>
    """
  end

  @doc "A pool's mark classes: its fill and, for Orchard, Sprout and Lockbox, its pattern."
  def swatch("orchard"), do: "p-orchard hatch"
  def swatch("sprout"), do: "p-sprout dots"
  def swatch("lockbox"), do: "p-lockbox dots"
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

  # A planned change gets the dashed tag, as every v2 board draws Sapling's.
  @key_pools [
    {"ironwood", "Ironwood", "Active since NU6.3", nil},
    {"sapling", "Sapling", "Deposits close in NU8", "tag-planned"},
    {"orchard", "Orchard", "Spend-only since NU6.3", nil},
    {"sprout", "Sprout", "Frozen since NU7", nil},
    {"transparent", "Transparent", "Public", nil},
    {"lockbox", "Lockbox", "Not circulating", nil}
  ]
  @key_kinds [
    coinbase: "New issuance; recipients and amounts are public",
    fully: "Only the fee and the pools touched",
    migration: "The amount crossing between pools; not the owner",
    shielding: "Transparent inputs; not the shielded recipient",
    deshielding: "The amount leaving and the transparent recipient; not the sender",
    mixed: "Its transparent parts; the shielded parts stay hidden",
    transparent: "Everything: addresses and amounts"
  ]
  @key_marks [
    {"seal hatch", "Seal bar", "Hidden by design. Never printed as 0 or estimated"},
    {"hatch p-orchard", "Hatch on a pool", "Spend-only"},
    {"dots p-lockbox", "Dots", "Not circulating or frozen"},
    {"hollow", "Open outline", "Public"},
    {"coin", "Gold", "New coins and the present"}
  ]
  @key_lines [
    {"ln", "Solid", "Observed and final"},
    {"ln dashed", "Dashed",
     "Provisional: mempool, the reorg window, the next block, TBD, planned"},
    {"ln dotted", "Dotted",
     "Derived by this explorer: fees, logical actions, shares, ≈ estimates"}
  ]

  @doc ~S|A pool's status tag and its class, as the Key gives it: `{"Spend-only since NU6.3", nil}`; nil for an id zebra added.|
  def pool_status(id) do
    case List.keyfind(@key_pools, id, 0) do
      {_id, _name, tag, class} -> {tag, class}
      nil -> nil
    end
  end

  @doc "6.19: the Key, the marks and lines every page uses, in four groups."
  def key(assigns) do
    assigns =
      assign(assigns, pools: @key_pools, kinds: @key_kinds, marks: @key_marks, lines: @key_lines)

    ~H"""
    <div class="key">
      <div>
        <h3 class="eyebrow">Pools</h3>
        <ul>
          <%= for {id, name, tag, class} <- @pools do %>
          <li><span class={["mk", swatch(id)]} aria-hidden="true"></span><span><span class="key-n"><%= name %></span><span class={["tag", class]}><%= tag %></span></span></li>
          <% end %>
        </ul>
      </div>
      <div>
        <h3 class="eyebrow">Transaction kinds</h3>
        <ul>
          <%= for {kind, reveals} <- @kinds do %>
          <li><.kind_glyph kind={kind} size={2} /><span><span class="key-n"><%= Kind.label(kind) %></span><span class="key-d"><%= reveals %></span></span></li>
          <% end %>
        </ul>
      </div>
      <div class="marks">
        <h3 class="eyebrow">Marks</h3>
        <ul>
          <%= for {mark, name, means} <- @marks do %>
          <li><span class={["mk", mark]} aria-hidden="true"></span><span><span class="key-n"><%= name %></span><span class="key-d"><%= means %></span></span></li>
          <% end %>
        </ul>
      </div>
      <div class="marks">
        <h3 class="eyebrow">Lines</h3>
        <ul>
          <%= for {line, name, means} <- @lines do %>
          <li><span class={line} aria-hidden="true"></span><span><span class="key-n"><%= name %></span><span class="key-d"><%= means %></span></span></li>
          <% end %>
        </ul>
        <p class="small key-st">The same grammar on status stamps</p>
        <p class="key-stamps"><.status_stamp status={:pending} /><.status_stamp status={{:confirmed, 66}} /><.status_stamp status={:final} /></p>
      </div>
    </div>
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
