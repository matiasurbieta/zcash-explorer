defmodule ZcashExplorerWeb.TransactionView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.{Fee, Kind, Summary}
  alias ZcashExplorerWeb.{CacheControl, Flow, SearchController}

  # zebra can reorg the last 99 blocks: a transaction is final at 100
  # confirmations. Every "≈" counts the mean spacing of the last 3,456
  # blocks when `Blocks.Stats` holds them, else NU7's 25 s target.
  @final 100
  @spacing 25
  # Rows each side of the From → To list shows before the rest fold.
  @io_shown 5
  @doc """
  Where `tx` stands: `:final`, `{:confirmed, n, final_at, wait}`, `:pending`
  (in the mempool) or `:replaced`: zebra found it only in a block a reorg took
  off the best chain, and answers height -1 (with 0 confirmations). `wait`
  names its basis: "34 min at 25 s per block", or "34 min at 25.2 s per block
  (24 h mean)" with `day`, the store's last 3,456 blocks.
  """
  def status(tx, day \\ ZcashExplorer.Blocks.Stats.day()) do
    n = tx["confirmations"]

    cond do
      CacheControl.final?(n) ->
        :final

      is_integer(n) and n > 0 ->
        {:confirmed, n, tx["height"] + @final - 1, wait(@final - n, day)}

      tx["height"] == -1 ->
        :replaced

      true ->
        :pending
    end
  end

  # The wait for the blocks left, to the nearest minute: 81 blocks at 25 s are
  # 33.75 min, so ≈ 34 min (Format.age, which ages count up with, cuts down).
  # At most 99 blocks are left, under an hour.
  defp wait(blocks, %{interval: %{mean: mean}}),
    do: "#{wait(round(blocks * mean))} at #{Format.secs(mean)} s per block (24 h mean)"

  defp wait(blocks, _no_day), do: "#{wait(blocks * @spacing)} at #{@spacing} s per block"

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

  @doc "The public amount the lead names, or nil for a kind that has none."
  def amount(tx, kind) when kind in [:deshielding, :transparent],
    do: Enum.sum(for out <- Kind.outputs(tx), do: out["valueZat"])

  def amount(tx, kind) when kind in [:shielding, :migration],
    do: Enum.sum(for {_pool, zat} <- pool_changes(tx), zat > 0, do: zat)

  def amount(tx, :coinbase), do: Reward.coinbase(tx)
  def amount(_tx, _kind), do: nil

  @doc "Each shielded pool `tx` touched, with the zats that entered it (negative: left it)."
  def pool_changes(tx), do: for(pool <- Kind.pools(tx), do: {pool, Kind.change(tx, pool)})

  @doc """
  What the Hidden by design panel names, by kind (spec 4.3). A transparent
  transaction hides nothing, and neither does a coinbase: ZIP 213 lets anyone
  read its shielded outputs. The From → To list marks a hidden sender or
  recipient on its pool's row, so the panel names only the rest.
  """
  def hidden(kind) when kind in [:coinbase, :transparent], do: []
  def hidden(_kind), do: ["Notes spent", "Memo", "Amounts inside the pool"]

  @doc """
  The From → To list: `Flow.sides/2`'s rows without the fee (the Fee card
  beside the list has it). When no value left the pools to a public output,
  the To side lists each pool touched as `kind: :hidden`: the recipient and
  amount stayed inside it. A pool on the From side is `:hidden` too when its
  net change is nothing or, with nothing public out, only the fee: its
  amount there would read as a sum sent.
  """
  def io(tx, {from, to}) do
    to = Enum.reject(to, &(&1.kind == :fee))

    from =
      for row <- from,
          do: if(row.kind == :pool and (to == [] or is_nil(row.value)), do: hide(row), else: row)

    hidden = for pool <- Kind.pools(tx), do: %{kind: :hidden, id: pool, value: nil}
    {from, if(to == [], do: hidden, else: to)}
  end

  defp hide(row), do: %{row | kind: :hidden, value: nil}

  @doc ~S|A pool's parts in `tx`, counted: "169 actions", "2 spends and 2 outputs".|
  def parts(tx, "sprout"), do: count(tx["vjoinsplit"], "JoinSplit")

  def parts(tx, "sapling"),
    do: count(tx["vShieldedSpend"], "spend") <> " and " <> count(tx["vShieldedOutput"], "output")

  def parts(tx, pool), do: count(get_in(tx, [pool, "actions"]), "action")

  defp count(list, noun) do
    n = length(list || [])
    "#{Format.int(n)} #{noun}#{if n != 1, do: "s"}"
  end

  @doc """
  Whom a coinbase's transparent outputs pay, `%{vout n => name}`: a funding
  stream's address is that stream's, any other output the miner's. Empty for
  any other transaction, or without the block's reward.
  """
  def payees(%{"vout" => outs} = tx, %{rows: rows}) do
    if Kind.of(tx) == :coinbase do
      streams = for %{to: :stream, address: a, name: name} <- rows, into: %{}, do: {a, name}
      for out <- outs, into: %{}, do: {out["n"], Map.get(streams, address(out), "Miner")}
    else
      %{}
    end
  end

  def payees(_tx, _reward), do: %{}

  @doc ~S|The flow's provenance: "getrawtransaction · vout + Ironwood valueBalance".|
  def flow_source(tx) do
    used =
      [
        if(Kind.of(tx) != :coinbase and tx["vin"] not in [nil, []], do: "vin"),
        if(tx["pqvin"] not in [nil, []], do: "pqvin"),
        if(tx["vout"] not in [nil, []], do: "vout"),
        if(tx["pqvout"] not in [nil, []], do: "pqvout")
        | for(pool <- Kind.pools(tx), do: String.capitalize(pool) <> " valueBalance")
      ]
      |> Enum.reject(&is_nil/1)

    Enum.join(["getrawtransaction", Enum.join(used, " + ")], " · ")
  end

  @doc """
  Advanced's rows as `{field, :mono | :num | :hash, value}`, named as zebra's
  JSON names them: the anchors, the proofs' size and the binding signatures.
  The expiry height and each pool's parts are shown elsewhere on the page.
  """
  def technical(tx) do
    bundles =
      for pool <- ~w(orchard ironwood),
          b = tx[pool],
          is_map(b),
          b["actions"] not in [nil, []],
          do: {pool, b}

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
        {"locktime", :num, tx["locktime"] && Format.int(tx["locktime"])}
      ],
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

  @doc ~S|Advanced's summary line: "versiongroupid · locktime · proofs · binding signature".|
  def advanced_summary(rows) do
    fields = Enum.map(rows, &elem(&1, 0))

    Enum.join(
      ["versiongroupid", "locktime"] ++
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
    count = fn nodes -> Enum.count(nodes, &(&1.kind in [:address, :pq, :more])) end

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
        )
      ],
      &is_nil/1
    )
  end

  @doc "The flow drawing's text alternative: what each column holds, in order, and whom a coinbase pays."
  def flow_label(tx, g, unit, payees \\ %{}) do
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
        nodes -> "Out: " <> Enum.map_join(nodes, "; ", &spoken(&1, unit, payees[&1[:n]])) <> "."
      end

    Enum.join(["Flow of this transaction.", inputs, middle, outputs], " ")
  end

  defp spoken(n, unit, nil), do: spoken(n, unit)
  defp spoken(n, unit, payee), do: "#{payee}, " <> spoken(n, unit)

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

  # A v7 coinbase (NU8) carries its height in a field of its own, and its
  # data is not a script: its readable runs of 4 bytes or more, as `strings`
  # prints them, once the miner's counters are cut out.
  def coinbase_text(%{"coinbase" => %{"coinbaseData" => hex}}) when is_binary(hex) do
    with {:ok, data} <- Base.decode16(hex, case: :mixed),
         data = cut_counters(data),
         [_ | _] = texts <-
           for(
             valid <- String.chunk(data, :valid),
             String.valid?(valid),
             run <- String.chunk(valid, :printable),
             text = String.trim(run),
             byte_size(text) >= 4 and String.printable?(text),
             do: text
           ) do
      Enum.join(texts, " ")
    else
      _none -> nil
    end
  end

  def coinbase_text(_tx), do: nil

  # A miner's counter: a length byte under 9 (tab, the first whitespace, is 9)
  # and that many bytes that are not text. Cut to a separator, so none of its
  # bytes sticks to the text after it ("🌸 04 70a5ed35 Foundry" read "5Foundry").
  defp cut_counters(<<n, data::binary-size(n), rest::binary>>) when n in 1..8 do
    if String.printable?(data),
      do: <<n, cut_counters(data <> rest)::binary>>,
      else: <<0, cut_counters(rest)::binary>>
  end

  defp cut_counters(<<byte, rest::binary>>), do: <<byte, cut_counters(rest)::binary>>
  defp cut_counters(<<>>), do: <<>>

  # A script's data pushes, in order, up to the first byte that pushes nothing.
  defp pushes(<<n, data::binary-size(n), rest::binary>>, acc) when n in 1..75,
    do: pushes(rest, [data | acc])

  defp pushes(<<0x4C, n, data::binary-size(n), rest::binary>>, acc),
    do: pushes(rest, [data | acc])

  defp pushes(_rest, acc), do: Enum.reverse(acc)

  defp address(out), do: List.first(get_in(out, ["scriptPubKey", "addresses"]) || [])

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  # A transparent address links to its page, in full (a payer checks it
  # whole), and wraps at its middle when it must; a script type or an input
  # that could not be resolved does not link.
  defp party(assigns) do
    ~H"""
    <%= cond do %><% is_nil(@label) -> %>Not available<% SearchController.classify(@label) == :transparent -> %><% {a, b} = String.split_at(@label, div(String.length(@label) + 1, 2)) %><a class="mono" href={"/address/#{@label}"}><%= a %><wbr/><%= b %></a><% true -> %><%= @label %><% end %>
    """
  end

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
    <%= cond do %><% is_nil(@n.label) -> %><text class="fl-mono fl-m" x={@x} y={@y}>Not available</text><% @n.kind in [:pq, :removed] -> %><text class="fl-b" x={@x} y={@y}><%= @n.label %></text><% SearchController.classify(@n.label) == :transparent -> %><a href={"/address/#{@n.label}"}><text class="fl-mono fl-a" x={@x} y={@y}><%= Format.short(@n.label) %></text></a><% true -> %><text class="fl-mono" x={@x} y={@y}><%= Format.short(@n.label) %></text><% end %>
    """
  end

  # The wide drawing's nodes, as the board draws them.
  defp flow_node(%{n: %{kind: :fee}} = assigns) do
    ~H"""
    <rect class="fl-feebox" x={@n.x + 0.5} y={@n.y + 0.5} width={@n.w - 1} height={@n.h - 1}></rect>
    <text class="fl-b" x={@n.x + 20} y={@n.y + 24}>Fee</text>
    <%= if @n.derived do %><rect class="fl-tagbox" x={@n.x + 54.5} y={@n.y + 11.5} width="68" height="17" rx="2"></rect>
    <text class="fl-tag" x={@n.x + 61} y={@n.y + 24}>derived</text><% end %>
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
    <.node_tag n={@n} payee={@payee} x={@n.x + @n.w - 20} y={@n.y + 29} />
    <text class="fl-v num" x={@n.x + 20} y={@n.y + 57}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  # The middle column: a hatched pool box with its label plate (the Public
  # panel gives its net value balance), or the transaction's own open box.
  defp flow_mid(%{n: %{kind: :tx}} = assigns) do
    ~H"""
    <rect class="fl-txbox" x={@n.x + 0.75} y={@n.y + 0.75} width={@n.w - 1.5} height={@n.h - 1.5}></rect>
    <text class="fl-b fl-c" x={@n.x + 160} y={@n.cy + 5}>Transaction</text>
    """
  end

  defp flow_mid(assigns) do
    ~H"""
    <rect class={@n.class} x={@n.x} y={@n.y} width={@n.w} height={@n.h}></rect>
    <rect class="fl-hatch" x={@n.x} y={@n.y} width={@n.w} height={@n.h}></rect>
    <rect class="fl-plate" x={@n.x + 40} y={@n.cy - 32} width="240" height="64"></rect>
    <text class="fl-b fl-c" x={@n.x + 160} y={@n.cy - 4}><%= String.capitalize(@n.id) %></text>
    <text class="fl-m fl-c" x={@n.x + 160} y={@n.cy + 16}><%= parts(@tx, @n.id) %></text>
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
    <.node_tag n={@n} payee={@payee} x={@n.w - 16} y={@n.y + 28} />
    <text class="fl-v num" x="16" y={@n.y + 55}><.svg_zec zat={@n.value} unit={@unit} /></text>
    """
  end

  # An output's tag at its box's right: whom a coinbase pays, else its index.
  defp node_tag(assigns) do
    ~H"""
    <%= cond do %><% @payee -> %><text class="fl-m fl-r" x={@x} y={@y}><%= @payee %></text><% @n[:n] -> %><text class="fl-m fl-r" x={@x} y={@y}>vout <%= @n.n %></text><% true -> %><% end %>
    """
  end

  # A side of the From → To list, as a 6.10 table: each row's name (an
  # address, a pool, the new coins), what is hidden about it, its amount.
  # Past 5 rows the rest fold under "Show n more", so a shielding
  # of 26 inputs still shows its To side on the first screen.
  defp io_table(assigns) do
    {shown, rest} = Enum.split(assigns.rows, @io_shown)
    assigns = Phoenix.LiveView.assign(assigns, shown: shown, rest: rest)

    ~H"""
    <div class="io-side">
      <table class="t io-t" aria-labelledby={@id}>
        <thead><tr><th scope="col" id={@id}><%= @title %></th><th scope="col" class="r"><%= @unit %></th></tr></thead>
        <tbody>
          <%= for row <- @shown do %><.io_row row={row} side={@side} payees={@payees} /><% end %>
          <%= if @rows == [] do %><tr><th scope="row" class="z">No outputs</th><td class="r"><br></td></tr><% end %>
        </tbody>
      </table>
      <%= if @rest != [] do %>
      <details class="io-rest">
        <summary class="dd">Show <%= length(@rest) %> more<.chevron /></summary>
        <table class="t io-t" aria-label={"#{@title}, continued"}>
          <tbody><%= for row <- @rest do %><.io_row row={row} side={@side} payees={@payees} /><% end %></tbody>
        </table>
      </details>
      <% end %>
    </div>
    """
  end

  defp io_row(assigns) do
    ~H"""
    <tr><th scope="row"><.io_name row={@row} /><.io_note row={@row} side={@side} payee={@payees[@row[:n]]} /></th><td class="r num"><.io_zec row={@row} /></td></tr>
    """
  end

  defp io_name(%{row: %{kind: kind}} = assigns) when kind in [:pool, :hidden],
    do: ~H|<.pool id={@row.id} />|

  defp io_name(%{row: %{kind: :coinbase}} = assigns),
    do:
      ~H|<span class="pool"><span class="sw coin" aria-hidden="true"></span>New coins and fees</span>|

  defp io_name(assigns), do: ~H|<.party label={@row.label} />|

  # The amount cell's seal says when the amount is hidden too.
  defp io_note(%{row: %{kind: kind}, side: :from} = assigns) when kind in [:pool, :hidden],
    do: ~H|<span class="sub">Sender hidden by design</span>|

  defp io_note(%{row: %{kind: kind}} = assigns) when kind in [:pool, :hidden],
    do: ~H|<span class="sub">Recipient hidden by design</span>|

  defp io_note(%{payee: payee} = assigns) when is_binary(payee),
    do: ~H|<span class="sub"><%= @payee %></span>|

  defp io_note(assigns), do: ~H""

  defp io_zec(%{row: %{kind: :hidden}} = assigns), do: ~H"<.seal />"

  defp io_zec(%{row: %{value: zat}} = assigns) when is_integer(zat),
    do: ~H"<.zec zat={@row.value} />"

  defp io_zec(assigns), do: ~H"Not available"

  # 6.16: the (i) toggletip, shown on hover and while the button has focus.
  defp tip(assigns) do
    ~H"""
    <span class="tt"><button type="button" class="tip" aria-label={"About #{@about}"} aria-describedby={@id}>i</button><span class="tt-box" role="tooltip" id={@id}><%= render_slot(@inner_block) %></span></span>
    """
  end
end
