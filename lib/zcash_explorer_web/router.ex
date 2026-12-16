defmodule ZcashExplorerWeb.Router do
  use ZcashExplorerWeb, :router
  import Phoenix.LiveView.Router

  # Everything a page loads comes from this origin. data: images are for
  # legacy.css's SVG icons and the address QR codes; drop data: once
  # legacy.css is gone (Phase 12).
  @security_headers %{
    "content-security-policy" =>
      "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
        "img-src 'self' data:; font-src 'self'; connect-src 'self'; object-src 'none'; " <>
        "base-uri 'none'; form-action 'self'; frame-ancestors 'self'",
    "referrer-policy" => "same-origin"
  }

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :protect_from_forgery
    plug :put_secure_browser_headers, @security_headers
    plug :put_root_layout, {ZcashExplorerWeb.LayoutView, :root}
  end

  # nginx and Cloudflare skip any response that sets a cookie, so the block and
  # transaction pages run without a session. They need none: no forms, no
  # flash, no LiveViews. Their cache headers come from CacheControl.
  pipeline :public_cacheable do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers, @security_headers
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
    get "/strip", PageController, :strip
    get "/privacy.html", PageController, :privacy
    get "/key", PageController, :key
    get "/upgrades", PageController, :upgrades
  end

  # Sessionless too, but outside :public_cacheable: a calendar app may ask
  # only for text/calendar (a script for text/csv), which that pipeline's
  # html-only accepts refuses.
  scope "/", ZcashExplorerWeb do
    get "/upgrades/next.ics", PageController, :upgrades_ics
    get "/upgrades.csv", PageController, :upgrades_csv
  end

  scope "/", ZcashExplorerWeb do
    pipe_through :browser

    get "/", PageController, :index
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
    get "/ua/:address", AddressController, :get_ua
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
    # Phase 10 sends it to /pools.
    get "/live/orchard_pool", PageController, :moved, assigns: %{to: "/"}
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
