defmodule ZcashExplorerWeb.BlockChainInfoLive do
  use ZcashExplorerWeb, :live_view
  import Phoenix.LiveView.Helpers
  @impl true
  def render(assigns) do
    currency = if(assigns.blockchain_info["chain"] == "main", do: "ZEC", else: "TAZ")

    ~L"""
    <div>
    <dl class="mt-5 grid grid-cols-1 gap-5 sm:grid-cols-3">
    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Blocks
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
        <%= @blockchain_info["blocks"] %>
      </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Commitments
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
        <%= @blockchain_info["commitments"] %>
      </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Difficulty
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
        <%= @blockchain_info["difficulty"] %>
      </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Sprout pool
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
          <%= sprout_value(@blockchain_info["valuePools"]) %> <%= currency %>
      </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Sapling pool
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
          <%= sapling_value(@blockchain_info["valuePools"]) %> <%= currency %>
      </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
    <dt class="text-sm font-medium text-gray-500 truncate">
      Orchard pool
    </dt>
    <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
        <%= orchard_value(@blockchain_info["valuePools"]) %> <%= currency %>
    </dd>
    </div>

    <div class="px-4 py-5 bg-white shadow rounded-lg overflow-hidden sm:p-6 dark:bg-gray-800">
      <dt class="text-sm font-medium text-gray-500 truncate">
        Server version
      </dt>
      <dd class="mt-1 text-3xl font-semibold text-gray-900 dark:text-white">
      <%= @blockchain_info["subversion"] %> <%= @blockchain_info["version"] %> <%= @blockchain_info["build"] %>
      </dd>
    </div>
    </dl>
    </div>


    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Process.send_after(self(), :update, 5000)

    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, info} ->
        build = ZcashExplorer.Cache.field("info", "build")
        info = Map.put(info, "build", build)
        {:ok, assign(socket, :blockchain_info, info)}

      {:error, _reason} ->
        {:ok, assign(socket, :blockchain_info, %{})}
    end
  end

  @impl true
  def handle_info(:update, socket) do
    Process.send_after(self(), :update, 15000)
    info = ZcashExplorer.Cache.get("metrics", %{})
    build = ZcashExplorer.Cache.field("info", "build")
    info = Map.put(info, "build", build)
    {:noreply, assign(socket, :blockchain_info, info)}
  end

  defp sprout_value(value_pools) do
    value_pools |> get_value_pools() |> Map.get("sprout")
  end

  defp sapling_value(value_pools) do
    value_pools |> get_value_pools() |> Map.get("sapling")
  end

  defp orchard_value(value_pools) do
    value_pools |> get_value_pools() |> Map.get("orchard")
  end

  defp get_value_pools(value_pools) when is_list(value_pools) do
    Enum.map(value_pools, fn %{"id" => name, "chainValue" => value} -> {name, value} end)
    |> Map.new()
  end

  defp get_value_pools(_cold_cache), do: %{}
end
