defmodule ZcashExplorerWeb.VkLive do
  @moduledoc """
  The viewing-key scan page's live part. While the container runs, its log
  (docker logs, every 3 s); then the list it posts to POST /api/vk/:hostname,
  or, if the container went without posting one, that it stopped. Leaving
  the page stops the container, which --rm then deletes with the key.
  """
  use ZcashExplorerWeb, :live_view

  alias ZcashExplorer.Format

  @impl true
  def render(assigns) do
    ~H"""
    <section class="vk-scan" aria-labelledby="vk-h">
      <div role="status"><.section_head eyebrow={"From #" <> Format.int(@height)} id="vk-h" title={title(@txs, @ended)} /></div>
      <%= cond do %>
        <% @txs not in [nil, []] -> %>
        <div class="scroll-x vk-t">
          <table class="t">
            <caption class="sr">Transactions this key can see</caption>
            <thead><tr><th scope="col">Transaction</th><th scope="col">Time (<span data-tz>UTC</span>)</th><th scope="col" class="r">Amount (ZEC)</th><th scope="col">Address</th><th scope="col">Memo</th></tr></thead>
            <tbody>
              <%= for tx <- @txs do %>
              <tr>
                <th scope="row"><%= if tx.txid do %><a class="mono" href={"/transactions/#{tx.txid}"}><%= Format.short_hash(tx.txid) %></a><% else %><br><% end %></th>
                <td><%= if tx.time do %><time datetime={tx.time |> DateTime.from_unix!() |> DateTime.to_iso8601()}><%= Format.datetime(tx.time) %></time><% else %><br><% end %></td>
                <td class="r num"><%= if tx.amount do %><.zec zat={tx.amount} /><% else %><br><% end %></td>
                <td class="mono"><%= if tx.address do %><%= Format.short(tx.address) %><% else %><br><% end %></td>
                <td class="vk-memo"><%= tx.memo || "" %></td>
              </tr>
              <% end %>
            </tbody>
          </table>
        </div>
        <div class="vk-act"><a class="btn btn-secondary" href="/vk">New scan</a></div>
        <% @txs == [] or @ended -> %>
        <div class="vk-act"><a class="btn btn-secondary" href="/vk">New scan</a></div>
        <% true -> %>
        <figure class="band code vk-log">
          <figcaption><span class="eyebrow">Scan log</span></figcaption>
          <pre id="vk-log" tabindex="0" phx-hook="VkContainerLog"><code><%= if @log == "" do %><span class="c">Starting the scan</span><% else %><%= @log %><% end %></code></pre>
        </figure>
      <% end %>
      <p class="prov">zecwallet-cli · in a container on this server</p>
    </section>
    """
  end

  defp title(txs, _ended) when is_list(txs) and txs != [],
    do: "#{length(txs)} #{if length(txs) == 1, do: "transaction", else: "transactions"} found"

  defp title([], _ended), do: "No transactions found"
  defp title(nil, true), do: "The scan stopped without a result"
  defp title(nil, false), do: "Scanning"

  @impl true
  def mount(_params, %{"container_id" => container_id} = session, socket) do
    if connected?(socket) do
      # POST /api/vk/:hostname accepts results only for a registered id; the
      # entry goes away with this process.
      Registry.register(ZcashExplorer.VkRegistry, container_id, nil)
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "VK:" <> container_id)
      send(self(), :update)
    end

    {:ok,
     assign(socket,
       container_id: container_id,
       height: session["height"],
       log: "",
       txs: nil,
       ended: false
     )}
  end

  @impl true
  def handle_info(:update, %{assigns: %{txs: nil}} = socket) do
    case System.cmd("docker", ["logs", socket.assigns.container_id], stderr_to_stdout: true) do
      {log, 0} ->
        Process.send_after(self(), :update, 3000)
        {:noreply, assign(socket, log: String.replace(log, ~r/\r\n?/, "\n"))}

      # --rm deleted it: the scan ended without posting a list
      _gone ->
        {:noreply, assign(socket, ended: true)}
    end
  end

  def handle_info(:update, socket), do: {:noreply, socket}

  def handle_info({:received_txs, txs}, socket), do: {:noreply, assign(socket, txs: rows(txs))}

  # However the page went (closed, reconnected, crashed), its container goes
  # too; stopping one that already ended only fails.
  @impl true
  def terminate(_reason, socket) do
    System.cmd("docker", ["stop", socket.assigns.container_id], stderr_to_stdout: true)
  end

  # The posted list (zecwallet-cli's), cut to what the table shows, each
  # field only in the type it needs: it arrives over HTTP.
  defp rows(txs) when is_list(txs) do
    for %{} = tx <- txs do
      %{
        txid: if(is_binary(tx["txid"]) and tx["txid"] =~ ~r/^[0-9a-f]{64}$/, do: tx["txid"]),
        time: with({:ok, _} <- unix(tx["datetime"]), do: tx["datetime"], else: (_ -> nil)),
        amount: if(is_integer(tx["amount"]), do: tx["amount"]),
        address: if(is_binary(tx["address"]), do: tx["address"]),
        memo: if(is_binary(tx["memo"]), do: tx["memo"])
      }
    end
  end

  defp rows(_not_a_list), do: []

  # DateTime takes years 0 to 9999 only.
  defp unix(t) when is_integer(t) and t >= 0, do: DateTime.from_unix(t)
  defp unix(_t), do: :error
end
