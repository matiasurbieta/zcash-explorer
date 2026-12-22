defmodule ZcashExplorerWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :zcash_explorer
  @before_compile ZcashExplorerWeb.Plugs.SecurityHeaders

  # The session will be stored in the cookie and signed,
  # this means its contents can be read but not tampered with.
  # Set :encryption_salt if you would also like to encrypt it.
  @session_options [
    store: :cookie,
    key: "_zcash_explorer_key",
    signing_salt: "vsjpf7KS"
  ]

  socket "/live", Phoenix.LiveView.Socket, websocket: [connect_info: [session: @session_options]]

  # Serve at "/" the static files from "priv/static" directory.
  #
  # You should set gzip to true if you are running phx.digest
  # when deploying your static files in production.
  plug Plug.Static,
    at: "/",
    from: :zcash_explorer,
    gzip: true,
    only: ~w(css fonts js favicon.ico robots.txt llms.txt openapi.json)

  # The Phoenix and LiveView client JS straight from the deps, so it always
  # matches mix.lock. The version is in the path, so a URL for any other
  # version is a 404 that no cache can keep; LayoutView.vendor_path/1 adds
  # ?vsn=, which gets an immutable cache header. The Docker build gzips both.
  plug Plug.Static,
    at: "/vendor/#{Application.spec(:phoenix, :vsn)}",
    from: {:phoenix, "priv/static"},
    gzip: true,
    only: ~w(phoenix.min.js)

  plug Plug.Static,
    at: "/vendor/#{Application.spec(:phoenix_live_view, :vsn)}",
    from: {:phoenix_live_view, "priv/static"},
    gzip: true,
    only: ~w(phoenix_live_view.min.js)

  # Code reloading can be explicitly enabled under the
  # :code_reloader configuration of your endpoint.
  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    # Live reload's frame runs an inline script, which the CSP blocks.
    plug :live_reload_without_csp
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
  plug ZcashExplorerWeb.Plugs.Shed

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug ZcashExplorerWeb.Plugs.ConfigInjector
  plug ZcashExplorerWeb.Router

  @doc false
  def live_reload_without_csp(%{path_info: ["phoenix", "live_reload" | _]} = conn, _opts),
    do: delete_resp_header(conn, "content-security-policy")

  def live_reload_without_csp(conn, _opts), do: conn
end
