defmodule ZcashExplorerWeb.BlockView do
  use ZcashExplorerWeb, :view

  alias ZcashExplorer.Blocks.{Facts, Reward}
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.{Kind, Summary}
  alias ZcashExplorerWeb.{Treemap, TransactionView}

  # The block page (the Block board while confirming, BlockFinal2 once
  # final) and the block list (Pages2).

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
  The block list's rows as `{block, stamp}` (newest first), and the index of
  the row the dashed finality line goes under: the last one inside the reorg
  window, nil when every row is final.
  """
  def list_rows(blocks) do
    rows = for b <- blocks, do: {b, TransactionView.stamp(status(b))}

    case Enum.count(rows, &match?({_, {:confirmed, _}}, &1)) do
      0 -> {rows, nil}
      n -> {rows, n - 1}
    end
  end

  @doc """
  The page's description: the interval, then what the transactions touched.
  The page shows each of these in its own place, so it has no lead.
  """
  def lead_text(block, txs, prev) do
    [interval_sentence(block, prev), contents_sentence(block, txs)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
    |> String.replace("\u00a0", " ")
  end

  defp interval_sentence(block, prev) do
    if s = Facts.interval(block, prev) do
      h = block["height"]
      mined(s, true) <> "#" <> Format.int(h - 1) <> pace(s, Facts.target(h)) <> "."
    end
  end

  @doc ~S|"Mined 58 s after " (`lead` capitalizes it): the description and the gauge's name.|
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

  @doc "`part` of `whole` as a whole percentage, rounded half up: 41,666,668 of 52,083,333 is 80."
  def share(part, whole) when whole > 0, do: div(part * 200 + whole, whole * 2)
  # The genesis block has no subsidy: /blocks/0 answered 500 without this.
  def share(_part, _whole), do: 0

  @doc "A share for a style's data: `part` of `whole` in percent, 2 decimals."
  def pct(part, whole) when whole > 0, do: pct(part * 100 / whole)
  def pct(_part, _whole), do: "0"
  def pct(x), do: :erlang.float_to_binary(x / 1, decimals: 2)

  @doc ~S|The ZIPs that fix the subsidy's shares, as getblocksubsidy names them: "1015", "1015 and 1018"; nil for none.|
  def split_zips(%{rows: rows}) do
    case rows |> Enum.map(& &1[:zip]) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] -> nil
      zips -> and_list(Enum.map(zips, &Integer.to_string/1))
    end
  end

  @doc "A reward row's mark: the miner's new coins gold, a lockbox its pool's dots, the rest open."
  def row_mark(%{to: :miner}), do: "coin"
  def row_mark(%{to: :lockbox} = row), do: swatch(row[:pool] || "lockbox")
  def row_mark(_row), do: "hollow"

  @doc """
  The coinbase check's parts by name, not amount (the figures above give
  those): "the miner's subsidy and share of fees, plus the share of ZCG".
  """
  def coinbase_parts(%{rows: rows}) do
    streams = for %{to: to} = row <- rows, to in [:stream, :founders], do: short_name(row)

    case streams do
      [] -> "the miner's subsidy and share of fees"
      [one] -> "the miner's subsidy and share of fees, plus the share of #{one}"
      many -> "the miner's subsidy and share of fees, plus the shares of #{and_list(many)}"
    end
  end

  defp short_name(%{name: "Zcash Community Grants"}), do: "ZCG"
  defp short_name(%{name: name}), do: name

  @doc """
  The pools whose value changed, as `{changes, scale}`: every valuePools
  entry but the lockboxes (Reward shows what they took in) and the unchanged
  ones, and the largest change, which sets the one scale they share.
  """
  def moved(block) do
    changes =
      for {id, zat} <- Facts.pool_changes(block),
          id not in ~w(lockbox fdldf),
          zat != 0,
          do: {id, zat}

    {changes, changes |> Enum.map(&abs(elem(&1, 1))) |> Enum.max(fn -> 0 end)}
  end

  @doc "How many share the scale, for \"one scale for all four\"."
  def count_word(2), do: "both"

  def count_word(n),
    do: "all " <> Enum.at(~w(none one two three four five six), n, Integer.to_string(n))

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

  @doc ~S|A size against the mean before it, to one decimal: `4.1×`.|
  def times(size, mean) when mean > 0 do
    tenths = div(size * 20 + mean, 2 * mean)
    "#{Format.int(div(tenths, 10))}.#{rem(tenths, 10)}×"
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

  @doc "The bytes of the transactions under the map's bracket (those that touched a shielded pool)."
  def bracket_bytes(tiles),
    do: Enum.sum(for t <- tiles, shielded?(t.kind), do: t.tx["size"] || 0)

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  # One tile of the map (BlockFinal2): its kind's fill and a plate with its
  # glyph and number, which the map's container queries hide on small tiles.
  # The Transactions table under the map holds the details, so the tile only
  # links to its row.
  defp tile(assigns) do
    t = assigns.t

    assigns =
      Phoenix.LiveView.assign(assigns,
        style: "--x:#{pct(t.x)};--y:#{pct(t.y)};--w:#{pct(t.w)};--h:#{pct(t.h)}"
      )

    ~H"""
    <a class={["tile", tile_class(@t.kind)]} href={"#tx-#{@t.tx["txid"]}"} data-k={@t.kind} data-p={Enum.join(Kind.pools(@t.tx), " ")} style={@style} aria-label={"Tx #{@t.n}, #{String.downcase(Kind.label(@t.kind))}"}>
      <span class="plate" aria-hidden="true"><.kind_glyph kind={@t.kind} />Tx <%= @t.n %></span>
    </a>
    """
  end
end
