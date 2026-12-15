defmodule ZcashExplorerWeb.RecentBlocksLive do
  use ZcashExplorerWeb, :live_view
  import Phoenix.LiveView.Helpers
  @impl true
  def render(assigns) do
    ~L"""
    <div class="shadow overflow-hidden border-gray-200 rounded-lg overflow-x-auto">
        <table class="w-full text-sm text-left text-gray-500 dark:text-gray-400">
            <thead class="text-xs text-gray-700 uppercase bg-gray-50 dark:bg-gray-700 dark:text-gray-400">
            <tr>
                <th scope="col" class="px-6 py-3">Height</th>
                <th scope="col" class="px-4 py-3">Hash</th>
                <th scope="col" class="px-4 py-3">Mined on</th>
                <th scope="col" class="px-4 py-3">Txns</th>
                <th scope="col" class="px-4 py-3">Size</th>
                <th scope="col" class="px-4 py-3">Output ( <%= if @chain == "main", do: "ZEC", else: "TAZ" %> )
                </th>
            </tr>
            </thead>
    <tbody>
      <%= for block <- @block_cache do %>
            <tr class="bg-white border-b dark:bg-gray-800 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-600">
            <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-indigo-600 hover:text-indigo-500 dark:text-white dark:hover:text-white">
            <a href='/blocks/<%= block["height"] %>'>
                <%= block["height"] %>
              </td>
            </a>
            <td class="px-4 py-4 whitespace-nowrap">
                    <a href='/blocks/<%= block["hash"] %>'>
                    <%= block["hash"] %>
                    </a>
              </td>
              <td class="px-4 py-4 whitespace-nowrap">
                <%= block["time"] %>
              </td>
             <td class="px-4 py-4 whitespace-nowrap">
                <%= block["tx_count"] %>
              </td>
            <td class="px-4 py-4 whitespace-nowrap">
                <%= block["size"] %>
              </td>
             <td class="px-4 py-4 whitespace-nowrap">
                <%= block["output_total"] %>
              </td>

            </tr>
            <% end %>
    </tbody>
    </table>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "recent_blocks")

    case ZcashExplorer.Cache.fetch("block_cache") do
      {:ok, info} ->
        chain = ZcashExplorer.Cache.field("metrics", "chain")
        {:ok, assign(socket, block_cache: info, chain: chain)}

      {:error, _reason} ->
        # The template iterates this assign, so a cold cache has to fall back to
        # an empty list; "loading..." raised Protocol.UndefinedError on /mempool.
        # The header reads @chain, so it needs a value too.
        {:ok,
         assign(socket, block_cache: [], chain: ZcashExplorer.Cache.field("metrics", "chain"))}
    end
  end

  @impl true
  def handle_info({:recent_blocks, block_cache, _transaction_cache}, socket) do
    {:noreply, assign(socket, :block_cache, block_cache)}
  end
end
