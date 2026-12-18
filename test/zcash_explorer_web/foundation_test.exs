defmodule ZcashExplorerWeb.FoundationTest do
  @moduledoc """
  The build without npm: what every page loads, from where, under which
  headers, and where the old header-less routes went.
  """
  use ZcashExplorerWeb.ConnCase, async: true

  alias ZcashExplorerWeb.LayoutView

  # The test node refuses every call, so this is the node-down page (503).
  @tx_page "/transactions/" <> String.duplicate("ab", 32)
  @session_pages ~w(/ /mempool /nodes /broadcast /payment-disclosure /vk)

  describe "Phoenix and LiveView client JS" do
    test "comes from the deps with an immutable cache", %{conn: conn} do
      for app <- [:phoenix, :phoenix_live_view] do
        conn = get(conn, LayoutView.vendor_path(app))
        assert conn.status == 200
        assert get_resp_header(conn, "cache-control") == ["public, max-age=31536000, immutable"]
        assert conn.resp_body == File.read!(Application.app_dir(app, "priv/static/#{app}.min.js"))
      end
    end

    test "nothing else in the deps' priv/static is served", %{conn: conn} do
      vsn = Application.spec(:phoenix, :vsn)
      assert_error_sent 404, fn -> get(conn, "/vendor/#{vsn}/phoenix.js") end
    end

    # Else a cache could keep today's client under a future version's URL.
    test "no other version answers", %{conn: conn} do
      for path <- [
            "/vendor/9.9.9/phoenix_live_view.min.js?vsn=9.9.9",
            "/vendor/phoenix_live_view.min.js?vsn=9.9.9"
          ],
          do: assert_error_sent(404, fn -> get(conn, path) end)
    end

    test "loads only on session pages", %{conn: conn} do
      assert html_response(get(conn, "/"), 200) =~ LayoutView.vendor_path(:phoenix_live_view)
      refute html_response(get(conn, @tx_page), 503) =~ "/vendor/"
    end
  end

  describe "security headers" do
    test "are on session and sessionless pages", %{conn: conn} do
      for conn <- [get(conn, "/"), get(conn, @tx_page), get(conn, "/privacy.html")] do
        assert get_resp_header(conn, "content-security-policy") == [
                 "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
                   "img-src 'self'; font-src 'self'; connect-src 'self'; object-src 'none'; " <>
                   "base-uri 'none'; form-action 'self'; frame-ancestors 'self'"
               ]

        assert get_resp_header(conn, "referrer-policy") == ["same-origin"]
      end
    end
  end

  test "no page loads anything from another origin", %{conn: conn} do
    pages =
      Enum.map(@session_pages ++ ["/privacy.html"], &html_response(get(conn, &1), 200))

    # 200 or, on a cold cache, 503: the same shell either way.
    upgrades = get(conn, "/upgrades").resp_body

    for html <- [html_response(get(conn, @tx_page), 503), upgrades | pages] do
      for url <- fetched_urls(html),
          do: assert(url =~ ~r{^/[^/]} or url =~ ~r{^data:}, "loads #{url}")

      # The CSP blocks inline scripts, so a page may only have script files.
      refute html =~ ~r/<script(?![^>]*\ssrc=)[^>]*>/
    end
  end

  describe "one look" do
    test "every page gets app.css alone and the .zx body, with nothing to assign" do
      html =
        Phoenix.View.render_to_string(LayoutView, "root.html",
          conn: ZcashExplorerWeb.Endpoint,
          inner_content: ""
        )

      assert Regex.scan(~r/<link rel="stylesheet"/, html) |> length() == 1
      assert html =~ ~s(href="/css/app.css")
      assert html =~ ~s(<body class="zx">)
    end

    # Phase 12's two greps: `grep -rn legacy lib/` and `grep -rn '~L' lib/`.
    test "nothing in lib/ names the old stylesheet or uses the ~L sigil" do
      for path <- Path.wildcard("lib/**/*.{ex,eex,heex}"), text = File.read!(path) do
        refute text =~ "legacy", path
        refute text =~ "~L", path
      end

      refute File.exists?("priv/static/css/legacy.css")
    end
  end

  test "the old header-less routes moved for good", %{conn: conn} do
    moved = %{
      "/metrics/difficulty" => "/",
      "/metrics/block_count" => "/",
      "/metrics/blockchain_size" => "/",
      "/metrics/mempool_info" => "/",
      "/metrics/networksolps" => "/",
      "/index/recent_blocks" => "/",
      "/index/recent_transactions" => "/",
      "/live/raw_mempool" => "/mempool",
      "/live/orchard_pool" => "/pools",
      "/live/nodes" => "/nodes",
      "/vkdetails" => "/vk",
      "/blockchain-info-live" => "/upgrades",
      "/blockchain-info" => "/upgrades"
    }

    for {from, to} <- moved, do: assert(redirected_to(get(conn, from), 301) == to)
    # No redirect leads to another one.
    for {_from, to} <- moved, do: refute(Map.has_key?(moved, to))
  end

  # What the browser fetches on its own: scripts, images, and stylesheet,
  # preload, preconnect and icon links. Plain <a> links are not fetched.
  defp fetched_urls(html) do
    for [tag] <- Regex.scan(~r/<(?:script|img|link)\b[^>]*>/i, html),
        not String.starts_with?(tag, "<link") or
          tag =~ ~r/rel="(stylesheet|preload|preconnect|dns-prefetch|icon)"/,
        [_, url] <- Regex.scan(~r/\s(?:src|href)="([^"]*)"/, tag),
        do: url
  end
end
