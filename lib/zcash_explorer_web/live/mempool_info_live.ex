defmodule ZcashExplorerWeb.MempoolInfoLive do
  use ZcashExplorerWeb, :live_view
  import Phoenix.LiveView.Helpers
  @impl true
  def render(assigns) do
    ~L"""
    <p class="text-2xl font-semibold text-gray-900 dark:dark:bg-slate-800 dark:text-slate-100">
    <%= @mempool_info %>
    </p>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "mempool")

    case ZcashExplorer.Cache.fetch("raw_mempool") do
      {:ok, info} ->
        {:ok, assign(socket, :mempool_info, length(info))}

      {:error, _reason} ->
        {:ok, assign(socket, :mempool_info, "loading...")}
    end
  end

  @impl true
  def handle_info({:raw_mempool, mempool}, socket) do
    {:noreply, assign(socket, :mempool_info, length(mempool))}
  end
end
