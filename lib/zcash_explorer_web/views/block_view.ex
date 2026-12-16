defmodule ZcashExplorerWeb.BlockView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Blocks.{Facts, Reward}
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.{Kind, Summary}
  alias ZcashExplorerWeb.{Treemap, TransactionView}

  # The block page (the Block board while confirming, BlockFinal2 once
  # final). The helpers after it serve the block list and Home's warmer
  # until those pages move (Phases 6 and 9).

  # The kinds that touched a shielded pool: under the map's bracket.
  @shielded [:fully, :migration, :shielding, :deshielding, :mixed]

  @doc """
  Where the block stands: `:final`, `{:confirmed, n, final_at, wait}` or
  `:replaced` (off the best chain, confirmations -1), as for a transaction.
  """
  def status(block) do
    case TransactionView.status(block) do
      :pending -> :replaced
      status -> status
    end
  end

  @doc """
  The lead: the interval, then what the transactions touched. Strings and
  `{:h, height}`, whose sign the page mutes.
  """
  def lead(block, txs, prev) do
    [interval_sentence(block, prev), contents_sentence(block, txs)]
    |> Enum.reject(&is_nil/1)
    |> Enum.intersperse(" ")
    |> List.flatten()
  end

  @doc "The lead as plain text, for the description."
  def lead_text(block, txs, prev) do
    Enum.map_join(lead(block, txs, prev), fn
      {:h, h} -> "#" <> Format.int(h)
      text -> String.replace(text, " ", " ")
    end)
  end

  defp interval_sentence(block, prev) do
    case Facts.interval(block, prev) do
      nil ->
        nil

      s ->
        [mined(s, true), {:h, block["height"] - 1}, pace(s, Facts.target(block["height"])), "."]
    end
  end

  @doc ~S|"Mined 58 s after " (`lead` capitalizes it): the time line and the lead.|
  def mined(s, lead \\ false)
  def mined(s, lead) when s < 0, do: cap("timestamped #{span(-s)} before ", lead)
  def mined(0, lead), do: cap("mined in the same second as ", lead)
  def mined(s, lead), do: cap("mined #{span(s)} after ", lead)

  defp cap(text, true), do: String.capitalize(text)
  defp cap(text, false), do: text

  defp pace(s, t) when is_nil(t) or s <= 0, do: ""
  defp pace(s, t) when s > 2 * t, do: ", more than twice the target"
  defp pace(s, t) when s > t, do: ", over the #{t} s target"
  defp pace(s, t) when s == t, do: ", on the #{t} s target"
  defp pace(_s, t), do: ", under the #{t} s target"

  @doc "Seconds as the boards print an interval: `58 s`, `2 min 5 s`, `−3 s`."
  def span(s) when s < 0, do: "−" <> span(-s)
  def span(s) when s < 60, do: "#{s} s"
  def span(s) when rem(s, 60) == 0, do: "#{div(s, 60)} min"
  def span(s), do: "#{div(s, 60)} min #{rem(s, 60)} s"

  # While confirming the lead ends on the reorg window (the Block board),
  # otherwise on the kinds that touched a pool (BlockFinal2).
  defp contents_sentence(block, txs) do
    {clause, kinds} = contents(block, txs)

    case status(block) do
      {:confirmed, _n, _at, _wait} ->
        clause <> ", and the block is still inside zebra's 99-block reorg window."

      _final_or_replaced ->
        clause <> kinds <> "."
    end
  end

  defp contents(block, nil),
    do: {"It holds #{Format.int(length(block["tx"]))} transactions", ""}

  defp contents(_block, [_coinbase]), do: {"Its one transaction is the coinbase", ""}

  defp contents(_block, txs) do
    n = length(txs)
    touched = for {kind, c} <- Facts.kinds(txs), kind in @shielded, do: {kind, c}

    case Enum.sum(Enum.map(touched, &elem(&1, 1))) do
      0 when n == 2 -> {"Neither of its 2 transactions touched a shielded pool", ""}
      0 -> {"None of its #{n} transactions touched a shielded pool", ""}
      s -> {"#{s} of its #{n} transactions touched a shielded pool", ": " <> kinds_list(touched)}
    end
  end

  defp kinds_list(counts), do: and_list(for {kind, c} <- counts, do: "#{c} #{noun(kind, c)}")

  # "a", "a and b", "a, b and c"
  defp and_list(words) do
    case Enum.split(words, -1) do
      {[], [one]} -> one
      {rest, [last]} -> Enum.join(rest, ", ") <> " and " <> last
    end
  end

  defp noun(:migration, 1), do: "pool migration"
  defp noun(:migration, _), do: "pool migrations"
  defp noun(kind, _), do: String.downcase(Kind.label(kind))

  @doc "What's inside's heading: the commonest kind but the coinbase, and its share."
  def inside_title([_coinbase]), do: "Only the coinbase"

  def inside_title(txs) do
    n = length(txs)
    # max_by keeps the first of a tie, so spec 4.3's order breaks it.
    {kind, c} = txs |> Facts.kinds() |> Keyword.delete(:coinbase) |> Enum.max_by(&elem(&1, 1))

    cond do
      c == n - 1 -> "Every transaction but the coinbase was #{adjective(kind, false)}"
      c * 2 == n -> "Half the transactions were #{adjective(kind, true)}"
      c * 2 > n -> "Most transactions were #{adjective(kind, true)}"
      c == 1 -> "1 of #{n} transactions was #{adjective(kind, false)}"
      true -> "#{c} of #{n} transactions were #{adjective(kind, true)}"
    end
  end

  defp adjective(:transparent, _plural), do: "fully transparent"
  defp adjective(:migration, true), do: "pool migrations"
  defp adjective(:migration, false), do: "a pool migration"
  defp adjective(kind, _plural), do: String.downcase(Kind.label(kind))

  @doc "Reward's heading: the miner's share of the new coins."
  def reward_title(%{rows: [%{to: :miner, zat: miner} | _], subsidy: subsidy}) when subsidy > 0,
    do: "#{share(miner, subsidy)}% of the new coins went to the miner"

  def reward_title(_reward), do: "The block reward"

  @doc "`part` of `whole` as a whole percentage, rounded half up: 41,666,668 of 52,083,333 is 80."
  def share(part, whole) when whole > 0, do: div(part * 200 + whole, whole * 2)

  @doc "A share for a style's data: `part` of `whole` in percent, 2 decimals."
  def pct(part, whole) when whole > 0, do: pct(part * 100 / whole)
  def pct(_part, _whole), do: "0"
  def pct(x), do: :erlang.float_to_binary(x / 1, decimals: 2)

  @doc "Where the subsidy shares come from: ZIP 1015 with a lockbox (NU6), ZIP 214 before."
  def split_zip(%{rows: rows}) do
    cond do
      Enum.any?(rows, &(&1.to == :lockbox)) -> 1015
      Enum.any?(rows, &(&1.to == :stream)) -> 214
      true -> nil
    end
  end

  @doc "A reward row's mark: the miner's new coins gold, the Lockbox dotted, the rest open."
  def row_mark(%{to: :miner}), do: "coin"
  def row_mark(%{to: :lockbox}), do: "p-lockbox dots"
  def row_mark(_row), do: "hollow"

  @doc "A stream's name in the coinbase sum: Zcash Community Grants is ZCG."
  def short_name(%{name: "Zcash Community Grants"}), do: "ZCG"
  def short_name(%{name: name}), do: name

  @doc """
  The pools whose value changed, as `{changes, scale}`: every valuePools
  entry but the Lockbox (Reward shows it) and the unchanged ones, and the
  largest change, which sets the one scale they share.
  """
  def moved(block) do
    changes = for {id, zat} <- Facts.pool_changes(block), id != "lockbox", zat != 0, do: {id, zat}
    {changes, changes |> Enum.map(&abs(elem(&1, 1))) |> Enum.max(fn -> 0 end)}
  end

  @doc "The scale's end, in ZEC: `32.8`, or `0.02015` under 1 ZEC."
  def scale_label(zat) when zat >= 100_000_000,
    do: :erlang.float_to_binary(zat / 100_000_000, decimals: 1)

  def scale_label(zat), do: Format.zec_short(zat)

  @doc "A pool's name: spec 4.2's for the known ids, the raw id for one zebra added."
  def pool_name(id) when id in ~w(ironwood sapling orchard sprout transparent),
    do: String.capitalize(id)

  def pool_name(id), do: id

  @doc "How many in words, for \"one scale for all four\"."
  def count_word(n), do: Enum.at(~w(none one two three four five six), n, Integer.to_string(n))

  @doc """
  Where a tile's hover card goes, as classes: the open column's cards to its
  right; a tall tile's inside it, under its plate; any other above or below
  the tile, whichever keeps it in the map. Near the right edge it aligns
  right.
  """
  def card_at(%{kind: kind, x: x, y: y, w: w, h: h}) do
    end_ = if x + w > 60, do: " c-end", else: ""

    cond do
      kind not in @shielded and x + w <= 60 -> "c-side" <> if(y >= 50, do: " c-bot", else: "")
      h >= 45 and y < 30 -> "c-in" <> end_
      y + h / 2 >= 50 -> "c-up" <> end_
      true -> "c-dn" <> end_
    end
  end

  @doc "A tile's fill classes, by kind."
  def tile_class(:fully), do: "k-fully hatch"
  def tile_class(kind), do: "k-#{kind}"

  @doc "Whether `kind` sits under the \"Touched a shielded pool\" bracket."
  def shielded?(kind), do: kind in @shielded

  @doc """
  The size's parts, `{transactions, header, count}` in bytes: the header is
  what is left once the transactions and their count (a compact size: 1 B
  under 253) are taken out. nil without the transactions.
  """
  def size_parts(_block, nil), do: nil

  def size_parts(block, txs) do
    tx_bytes = Enum.sum(for tx <- txs, do: tx["size"] || 0)
    count = if length(txs) < 253, do: 1, else: 3
    {tx_bytes, block["size"] - tx_bytes - count, count}
  end

  @doc "The interval gauge's scale in seconds: 4.8 targets (120 s at 25 s), 120 s without one."
  def gauge_scale(nil), do: 120
  def gauge_scale(target), do: round(target * 4.8)

  @doc """
  The coinbase's script as hex, the field it comes from and the height it
  opens with (BIP 34): `%{hex, field, push}`, `push` being `{"03 86 11 38",
  3674502}` or nil (an NU8 coinbase carries its height in its own field).
  """
  def coinbase_script(%{"vin" => [%{"coinbase" => hex} | _]}) do
    push =
      with {:ok, <<n, height::binary-size(n), _::binary>> = script} when n in 1..8 <-
             Base.decode16(hex, case: :mixed) do
        bytes = binary_part(script, 0, n + 1) |> Base.encode16(case: :lower)

        {bytes |> String.graphemes() |> Enum.chunk_every(2) |> Enum.map_join(" ", &Enum.join/1),
         :binary.decode_unsigned(height, :little)}
      else
        _ -> nil
      end

    %{hex: hex, field: "vin[0].coinbase", push: push}
  end

  def coinbase_script(%{"coinbase" => %{"coinbaseData" => hex}}),
    do: %{hex: hex, field: "coinbase.coinbaseData", push: nil}

  def coinbase_script(_tx), do: nil

  @doc "A tile's link name: where it sits, its kind, size, fee and the pools the filters match."
  def tile_label(t, n, fee, unit) do
    pools =
      case Kind.pools(t.tx) do
        [] -> ""
        ids -> ", touched " <> and_list(Enum.map(ids, &pool_name/1))
      end

    "Tx #{t.n} of #{n}, #{String.downcase(Kind.label(t.kind))}, #{Format.int(t.tx["size"] || 0)} B, " <>
      fee_text(t.kind, fee, unit) <> pools
  end

  @doc """
  The table's rows as CSV (the map's CSV button), in block order: amounts
  and fees in the network's coin, empty where the table says hidden, no fee
  or not available.
  """
  def csv(txs, fees, unit) do
    zec = &if(is_integer(&1), do: Format.zec_plain(&1), else: "")

    rows =
      for {{tx, fee}, i} <- Enum.with_index(Enum.zip(txs, fees), 1) do
        kind = Kind.of(tx)
        amount = if kind != :fully, do: TransactionView.amount(tx, kind)
        fields = [i, tx["txid"], Kind.label(kind), zec.(amount), tx["size"], zec.(fee)]
        [Enum.join(fields, ","), "\r\n"]
      end

    ["Tx,Txid,Kind,Amount (#{unit}),Size (B),Fee (#{unit})\r\n" | rows]
  end

  # The SVG's fills: the light theme's kind tokens (app.css), and the inner
  # edge {color, width} the coinbase, open and mixed tiles draw.
  @fill %{
    coinbase: "#F3B724",
    fully: "#2B1520",
    migration: "#A8622C",
    shielding: "#245A9E",
    deshielding: "#9A7AC9",
    mixed: "#CFAE6C",
    transparent: "#F3F1EF"
  }
  @edge %{coinbase: {"#8C6100", 2}, transparent: {"#8A7F84", 2.5}, mixed: {"#8A7F84", 1}}
  # "Tx n": ink on a surface halo, so it reads on every fill.
  @label ~s(font-family="system-ui, sans-serif" font-size="13" font-weight="600" fill="#1F1419" stroke="#FBFAF8" stroke-width="3" paint-order="stroke")

  @doc """
  The tile map as a standalone SVG (the map's SVG button): the page's layout
  on its 1280 x 360 box, the kind fills, the hatch on fully shielded tiles,
  "Tx n" where the page shows a plate, and each tile's title.
  """
  def map_svg(txs, height) do
    n = length(txs)

    tiles =
      for t <- Treemap.layout(txs).tiles do
        # 0.5 px in from each side: the page's 1 px gap between tiles.
        box = {t.x * 12.8 + 0.5, t.y * 3.6 + 0.5, t.w * 12.8 - 1, t.h * 3.6 - 1}
        {x, y, w, h} = box
        size = Format.int(t.tx["size"] || 0)

        [
          "<g><title>",
          Plug.HTML.html_escape(
            "Tx #{t.n} of #{n}, #{Kind.label(t.kind)}, #{size} B, #{t.tx["txid"]}"
          ),
          "</title>",
          svg_rect(box, 0, ~s(fill="#{@fill[t.kind]}")),
          if(t.kind == :fully, do: svg_rect(box, 0, ~s{fill="url(#hatch)"}), else: []),
          case @edge[t.kind] do
            {color, sw} ->
              svg_rect(box, sw / 2, ~s(fill="none" stroke="#{color}" stroke-width="#{sw}"))

            nil ->
              []
          end,
          if(w >= 56 and h >= 40,
            do: ~s(<text x="#{svg_num(x + 8)}" y="#{svg_num(y + 22)}" #{@label}>Tx #{t.n}</text>),
            else: []
          ),
          "</g>\n"
        ]
      end

    [
      ~s(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 360" width="1280" height="360">\n),
      "<title>Block ##{height}: #{n} transactions, area by size in bytes</title>\n",
      ~s{<defs><pattern id="hatch" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="1.5" height="6" fill="#F3F1EF"/></pattern></defs>\n},
      ~s(<rect width="1280" height="360" fill="#F3F1EF"/>\n),
      tiles,
      "</svg>\n"
    ]
  end

  # A rect `inset` px inside `box`.
  defp svg_rect({x, y, w, h}, inset, attrs) do
    ~s(<rect x="#{svg_num(x + inset)}" y="#{svg_num(y + inset)}" width="#{svg_num(w - 2 * inset)}" height="#{svg_num(h - 2 * inset)}" #{attrs}/>)
  end

  defp svg_num(x), do: :erlang.float_to_binary(x / 1, decimals: 2)

  defp fee_text(:coinbase, _fee, _unit), do: "no fee"
  defp fee_text(_kind, nil, _unit), do: "fee not available"
  defp fee_text(_kind, fee, unit), do: "fee #{Format.zec_short(fee)} #{unit}"

  @doc "The map's caption numbers: how many touched a shielded pool, their bytes and all bytes."
  def bytes_split(tiles) do
    {inside, _open} = Enum.split_with(tiles, &shielded?(&1.kind))
    bytes = &Enum.sum(for t <- &1, do: t.tx["size"] || 0)
    {length(inside), bytes.(inside), bytes.(tiles)}
  end

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  # The lead: strings, with each height's sign muted.
  defp sentence(assigns) do
    ~H"""
    <%= for part <- @parts do %><%= case part do %><% {:h, h} -> %><.height h={h} /><% text -> %><%= text %><% end %><% end %>
    """
  end

  # One tile of the map (BlockFinal2): its kind's fill, a label plate the
  # map's container queries shorten or hide on small tiles, and the hover
  # card, which the link's name repeats for screen readers.
  defp tile(assigns) do
    t = assigns.t

    assigns =
      Phoenix.LiveView.assign(assigns,
        pools: Kind.pools(t.tx),
        style: "--x:#{pct(t.x)};--y:#{pct(t.y)};--w:#{pct(t.w)};--h:#{pct(t.h)}"
      )

    ~H"""
    <a class={["tile", tile_class(@t.kind), card_at(@t)]} href={"/transactions/#{@t.tx["txid"]}"} data-p={Enum.join(@pools, " ")} style={@style} aria-label={tile_label(@t, @n, @fee, @unit)}>
      <span class="plate" aria-hidden="true"><span class="pl-a"><.kind_glyph kind={@t.kind} /><span class="pl-k"><%= Kind.label(@t.kind) %></span><span class="pl-n">Tx <%= @t.n %></span></span><span class="pl-b">Tx <%= @t.n %> of <%= @n %></span></span>
      <span class="card" aria-hidden="true">
        <span class="tc-h"><%= Kind.label(@t.kind) %> · Tx <%= @t.n %><span class="mono"><%= Format.short_hash(@t.tx["txid"]) %></span></span>
        <span class="num"><%= Format.int(@t.tx["size"] || 0) %> B <span class="l">size</span></span>
        <%= cond do %>
          <% @t.kind == :coinbase -> %><span>No fee <span class="l">it pays the reward</span></span>
          <% is_nil(@fee) -> %><span>Not available <span class="l">fee</span></span>
          <% true -> %><span class="num"><.zec zat={@fee} /> <%= @unit %> <span class="l">fee</span></span>
        <% end %>
        <%= if @pools != [] do %><span><%= Enum.map_join(@pools, ", ", &String.capitalize/1) %> <span class="l"><%= if length(@pools) == 1, do: "pool", else: "pools" %> touched</span></span><% end %>
        <span class="tc-s"><%= Summary.text(@t.tx, @reward, kind: false, unit: @unit) %></span>
        <span class="tc-o">Open the transaction</span>
      </span>
    </a>
    """
  end

  # Legacy helpers: the block list (blocks.html.heex) and Home's warmer
  # (RecentBlocks) still read these.

  def mined_time(nil) do
    "Not yet mined"
  end

  def mined_time(timestamp) do
    "#{Format.datetime(timestamp)} (#{mined_time_rel(timestamp)})"
  end

  def mined_time_without_rel(timestamp), do: Format.datetime(timestamp)

  def mined_time_rel(timestamp), do: Format.age(System.os_time(:second) - timestamp) <> " ago"

  def transaction_count(txs) do
    txs |> length()
  end

  def is_coinbase_tx?(nil), do: false

  def is_coinbase_tx?(tx) when tx.vin == [] do
    false
  end

  def is_coinbase_tx?(tx) when length(tx.vin) > 0 do
    first_tx = tx.vin |> List.first()

    case Map.fetch(first_tx, :coinbase) do
      {:ok, nil} -> false
      {:ok, _value} -> true
      :error -> false
    end
  end

  def output_total(txs) do
    txs
    |> Enum.map(fn x -> Map.get(x, :vout) end)
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> (Map.get(x, :value) || 0) + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  def tx_out_total(%Zcashex.Transaction{} = tx) do
    tx
    |> Map.get(:vout)
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> (Map.get(x, :value) || 0) + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  def tx_out_total(tx) when is_map(tx) do
    tx
    |> Map.get("vout")
    |> List.flatten()
    |> Enum.reduce(0, fn x, acc -> Map.get(x, "value") + acc end)
    |> Kernel.+(0.0)
    |> :erlang.float_to_binary([:compact, {:decimals, 10}])
  end

  # detect if a transaction is Public
  # https://z.cash/technology/
  def transparent_in_and_out(tx) do
    length(tx.vin) > 0 and length(tx.vout) > 0
  end

  def contains_sprout(tx) do
    length(tx.vjoinsplit) > 0
  end

  def contains_orchard(tx) do
    TransactionView.orchard_actions(tx) > 0
  end

  def contains_ironwood(tx) do
    TransactionView.ironwood_actions(tx) > 0
  end

  def contains_sapling(tx) do
    value_balance = Map.get(tx, :valueBalance) || 0.0
    vshielded_spend = Map.get(tx, :vShieldedSpend) || []
    vshielded_output = Map.get(tx, :vShieldedOutput) || []
    value_balance != 0.0 and (length(vshielded_spend) > 0 || length(vshielded_output) > 0)
  end

  def is_shielded_tx?(tx) do
    !transparent_in_and_out(tx) and
      (contains_sprout(tx) or contains_sapling(tx) or contains_orchard(tx) or
         contains_ironwood(tx))
  end

  def is_transparent_tx?(tx) do
    value_balance = Map.get(tx, :valueBalance) || 0.0
    vshielded_spend = Map.get(tx, :vShieldedSpend) || []
    vshielded_output = Map.get(tx, :vShieldedOutput) || []

    transparent_in_and_out(tx) && length(tx.vjoinsplit) == 0 && value_balance == 0.0 &&
      length(vshielded_spend) == 0 && length(vshielded_output) == 0
  end

  def is_mixed_tx?(tx) do
    t_in_or_out = length(tx.vin) > 0 or length(tx.vout) > 0

    t_in_or_out and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def is_shielding(tx) do
    tin_and_zout = length(tx.vin) > 0 and length(tx.vout) == 0

    tin_and_zout and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def is_deshielding(tx) do
    zin_and_tout = length(tx.vin) == 0 and length(tx.vout) > 0

    zin_and_tout and
      (contains_sprout(tx) || contains_sapling(tx) || contains_orchard(tx) ||
         contains_ironwood(tx))
  end

  def tx_type(tx) do
    cond do
      is_coinbase_tx?(tx) ->
        "coinbase"

      is_mixed_tx?(tx) ->
        cond do
          is_shielding(tx) -> "shielding"
          is_deshielding(tx) -> "deshielding"
          true -> "mixed"
        end

      is_shielded_tx?(tx) ->
        "shielded"

      is_transparent_tx?(tx) ->
        "transparent"

      true ->
        "unknown"
    end
  end
end
