defmodule ZcashExplorerWeb.Router do
  use ZcashExplorerWeb, :router
  import Phoenix.LiveView.Router

  # The CSP and referrer policy come from Plugs.SecurityHeaders, on every
  # response.

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :protect_from_forgery
    plug :put_root_layout, {ZcashExplorerWeb.LayoutView, :root}
  end

  # nginx and Cloudflare skip any response that sets a cookie, so the block,
  # transaction and other read-only pages run without a session. They need
  # none: no forms, no flash, no LiveViews. Their cache headers come from
  # CacheControl.
  pipeline :public_cacheable do
    plug :accepts, ["html"]
    plug :put_root_layout, {ZcashExplorerWeb.LayoutView, :root}
    plug :merge_assigns, public_cache: true
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :allow_cross_origin_reads
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :public_cacheable
    get "/blocks", BlockController, :index
    get "/blocks/:hash", BlockController, :get_block
    get "/transactions/:txid", TransactionController, :get_transaction
    get "/strip", PageController, :strip
    get "/privacy.html", PageController, :privacy
    get "/upgrades", PageController, :upgrades
    get "/pools", PageController, :pools
    get "/api", PageController, :api
    get "/nodes", PageController, :nodes
    get "/payment-disclosure", PageController, :disclosure
    get "/address/:address", AddressController, :get_address
    get "/ua/:address", AddressController, :get_ua
  end

  # Sessionless too, but outside :public_cacheable: a calendar app may ask
  # only for text/calendar (a script for text/csv), which that pipeline's
  # html-only accepts refuses.
  scope "/", ZcashExplorerWeb do
    get "/upgrades/next.ics", PageController, :upgrades_ics
    get "/upgrades.csv", PageController, :upgrades_csv
    get "/blocks/:hash/transactions.csv", BlockController, :transactions_csv
    get "/blocks/:hash/map.svg", BlockController, :map_svg
    get "/address/:address/txs.csv", AddressController, :txs_csv
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :browser

    # Home and Mempool are LiveViews: never publicly cached, pushed live.
    live "/", HomeLive
    live "/mempool", MempoolLive
    get "/broadcast", PageController, :broadcast
    post "/broadcast", PageController, :do_broadcast
    get "/search", SearchController, :search
    get "/vk", PageController, :vk
    post "/vk", PageController, :do_import_vk
  end

  # The old header-less LiveView routes, and pages that moved. Nobody could
  # check who still calls them, so each one points for good to the closest
  # page, never to another moved route.
  scope "/", ZcashExplorerWeb do
    get "/metrics/difficulty", PageController, :moved, assigns: %{to: "/"}
    get "/metrics/block_count", PageController, :moved, assigns: %{to: "/"}
    get "/metrics/blockchain_size", PageController, :moved, assigns: %{to: "/"}
    get "/metrics/mempool_info", PageController, :moved, assigns: %{to: "/"}
    get "/metrics/networksolps", PageController, :moved, assigns: %{to: "/"}
    get "/index/recent_blocks", PageController, :moved, assigns: %{to: "/"}
    get "/index/recent_transactions", PageController, :moved, assigns: %{to: "/"}
    get "/live/raw_mempool", PageController, :moved, assigns: %{to: "/mempool"}
    get "/live/orchard_pool", PageController, :moved, assigns: %{to: "/pools"}
    get "/live/nodes", PageController, :moved, assigns: %{to: "/nodes"}
    get "/vkdetails", PageController, :moved, assigns: %{to: "/vk"}
    get "/blockchain-info-live", PageController, :moved, assigns: %{to: "/upgrades"}
    get "/blockchain-info", PageController, :moved, assigns: %{to: "/upgrades"}
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :api
    get "/api/v1/blockchain-info", PageController, :blockchain_info_api
    get "/api/v1/supply", PageController, :supply
    get "/api/v1/blocks", ApiController, :blocks
    get "/api/v1/block/:hash_or_height", ApiController, :block
    get "/api/v1/tx/:txid", ApiController, :tx
    get "/api/v1/address/:addr", ApiController, :address
    get "/api/v1/address/:addr/txs", ApiController, :address_txs
    get "/api/v1/address/:addr/utxos", ApiController, :address_utxos
    get "/api/v1/mempool", ApiController, :mempool
    get "/api/v1/pools", ApiController, :pools
    get "/api/v1/upgrades", ApiController, :upgrades
    # any other path under v1: a JSON 404, as every error there is
    get "/api/v1/*path", ApiController, :not_found
    get "/api/address/:addr/txs", ApiController, :esplora_txs
    get "/api/address/:addr/txs/chain/:last_seen_txid", ApiController, :esplora_txs_chain
    get "/api/addr/:addr", ApiController, :insight_addr
    post "/api/vk/:hostname", PageController, :vk_from_zecwalletcli
    get "/transactions/:txid/raw", TransactionController, :get_raw_transaction
  end

  # The API is read-only public data with no cookies, so any site may read it
  # from a browser. Only GETs: the viewing-key POST stays same-origin.
  defp allow_cross_origin_reads(%Plug.Conn{method: "GET"} = conn, _opts),
    do: put_resp_header(conn, "access-control-allow-origin", "*")

  defp allow_cross_origin_reads(conn, _opts), do: conn
end
