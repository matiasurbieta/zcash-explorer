defmodule ZcashExplorerWeb.BlockChainSizeLive do
  use ZcashExplorerWeb, :live_view
  import Phoenix.LiveView.Helpers
  @impl true
  def render(assigns) do
    ~L"""
    <p class="text-2xl font-semibold text-gray-900 dark:dark:bg-slate-800 dark:text-slate-100">
    <%= if is_integer(@blockchain_size), do: ZcashExplorer.Format.gb(@blockchain_size), else: "Not available" %>
    </p>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :update, 15000)

    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, info} ->
        {:ok, assign(socket, :blockchain_size, info["size_on_disk"])}

      {:error, _reason} ->
        {:ok, assign(socket, :blockchain_size, nil)}
    end
  end

  @impl true
  def handle_info(:update, socket) do
    Process.send_after(self(), :update, 15000)
    info = ZcashExplorer.Cache.get("metrics", %{})
    {:noreply, assign(socket, :blockchain_size, info["size_on_disk"])}
  end
end
