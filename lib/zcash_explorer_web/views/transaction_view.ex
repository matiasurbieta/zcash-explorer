defmodule ZcashExplorerWeb.TransactionView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.{Kind, Summary}
  alias ZcashExplorerWeb.{CacheControl, Flow, SearchController}

  # zebra can reorg the last 99 blocks: a transaction is final at 100
  # confirmations. Every "≈" counts NU7's 25 s target spacing.
  @final 100
  @spacing 25
  # Addresses the Public panel names before "+N more"; the table lists all.
  @listed 3

  # Legacy pages (raw mempool, address, payment disclosure) still print floats.
  def format_zec(value) when value == nil do
    ""
  end

  def format_zec(value) when value != nil do
    zcash_network = Application.get_env(:zcash_explorer, Zcashex)[:zcash_network]
    currency = if zcash_network == "mainnet", do: "ZEC", else: "TAZ"
    float_value = (value + 0.0) |> :erlang.float_to_binary([:compact, {:decimals, 10}])
    float_value <> " " <> currency
  end

  def orchard_actions(tx) do
    case tx do
      %{orchard: %{actions: actions}} when is_list(actions) -> length(actions)
      _ -> 0
    end
  end

  def ironwood_actions(tx) do
    case tx do
      %{ironwood: %{actions: actions}} when is_list(actions) -> length(actions)
      _ -> 0
    end
  end

  @doc """
  Where `tx` stands: `:final`, `{:confirmed, n, final_at, wait}`, `:pending`
  (in the mempool) or `:replaced`: zebra found it only in a block a reorg took
  off the best chain, and answers height -1 (with 0 confirmations).
  """
  def status(tx) do
    n = tx["confirmations"]

    cond do
      CacheControl.final?(n) ->
        :final

      is_integer(n) and n > 0 ->
        {:confirmed, n, tx["height"] + @final - 1, wait((@final - n) * @spacing)}

      tx["height"] == -1 ->
        :replaced

      true ->
        :pending
    end
  end

  # The wait for the blocks left, to the nearest minute: 81 blocks at 25 s are
  # 33.75 min, so ≈ 34 min (Format.age, which ages count up with, cuts down).
  # At most 99 blocks are left, under an hour.
  defp wait(s) when s < 60, do: "#{s} s"
  defp wait(s), do: "#{div(s + 30, 60)} min"

  @doc "`status/1` as `Components.status_stamp/1` takes it."
  def stamp({:confirmed, n, _final_at, _wait}), do: {:confirmed, n}
  def stamp(status), do: status

  @doc "The height of the best-chain block holding `tx`, or nil."
  def mined_height(%{"height" => h, "confirmations" => n})
      when is_integer(h) and h >= 0 and is_integer(n) and n > 0,
      do: h

  def mined_height(_tx), do: nil

  @doc "The expiry height a pending transaction is dropped after; nil when it has none."
  def expiry(%{"expiryheight" => h}) when is_integer(h) and h > 0, do: h
  def expiry(_tx), do: nil

  @doc """
  The transparent senders and recipients as `{label, addresses, more}`:
  the first #{@listed} without repeats, and how many others there are. An
  input whose address could not be resolved is nil.
  """
  def parties(tx) do
    senders =
      if Kind.of(tx) == :coinbase, do: [], else: for(i <- tx["vin"] || [], do: i["address"])

    recipients = for out <- tx["vout"] || [], a = address(out), do: a

    for {noun, list} <- [{"Sender", senders}, {"Recipient", recipients}],
        list = Enum.uniq(list),
        list != [],
        do:
          {if(length(list) == 1, do: noun, else: noun <> "s"), Enum.take(list, @listed),
           length(list) - @listed}
  end

  @doc "The public amount the lead names, or nil for a kind that has none."
  def amount(tx, kind) when kind in [:deshielding, :transparent],
    do: Enum.sum(for out <- tx["vout"] || [], do: out["valueZat"])

  def amount(tx, kind) when kind in [:shielding, :migration],
    do: Enum.sum(for {_pool, zat} <- pool_changes(tx), zat > 0, do: zat)

  def amount(tx, :coinbase), do: Reward.coinbase(tx)
  def amount(_tx, _kind), do: nil

  @doc "Each shielded pool `tx` touched, with the zats that entered it (negative: left it)."
  def pool_changes(tx), do: for(pool <- Kind.pools(tx), do: {pool, Kind.change(tx, pool)})

  @doc """
  What the Hidden by design panel names, by kind (spec 4.3). A transparent
  transaction hides nothing, and neither does a coinbase: ZIP 213 lets anyone
  read its shielded outputs. A shielding transaction's senders are its
  transparent inputs; its recipient is what stays hidden.
  """
  def hidden(kind) when kind in [:coinbase, :transparent], do: []
  def hidden(:shielding), do: ["Recipient(s)" | hidden_rest()]
  def hidden(_kind), do: ["Sender(s)" | hidden_rest()]

  defp hidden_rest, do: ["Notes spent", "Memo", "Amounts inside the pool"]

  @doc "The key row's reading of the kind glyph: what goes in, what comes out."
  def glyph_key(:coinbase), do: "new coins in → public out"
  def glyph_key(:fully), do: "shielded in → shielded out"
  def glyph_key(:migration), do: "one pool in → another pool out"
  def glyph_key(:shielding), do: "public in → shielded out"
  def glyph_key(:deshielding), do: "shielded in → public out"
  def glyph_key(:mixed), do: "public and shielded on both sides"
  def glyph_key(:transparent), do: "public in → public out"

  @doc "A pool's status tag, as the Key gives it."
  def pool_tag("ironwood"), do: "Active since NU6.3"
  def pool_tag("sapling"), do: "Active"
  def pool_tag("orchard"), do: "Spend-only since NU6.3"
  def pool_tag("sprout"), do: "Frozen since NU7"
  def pool_tag(_id), do: nil

  @doc ~S|A pool's parts in `tx`, counted: "169 actions", "2 spends and 2 outputs".|
  def parts(tx, "sprout"), do: count(tx["vjoinsplit"], "JoinSplit")

  def parts(tx, "sapling"),
    do: count(tx["vShieldedSpend"], "spend") <> " and " <> count(tx["vShieldedOutput"], "output")

  def parts(tx, pool), do: count(get_in(tx, [pool, "actions"]), "action")

  defp count(list, noun) do
    n = length(list || [])
    "#{Format.int(n)} #{noun}#{if n != 1, do: "s"}"
  end

  @doc "Which bundle the shielded part sits in, and the upgrade that added it."
  def bundle(tx) do
    case Kind.pools(tx) do
      [] -> nil
      [pool] -> "the shielded part sits in the #{bundle_name(pool)}"
      pools -> "the shielded parts sit in the " <> Enum.map_join(pools, " and ", &bundle_name/1)
    end
  end

  defp bundle_name("ironwood"), do: "Ironwood bundle (NU6.3)"
  defp bundle_name("orchard"), do: "Orchard bundle (NU5)"
  defp bundle_name("sapling"), do: "Sapling spends and outputs (Sapling)"
  defp bundle_name("sprout"), do: "Sprout JoinSplits"

  @doc ~S|The flow's provenance: "getrawtransaction · vout + Ironwood valueBalance · widths to scale".|
  def flow_source(tx) do
    used =
      [
        if(Kind.of(tx) != :coinbase and tx["vin"] not in [nil, []], do: "vin"),
        if(tx["vout"] not in [nil, []], do: "vout")
        | for(pool <- Kind.pools(tx), do: String.capitalize(pool) <> " valueBalance")
      ]
      |> Enum.reject(&is_nil/1)

    Enum.join(["getrawtransaction", Enum.join(used, " + "), "widths to scale"], " · ")
  end

  @doc """
  Advanced's rows as `{field, :mono | :num | :hash, value}`, named as zebra's
  JSON names them: the shielded parts by pool, the anchors, the proofs' size
  and the binding signatures.
  """
  def technical(tx) do
    bundles =
      for pool <- ~w(orchard ironwood),
          b = tx[pool],
          is_map(b),
          b["actions"] not in [nil, []],
          do: {pool, b}

    parts = [
      {"vjoinsplit", tx["vjoinsplit"]},
      {"vShieldedSpend", tx["vShieldedSpend"]},
      {"vShieldedOutput", tx["vShieldedOutput"]},
      {"orchard.actions", get_in(tx, ["orchard", "actions"])},
      {"ironwood.actions", get_in(tx, ["ironwood", "actions"])}
    ]

    proofs =
      for %{"proof" => p} when is_binary(p) <-
            (tx["vjoinsplit"] || []) ++
              (tx["vShieldedSpend"] || []) ++
              (tx["vShieldedOutput"] || []) ++ Enum.map(bundles, &elem(&1, 1)),
          do: div(byte_size(p), 2)

    sigs =
      for {field, s} <- [
            {"bindingSig", tx["bindingSig"]}
            | for({p, b} <- bundles, do: {p <> ".bindingSig", b["bindingSig"]})
          ],
          is_binary(s),
          do: {field, s}

    Enum.concat([
      [
        {"versiongroupid", :mono, tx["versiongroupid"]},
        {"locktime", :num, tx["locktime"] && Format.int(tx["locktime"])},
        {"expiryheight", :num, tx["expiryheight"] && Format.int(tx["expiryheight"])}
      ],
      for(
        {field, list} <- parts,
        list not in [nil, []],
        do: {field, :num, Format.int(length(list))}
      ),
      for(
        {pool, %{"anchor" => a}} when is_binary(a) <- bundles,
        do: {pool <> ".anchor", :hash, a}
      ),
      if(proofs != [],
        do: [{"proofs", :num, Format.int(Enum.sum(proofs)) <> " B"}],
        else: []
      ),
      for({field, s} <- sigs, do: {field, :hash, s})
    ])
    |> Enum.reject(&is_nil(elem(&1, 2)))
  end

  @doc ~S|Advanced's summary line: "versiongroupid · expiryheight · proofs · binding signature".|
  def advanced_summary(rows) do
    fields = Enum.map(rows, &elem(&1, 0))

    Enum.join(
      ["versiongroupid", "expiryheight"] ++
        if("proofs" in fields, do: ["proofs"], else: []) ++
        if(Enum.any?(fields, &String.ends_with?(&1, "bindingSig")),
          do: ["binding signature"],
          else: []
        ),
      " · "
    )
  end

  @doc "The call that fetches the same answer from a node of your own."
  def reproduce(txid, network) do
    ~s(curl --json '{"method":"getrawtransaction","params":["#{txid}",1],"jsonrpc":"2.0","id":1}' ) <>
      "http://127.0.0.1:#{port(network)}"
  end

  defp port("mainnet"), do: 8232
  defp port(_testnet), do: 18_232

  @doc ~S|A count of blocks: "1 block", "34 blocks".|
  def blocks(1), do: "1 block"
  def blocks(n), do: "#{Format.int(n)} blocks"

  @doc ~S|The legend's name for the transparent boxes drawn: "output", "inputs and outputs".|
  def io_words(g) do
    count = fn nodes -> Enum.count(nodes, &(&1.kind in [:address, :more])) end

    case {count.(g.from), count.(g.to)} do
      {0, 0} -> nil
      {i, 0} -> if i == 1, do: "input", else: "inputs"
      {0, o} -> if o == 1, do: "output", else: "outputs"
      _both -> "inputs and outputs"
    end
  end

  @doc "What an empty column of the wide drawing says under its box."
  def empty_caption(:from, _kind), do: "The value came from inside the pool"
  def empty_caption(:to, :shielding), do: "The value went into the pool"
  def empty_caption(:to, _kind), do: "The value stayed inside the pool"

  @doc "The notes under the phone's drawing."
  def tall_notes(gt, unit) do
    Enum.reject(
      [
        if(gt.from == [], do: "No transparent inputs."),
        if(gt.strands != [],
          do: "Strand width to scale: 48 px = #{Format.zec_short(gt.peak)} #{unit}."
        ),
        "No line joins an input to an output."
      ],
      &is_nil/1
    )
  end

  @doc "The flow drawing's text alternative: what each column holds, in order."
  def flow_label(tx, g, unit) do
    inputs =
      case g.from do
        [] -> "No transparent inputs."
        nodes -> "In: " <> Enum.map_join(nodes, "; ", &spoken(&1, unit)) <> "."
      end

    middle =
      Enum.map_join(g.mid, " ", fn
        %{kind: :tx} ->
          "The transaction itself; everything in it is public."

        box ->
          "The #{String.capitalize(box.id)} pool, whose #{parts(tx, box.id)} and inner amounts are hidden, " <>
            net(box, unit) <> "."
      end)

    outputs =
      case g.to do
        [] -> "No transparent outputs."
        nodes -> "Out: " <> Enum.map_join(nodes, "; ", &spoken(&1, unit)) <> "."
      end

    Enum.join(["Flow of this transaction.", inputs, middle, outputs], " ")
  end

  defp spoken(%{kind: :fee} = n, unit), do: "the fee, " <> amount_text(n.value, unit)

  defp spoken(%{label: nil} = n, unit),
    do: "an input not resolved, " <> amount_text(n.value, unit)

  defp spoken(n, unit), do: "#{n.label}, " <> amount_text(n.value, unit)

  defp net(%{value: nil}, _unit), do: "with no net public change"
  defp net(%{dir: :out, value: v}, unit), do: "sent out a net #{amount_text(v, unit)}"
  defp net(%{dir: :in, value: v}, unit), do: "took in a net #{amount_text(v, unit)}"

  defp amount_text(zat, unit) when is_integer(zat), do: "#{Format.zec_plain(zat)} #{unit}"
  defp amount_text(_zat, _unit), do: "amount not available"

  @doc "The network's coin: ZEC, or TAZ on a test network, as everywhere else in the explorer."
  def unit("mainnet"), do: "ZEC"
  def unit(_testnet), do: "TAZ"

  @doc """
  The text a miner wrote into a coinbase (6.6, self-declared): its script's
  pushes after the height (BIP 34) that read as text, joined by a space; nil
  when there is none. Nothing checks it.
  """
  def coinbase_text(%{"vin" => [%{"coinbase" => hex} | _]}) when is_binary(hex) do
    with {:ok, script} <- Base.decode16(hex, case: :mixed),
         [_height | pushes] <- pushes(script, []),
         [_ | _] = texts <-
           for(
             push <- pushes,
             String.valid?(push),
             text = String.trim(push),
             text != "" and String.printable?(text),
             do: text
           ) do
      Enum.join(texts, " ")
    else
      _none -> nil
    end
  end

  def coinbase_text(_tx), do: nil

  # A script's data pushes, in order, up to the first byte that pushes nothing.
  defp pushes(<<n, data::binary-size(n), rest::binary>>, acc) when n in 1..75,
    do: pushes(rest, [data | acc])

  defp pushes(<<0x4C, n, data::binary-size(n), rest::binary>>, acc),
    do: pushes(rest, [data | acc])

  defp pushes(_rest, acc), do: Enum.reverse(acc)

  defp address(out), do: List.first(get_in(out, ["scriptPubKey", "addresses"]) || [])

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  # A block height as the boards print it: "#3,674,455" with the sign muted.
  defp height(assigns) do
    ~H|<span class="z">#</span><%= Format.int(@h) %>|
  end

  # Summary.parts/2 with each amount's trailing zeros muted.
  defp sentence(assigns) do
    ~H"""
    <%= for part <- @parts do %><%= case part do %><% {:zec, zat} -> %><span class="num"><.zec zat={zat} /></span><% text -> %><%= text %><% end %><% end %>
    """
  end

  # A transparent address links to its page; a script type or an input that
  # could not be resolved does not. `short` cuts it in the middle.
  defp party(assigns) do
    assigns = Phoenix.LiveView.assign_new(assigns, :short, fn -> false end)

    ~H"""
    <%= cond do %><% is_nil(@label) -> %>Not available<% SearchController.classify(@label) == :transparent -> %><a class="mono" href={"/address/#{@label}"} title={if @short, do: @label}><%= if @short, do: Format.short(@label), else: @label %></a><% true -> %><%= @label %><% end %>
    """
  end

  # A flow row's name in "Show as table".
  defp row_name(%{row: %{kind: :pool}} = assigns) do
    ~H"""
    <span class="pool"><.sw id={@row.id} /><%= @row.label %>, net valueBalance</span>
    """
  end

  defp row_name(%{row: %{kind: :coinbase}} = assigns) do
    ~H"""
    <span class="pool"><span class="sw coin" aria-hidden="true"></span>Coinbase: new coins and fees</span>
    """
  end

  defp row_name(%{row: %{kind: :fee}} = assigns), do: ~H"Fee <.derived />"

  defp row_name(%{row: %{n: n}} = assigns) when is_integer(n),
    do: ~H|<.party label={@row.label} /> <span class="z">transparent output <%= @row.n %></span>|

  defp row_name(assigns), do: ~H"<.party label={@row.label} />"

  # A row's amount; a pool with no net change gave or took nothing.
  defp row_zec(%{row: %{value: zat}} = assigns) when is_integer(zat),
    do: ~H"<.zec zat={@row.value} />"

  defp row_zec(%{row: %{kind: :pool}} = assigns), do: ~H"<.zec zat={0} />"
  defp row_zec(assigns), do: ~H"Not available"

  # Amounts inside the SVGs: the trailing zeros and the unit muted.
  defp svg_zec(%{zat: zat} = assigns) when is_integer(zat) do
    {significant, zeros} = Format.zec(zat)
    assigns = Phoenix.LiveView.assign(assigns, significant: significant, zeros: zeros)
    ~H|<%= @significant %><tspan class="fl-m"><%= @zeros %> <%= @unit %></tspan>|
  end

  defp svg_zec(assigns), do: ~H|<tspan class="fl-m">Not available</tspan>|

  # An address in the drawings: linked when it is a transparent address.
  defp svg_party(assigns) do
    ~H"""
    <%= cond do %><% is_nil(@n.label) -> %><text class="fl-mono fl-m" x={@x} y={@y}>Not available</text><% SearchController.classify(@n.label) == :transparent -> %><a href={"/address/#{@n.label}"}><text class="fl-mono fl-a" x={@x} y={@y}><%= Format.short(@n.label) %></text></a><% true -> %><text class="fl-mono" x={@x} y={@y}><%= Format.short(@n.label) %></text><% end %>
    """
  end

  # The wide drawing's nodes, as the board draws them.
  defp flow_node(%{n: %{kind: :fee}} = assigns) do
    ~H"""
    <rect class="fl-feebox" x={@n.x + 0.5} y={@n.y + 0.5} width={@n.w - 1} height={@n.h - 1}></rect>
    <text class="fl-b" x={@n.x + 20} y={@n.y + 24}>Fee</text>
    <rect class="fl-tagbox" x={@n.x + 54.5} y={@n.y + 11.5} width="68" height="17" rx="2"></rect>
    <text class="fl-tag" x={@n.x + 61} y={@n.y + 24}>derived</text>
    <%= if @split do %><text class="fl-s" x={@n.x + 134} y={@n.y + 24}>→ 40% miner · 60% removed</text><% end %>
    <text class="fl-b num" x={@n.x + 20} y={@n.y + 50}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  defp flow_node(%{n: %{kind: :coinbase}} = assigns) do
    ~H"""
    <rect class="fl-coin" x={@n.x + 0.5} y={@n.y + 0.5} width={@n.w - 1} height={@n.h - 1}></rect>
    <text class="fl-b fl-on" x={@n.x + 20} y={@n.y + 29}>Coinbase · new coins and fees</text>
    <text class="fl-v fl-on num" x={@n.x + 20} y={@n.y + 57}><%= Format.zec_plain(@n.value) %> <%= @unit %></text>
    """
  end

  defp flow_node(%{n: %{kind: :more}} = assigns) do
    ~H"""
    <rect class="fl-more" x={@n.x + 0.75} y={@n.y + 0.75} width={@n.w - 1.5} height={@n.h - 1.5}></rect>
    <text class="fl-b" x={@n.x + 20} y={@n.y + 29}><%= @n.label %></text>
    <text class="fl-v num" x={@n.x + 20} y={@n.y + 57}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  defp flow_node(assigns) do
    ~H"""
    <rect class="fl-node" x={@n.x + 0.75} y={@n.y + 0.75} width={@n.w - 1.5} height={@n.h - 1.5}></rect>
    <.svg_party n={@n} x={@n.x + 20} y={@n.y + 29} />
    <%= if @n[:n] do %><text class="fl-m fl-r" x={@n.x + @n.w - 20} y={@n.y + 29}>vout <%= @n.n %></text><% end %>
    <text class="fl-v num" x={@n.x + 20} y={@n.y + 57}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  # The middle column: a hatched pool box with its label plate and its net
  # value balance under it, or the transaction's own open box.
  defp flow_mid(%{n: %{kind: :tx}} = assigns) do
    ~H"""
    <rect class="fl-txbox" x={@n.x + 0.75} y={@n.y + 0.75} width={@n.w - 1.5} height={@n.h - 1.5}></rect>
    <text class="fl-b fl-c" x={@n.x + 160} y={@n.cy - 4}>Transaction</text>
    <text class="fl-m fl-c" x={@n.x + 160} y={@n.cy + 16}>everything here is public</text>
    """
  end

  defp flow_mid(assigns) do
    ~H"""
    <rect class={@n.class} x={@n.x} y={@n.y} width={@n.w} height={@n.h}></rect>
    <rect class="fl-hatch" x={@n.x} y={@n.y} width={@n.w} height={@n.h}></rect>
    <rect class="fl-plate" x={@n.x + 40} y={@n.cy - 32} width="240" height="64"></rect>
    <text class="fl-b fl-c" x={@n.x + 160} y={@n.cy - 4}><%= String.capitalize(@n.id) %></text>
    <text class="fl-m fl-c" x={@n.x + 160} y={@n.cy + 16}><%= parts(@tx, @n.id) %> · amounts hidden</text>
    <text class="fl-m" x={@n.x} y={@n.y + @n.h + 26}><%= case @n do %><% %{value: nil} -> %>Net public valueBalance: no change<% %{dir: :out} -> %>Net public valueBalance, out of the pool<% %{dir: :in} -> %>Net public valueBalance, into the pool<% end %></text>
    <%= if @n.value do %><text class="fl-b num" x={@n.x} y={@n.y + @n.h + 48}><.svg_zec zat={@n.value} unit={@unit} /></text><% end %>
    """
  end

  # The phone's drawing: boxes 266 wide, amounts under the address.
  defp tall_node(%{n: %{kind: :coinbase}} = assigns) do
    ~H"""
    <rect class="fl-coin" x={@n.x + 0.5} y={@n.y + 0.5} width={@n.w - 1} height={@n.h - 1}></rect>
    <text class="fl-b fl-on" x="16" y={@n.y + 28}>Coinbase · new coins</text>
    <text class="fl-v fl-on num" x="16" y={@n.y + 55}><%= Format.zec_plain(@n.value) %> <%= @unit %></text>
    """
  end

  defp tall_node(assigns) do
    ~H"""
    <rect class={if @n.kind == :more, do: "fl-more", else: "fl-node"} x={@n.x + 0.75} y={@n.y + 0.75} width={@n.w - 1.5} height={@n.h - 1.5}></rect>
    <%= if @n.kind == :more do %><text class="fl-b" x="16" y={@n.y + 28}><%= @n.label %></text><% else %><.svg_party n={@n} x={16} y={@n.y + 28} /><% end %>
    <%= if @n[:n] do %><text class="fl-m fl-r" x={@n.w - 16} y={@n.y + 28}>vout <%= @n.n %></text><% end %>
    <text class="fl-v num" x="16" y={@n.y + 55}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  defp copy_icons(assigns) do
    ~H"""
    <svg class="ic i-copy" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><rect x="5" y="5" width="9" height="9" rx="1.5"></rect><path d="M3 11V3a1 1 0 0 1 1-1h7"></path></svg><svg class="ic i-check" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8.5l3 3L13 4.5"></path></svg>
    """
  end

  defp chevron(assigns) do
    ~H"""
    <svg class="ic" width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M4 6l4 4 4-4"></path></svg>
    """
  end

  # 6.16: the (i) toggletip, shown on hover and while the button has focus.
  defp tip(assigns) do
    ~H"""
    <span class="tt"><button type="button" class="tip" aria-label={"About #{@about}"} aria-describedby={@id}>i</button><span class="tt-box" role="tooltip" id={@id}><%= render_slot(@inner_block) %></span></span>
    """
  end
end
