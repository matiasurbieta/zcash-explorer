defmodule ZcashExplorerWeb.AddressView do
  use ZcashExplorerWeb, :view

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
      <p class="mono hash"><span class="sr">Address </span><%= for line <- Enum.chunk_every(ZcashExplorer.Format.chunks(@text), 8) do %><span class="hl"><%= for chunk <- line do %><span class="chunk"><%= chunk %></span><% end %></span><% end %></p>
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

  def zatoshi_to_zec(zatoshi) do
    if is_nil(zatoshi) do
      0.0
    else
      zatoshi_per_zec = :math.pow(10, -8)

      zatoshi_per_zec * zatoshi
    end
  end

  def spend_zatoshi(received, balance) do
    (received - balance) |> zatoshi_to_zec()
  end

  def disable_next(end_block, latest_block) do
    end_block >= latest_block
  end

  def disable_previous(start_block) do
    start_block == 1
  end

  def previous_pagination(start_block, end_block) do
    s = start_block
    e = end_block
    diff = e - s
    e = s - 1
    s = e - diff
    s = if s <= 0, do: 1, else: s
    {s, e}
  end

  def next_pagination(start_block, end_block) do
    s = start_block
    e = end_block
    diff = e - s
    s = e + 1
    e = s + diff
    {s, e}
  end
end
