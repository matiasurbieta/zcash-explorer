defmodule ZcashExplorerWeb.LayoutView do
  use ZcashExplorerWeb, :view

  # The Docker build sets GIT_SHA (make docker_build); the footer shows it.
  @build_sha System.get_env("GIT_SHA", "dev")

  def build_sha, do: @build_sha

  @doc "Path of the Phoenix or LiveView client JS that Endpoint serves from the deps."
  def vendor_path(app) do
    vsn = Application.spec(app, :vsn)
    "/vendor/#{vsn}/#{app}.min.js?vsn=#{vsn}"
  end

  @doc ~S|aria-current for the nav link of `section`: "/blocks" is current on /blocks and /blocks/:hash.|
  def current(%Plug.Conn{request_path: path}, section),
    do: if(path == section or String.starts_with?(path, section <> "/"), do: "page")

  def current(_conn, _section), do: nil

  # Every ErrorView page is a v2 page without a session. render_errors
  # (unknown paths, crashes) hands the layout only status, kind, reason and
  # stack, so those pages are told apart by their view, and their title
  # comes from the status, never from the URL.
  def error_page?(%{conn: %Plug.Conn{private: %{phoenix_view: ZcashExplorerWeb.ErrorView}}}),
    do: true

  def error_page?(_assigns), do: false

  def v21?(assigns), do: assigns[:v21] || error_page?(assigns)

  def title(assigns) do
    cond do
      assigns[:page_title] ->
        assigns[:page_title]

      error_page?(assigns) ->
        ZcashExplorerWeb.ErrorView.heading(assigns.conn) <> " · Zcash Explorer"

      true ->
        " "
    end
  end

  def testnet?(assigns), do: assigns[:zcash_network] not in [nil, "mainnet"]

  @doc "The configured onion address, or nil."
  def onion(assigns) do
    case String.trim(assigns[:be_onion_address] || "") do
      "" -> nil
      address -> address
    end
  end
end
