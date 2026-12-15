defmodule ZcashExplorerWeb.Router do
  use ZcashExplorerWeb, :router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :put_root_layout, {ZcashExplorerWeb.LayoutView, :root}
  end

  # nginx and Cloudflare skip any response that sets a cookie, so the block and
  # transaction pages run without a session. They need none: no forms, no
  # flash, no LiveViews. Their cache headers come from CacheControl.
  pipeline :public_cacheable do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers
    plug :put_root_layout, {ZcashExplorerWeb.LayoutView, :root}
    plug :merge_assigns, public_cache: true
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :allow_cross_origin_reads
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :public_cacheable
    get "/blocks/:hash", BlockController, :get_block
    get "/transactions/:txid", TransactionController, :get_transaction
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :browser

    get "/", PageController, :index
    live "/metrics/difficulty", DifficultyLive
    live "/metrics/block_count", BlockCountLive
    live "/metrics/blockchain_size", BlockChainSizeLive
    live "/metrics/mempool_info", MempoolInfoLive
    live "/metrics/networksolps", NetworkSolpsLive
    live "/index/recent_blocks", RecentBlocksLive
    live "/index/recent_transactions", RecentTransactionsLive
    live "/live/raw_mempool", RawMempoolLive
    live "/live/orchard_pool", OrchardPoolLive
    live "/live/nodes", NodesLive
    live "/vkdetails", VkLive
    live "/blockchain-info-live", BlockChainInfoLive
    get "/broadcast", PageController, :broadcast
    post "/broadcast", PageController, :do_broadcast
    get "/payment-disclosure", PageController, :disclosure
    post "/payment-disclosure", PageController, :do_disclosure
    get "/address/:address", AddressController, :get_address
    get "/search", SearchController, :search
    get "/blocks", BlockController, :index
    get "/mempool", PageController, :mempool
    get "/nodes", PageController, :nodes
    get "/vk", PageController, :vk
    post "/vk", PageController, :do_import_vk
    get "/blockchain-info", PageController, :blockchain_info
    get "/ua/:address", AddressController, :get_ua
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :api
    get "/api/v1/blockchain-info", PageController, :blockchain_info_api
    get "/api/v1/supply", PageController, :supply
    get "/api/v1/blocks", ApiController, :blocks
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
