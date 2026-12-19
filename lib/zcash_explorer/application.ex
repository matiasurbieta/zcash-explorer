defmodule ZcashExplorer.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application
  import Cachex.Spec

  def start(_type, _args) do
    children = [
      # Start the PubSub system
      {Phoenix.PubSub, name: ZcashExplorer.PubSub},
      # Viewing-key containers whose page is open here (VkLive registers them)
      {Registry, keys: :unique, name: ZcashExplorer.VkRegistry},
      # The address histories being computed (AddressController.busy?/0)
      {Registry, keys: :duplicate, name: ZcashExplorer.Busy},
      # Start a worker by calling: ZcashExplorer.Worker.start_link(arg)
      %{
        id: Zcashex,
        start:
          {Zcashex, :start_link,
           [
             Application.get_env(:zcash_explorer, Zcashex)[:zcashd_hostname],
             String.to_integer(Application.get_env(:zcash_explorer, Zcashex)[:zcashd_port]),
             Application.get_env(:zcash_explorer, Zcashex)[:zcashd_username],
             Application.get_env(:zcash_explorer, Zcashex)[:zcashd_password]
           ]}
      },
      # Before the cache: its warmers feed it. Without DATA_DIR it keeps its
      # rows in memory.
      {ZcashExplorer.Blocks.Stats, dir: Application.get_env(:zcash_explorer, :data_dir)},
      {
        Cachex,
        # Funding-transaction outputs (Transactions.Prevouts) and /blocks listings
        # pile up here. Raw transactions with their `hex` used to be cached too and
        # grew the cache until the OOM killer took the node down, so it stays
        # bounded: 10k entries, and the warmers rewrite their keys every 15s so
        # LRW never evicts them.
        name: :app_cache,
        limit: limit(size: 10_000, policy: Cachex.Policy.LRW, reclaim: 0.1),
        expiration: expiration(default: :timer.hours(1), interval: :timer.minutes(5)),
        warmers: warmers()
      },
      # Last: it serves only once the node client and :app_cache are up.
      ZcashExplorerWeb.Endpoint
    ]

    ZcashExplorer.SlowLog.attach()

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: ZcashExplorer.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tests turn the warmers off (config/test.exs) so each test owns the cache
  # and no warmer calls the node.
  defp warmers do
    if Application.get_env(:zcash_explorer, :warmers, true) do
      [
        warmer(module: ZcashExplorer.Metrics.MetricsWarmer, state: {}),
        warmer(module: ZcashExplorer.Blocks.RecentBlocks, state: {}),
        warmer(module: ZcashExplorer.Mempool.MempoolWarmer, state: {}),
        warmer(module: ZcashExplorer.Nodes.NodeWarmer, state: {}),
        warmer(module: ZcashExplorer.Metrics.InfoWarmer, state: {}),
        # After MetricsWarmer: it reads the tip and NU8's height from it.
        warmer(module: ZcashExplorer.Blocks.PostQuantum, state: {}),
        # After MetricsWarmer: it reads the tip and the upgrades from it.
        warmer(module: ZcashExplorer.Home, state: {})
      ]
    else
      []
    end
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  def config_change(changed, _new, removed) do
    ZcashExplorerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
