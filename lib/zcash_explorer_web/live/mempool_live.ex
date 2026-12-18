defmodule ZcashExplorerWeb.MempoolLive do
  @moduledoc """
  Mempool, the v2 Mempool board. One process per visitor and no timers: the
  page is drawn from what MempoolWarmer pushes on the `mempool` topic, and
  the strip also from `recent_blocks`, whose tip the expiry column counts
  from. Everything comes from the cache, and the block spacing from
  `Blocks.Stats`' memory, so a visit asks the node nothing.
  """
  use ZcashExplorerWeb, :live_view

  alias ZcashExplorer.{Cache, Format}
  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.{BlockView, Strip, Treemap}

  # A block holds at most 2 MB.
  @block_bytes 2_000_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "recent_blocks")
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "mempool")
    end

    {:ok,
     socket
     |> assign(
       live: true,
       page_title: "Mempool · Zcash Explorer",
       unit: if(mainnet?(), do: "ZEC", else: "TAZ"),
       blocks: Cache.get("recent_blocks", [])
     )
     |> put(Cache.get("raw_mempool"))}
  end

  # Pushed before the warmers write the cache, so the page is built from the
  # message, never read back.
  @impl true
  def handle_info({:recent_blocks, blocks}, socket),
    do: {:noreply, socket |> assign(blocks: blocks) |> put(socket.assigns.txs)}

  def handle_info({:raw_mempool, txs}, socket), do: {:noreply, put(socket, txs)}

  # `txs` is nil until the warmer has run (the node is booting).
  defp put(socket, txs) do
    now = System.os_time(:second)

    assign(socket,
      txs: txs,
      rows: rows(txs),
      now: now,
      # the last 3,456 blocks' spacing, once the store holds them
      day: ZcashExplorer.Blocks.Stats.day(),
      strip: Strip.build(socket.assigns.blocks, Strip.mempool(txs), now)
    )
  end

  # Largest first, as the tiles are; the txid settles ties so rows keep
  # their place from push to push.
  @doc false
  def rows(nil), do: []

  def rows(txs) do
    for(
      %{"txid" => id, "info" => info} = tx <- txs,
      do: tx |> Map.put("size", size(info)) |> Map.put_new("kind", nil) |> Map.put("id", id)
    )
    |> Enum.sort_by(&{-&1["size"], &1["id"]})
  end

  defp size(%{"size" => s}) when is_integer(s), do: s
  defp size(_info), do: 0

  defp mainnet?, do: Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet"

  ## The page

  # "They fit in one block (2.7% of 2 MB)."
  defp fit([_one], bytes), do: "It fits in one block (#{share(bytes)} of 2 MB)."

  defp fit(_rows, bytes) when bytes <= @block_bytes,
    do: "They fit in one block (#{share(bytes)} of 2 MB)."

  defp fit(_rows, bytes),
    do:
      "They do not fit in one block: #{Format.int(div(bytes + @block_bytes - 1, @block_bytes))} blocks of 2 MB."

  defp share(bytes) when bytes * 2_000 < @block_bytes, do: "under 0.1%"
  defp share(bytes), do: Format.percent(bytes, @block_bytes, 1)

  # getrawmempool gives the fee as a float of ZEC: its zats, rounded.
  @doc false
  def fee_zat(%{"info" => %{"fee" => fee}}) when is_number(fee), do: round(fee * 100_000_000)
  def fee_zat(_tx), do: nil

  # Seconds since the node took it in.
  defp waiting(%{"info" => %{"time" => t}}, now) when is_integer(t), do: {t, max(now - t, 0)}
  defp waiting(_tx, _now), do: nil

  defp tip([%{"height" => h} | _]), do: h
  defp tip(_cold), do: nil

  # A transaction can be mined up to its expiry height; 0 never expires.
  defp expires(%{"expiry" => 0}, _tip), do: "Never"

  defp expires(%{"expiry" => e}, tip) when is_integer(e) and is_integer(tip) and e > tip,
    do: "in #{Format.int(e - tip)} #{if e - tip == 1, do: "block", else: "blocks"}"

  defp expires(%{"expiry" => e}, _tip) when is_integer(e), do: "at ##{Format.int(e)}"
  defp expires(_unread, _tip), do: nil

  defp kind_word(nil), do: "kind not read"
  defp kind_word(kind), do: String.downcase(Kind.label(kind))

  defp tile_class(nil), do: "k-none"
  defp tile_class(kind), do: BlockView.tile_class(kind)

  # The sentence RecentBlocks and the warmer keep, as plain text.
  defp sentence(%{"summary" => parts}) when is_list(parts) do
    Enum.map_join(parts, fn
      {:zec, zat} -> Format.zec_plain(zat)
      text -> text
    end)
  end

  defp sentence(_unread), do: nil

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()

  # One tile of the map, as the block page draws its own (the same classes):
  # its kind's fill and a plate with its size. It leads to its row.
  defp tile(assigns) do
    %{t: t} = assigns
    size = Format.int(t.tx["size"]) <> " B"
    said = Enum.join([size, kind_word(t.kind)] ++ List.wrap(sentence(t.tx)), ", ")

    assigns =
      assign(assigns,
        size: size,
        said: said,
        style:
          "--x:#{BlockView.pct(t.x)};--y:#{BlockView.pct(t.y)};--w:#{BlockView.pct(t.w)};--h:#{BlockView.pct(t.h)}"
      )

    ~H"""
    <a class={["tile", tile_class(@t.kind)]} href={"#tx-#{@t.tx["id"]}"} style={@style} aria-label={@said} title={@said}>
      <span class="plate num" aria-hidden="true"><%= if @t.kind do %><.kind_glyph kind={@t.kind} /><% end %><%= @size %></span>
    </a>
    """
  end
end
