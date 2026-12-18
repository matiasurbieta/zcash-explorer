defmodule ZcashExplorerWeb.AddressView do
  use ZcashExplorerWeb, :view

  import ZcashExplorerWeb.TransactionView, only: [unit: 1]

  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.{BlockView, CacheControl}

  # z_listunifiedreceivers' keys in the order Pages2 lists them; p2pkh and
  # p2sh are the transparent receiver.
  @receivers [
    {"orchard", "orchard"},
    {"sapling", "sapling"},
    {"p2pkh", "transparent"},
    {"p2sh", "transparent"}
  ]

  @doc """
  A unified address's receivers as `{pool, address}`, in that order, then any
  other receiver zebra names, under its own key.
  """
  def receivers(details) do
    known = for {key, pool} <- @receivers, is_binary(a = details[key]), do: {pool, a}

    other =
      for {key, a} <- Enum.sort(details),
          is_binary(a),
          !List.keymember?(@receivers, key, 0),
          do: {key, a}

    known ++ other
  end

  @doc """
  A pool mark's Key text for key_tip/1 on these pages: its status tag (as
  `pool_status/2` gives it, so Sapling's follows NU8), then what the tag means
  for value sent there. nil when there is no tag to explain.
  """
  def pool_tip(pool, nu8) do
    case {pool, pool_status(pool, nu8)} do
      {"orchard", {tag, _}} ->
        {tag <> ":", "value can leave the Orchard pool but no longer enter it."}

      {"sapling", {tag, _}} ->
        {tag <> ":",
         "planned. From then on, value can leave the Sapling pool but no longer enter it."}

      {"sprout", {tag, _}} ->
        {tag <> ":", "value in the Sprout pool can no longer move."}

      {"transparent", {tag, _}} ->
        {tag <> ":", "anyone can see its balance and payments."}

      _no_tag ->
        nil
    end
  end

  @doc "Pages2's address under the H1: lines of eight 4-character chunks, and copy."
  def addr_id(assigns) do
    ~H"""
    <div class="ad-id">
      <p class="mono hash"><span class="sr">Address </span><%= for line <- Enum.chunk_every(Format.chunks(@text), 8) do %><span class="hl"><%= for chunk <- line do %><span class="chunk"><%= chunk %></span><% end %></span><% end %></p>
      <button type="button" class="btn btn-ghost btn-icon" data-copy={@text} aria-label="Copy address"><.copy_icons /></button>
    </div>
    """
  end

  @doc "The rail's QR code, what it holds and a second copy button, as Pages2 draws them."
  def addr_qr(assigns) do
    ~H"""
    <figure class="ad-qr"><figcaption class="eyebrow">QR</figcaption><.qr text={@text} label={@label} /></figure>
    <p class="small">Encodes the address only, no amount.</p>
    <button type="button" class="btn btn-secondary" data-copy={@text}><.copy_icons />Copy address</button>
    """
  end

  @doc """
  A pool's mark, name and status tag, which its Key tooltip (`pool_tip/2`)
  explains: the box hangs under the tag, never over it.
  """
  def pool_mark(assigns) do
    assigns =
      Phoenix.LiveView.assign(assigns,
        tip: pool_tip(assigns.pool, assigns.nu8),
        tag: pool_status(assigns.pool, assigns.nu8)
      )

    ~H"""
    <%= if @tip do %><.key_tip id={@id} key={@tip}><.pool_tag pool={@pool} tag={@tag} /></.key_tip><% else %><.pool_tag pool={@pool} tag={@tag} /><% end %>
    """
  end

  defp pool_tag(assigns) do
    ~H"""
    <span class="ad-pool"><.pool id={@pool} /><%= case @tag do %><% {tag, class} -> %><span class={["tag", class]}><%= tag %></span><% nil -> %><% end %></span>
    """
  end

  @doc """
  A transaction's net amount for the address, signed: what it received minus
  what it spent. nil (an input the node could not resolve) is "Not available".
  """
  def net(%{zat: nil} = assigns), do: ~H|<span class="na">Not available</span>|

  def net(assigns) do
    ~H"""
    <%= if @zat > 0 do %>+<% end %><.zec zat={@zat} /><span class="unit"><%= @unit %></span>
    """
  end

  @doc """
  The history's rows as CSV, newest first: the net amount in the network's
  coin (empty when not available) and the status, Final past the reorg
  window.
  """
  def csv(rows, unit) do
    lines =
      for tx <- rows do
        fields = [
          tx["txid"],
          tx["height"],
          iso(tx["blocktime"] || tx["time"]),
          Kind.label(Kind.of(tx)),
          if(is_integer(tx["delta_zat"]), do: Format.zec_plain(tx["delta_zat"]), else: ""),
          if(CacheControl.final?(tx["confirmations"]), do: "Final", else: "Confirmed")
        ]

        [Enum.join(fields, ","), "\r\n"]
      end

    ["Txid,Block,Time (UTC),Kind,Amount (#{unit}),Status\r\n" | lines]
  end

  defp iso(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_iso8601()
end
