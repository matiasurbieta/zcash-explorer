defmodule ZcashExplorerWeb.NodesLive do
  use ZcashExplorerWeb, :live_view
  import Phoenix.LiveView.Helpers
  @impl true
  def render(assigns) do
    ~L"""
    <dl class="mt-5 grid grid-cols-1 gap-5 sm:grid-cols-3">
    <%= for {label, value} <- summary(@zcash_nodes) do %>
    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate"><%= label %></dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white"><%= value %></dd>
    </div>
    <% end %>
    </dl>
    """
  end

  @doc """
  What the page says about the node's peers. Their addresses are not shown:
  publishing them told anyone where this node's peers are. zebra's
  getpeerinfo carries only addr, inbound and, when measured, pingtime.
  """
  def summary(nodes) do
    inbound = Enum.count(nodes, & &1["inbound"])
    pings = nodes |> Enum.map(& &1["pingtime"]) |> Enum.filter(&is_number/1) |> Enum.sort()

    [
      {"Peers", length(nodes)},
      {"Inbound", inbound},
      {"Outbound", length(nodes) - inbound},
      {"Median ping", median_ms(pings)}
    ]
  end

  defp median_ms([]), do: "Not available"
  defp median_ms(pings), do: "#{round(Enum.at(pings, div(length(pings), 2)) * 1000)} ms"

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :update, 5000)

    case ZcashExplorer.Cache.fetch("zcash_nodes") do
      {:ok, zcash_nodes} ->
        {:ok, assign(socket, :zcash_nodes, zcash_nodes)}

      {:error, _reason} ->
        # The template iterates this assign, so a cold cache has to fall back to
        # an empty list; "loading..." raised Protocol.UndefinedError on /mempool.
        {:ok, assign(socket, :zcash_nodes, [])}
    end
  end

  @impl true
  def handle_info(:update, socket) do
    Process.send_after(self(), :update, 5000)
    zcash_nodes = ZcashExplorer.Cache.get("zcash_nodes", [])
    {:noreply, assign(socket, :zcash_nodes, zcash_nodes)}
  end
end
