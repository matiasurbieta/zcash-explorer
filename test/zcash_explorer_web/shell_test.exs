defmodule ZcashExplorerWeb.ShellTest do
  @moduledoc """
  The v2.1 shell every page shares: header, status strip and footer. The strip
  reads only the warmers' cache; cached pages carry an empty strip shell that
  app.js fills from GET /strip.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.{LayoutView, Strip}

  @tip_time 1_797_215_869
  @tx_page "/transactions/" <> String.duplicate("ab", 32)

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  # Tip #3,674,520; 5 mempool txs of 53,925 B in all; 43 peers; the Dec 14
  # supply (28.85% shielded), with one pool given only as a float.
  defp warm(tip_time) do
    Cachex.put(:app_cache, "recent_blocks", [
      %{"height" => 3_674_520, "time" => tip_time},
      %{"height" => 3_674_519, "time" => tip_time - 6}
    ])

    sizes = [21_480, 14_512, 9_866, 5_035, 3_032]

    Cachex.put(
      :app_cache,
      "raw_mempool",
      for({s, i} <- Enum.with_index(sizes), do: %{"txid" => "#{i}", "info" => %{"size" => s}})
    )

    Cachex.put(:app_cache, "zcash_nodes", List.duplicate(%{}, 43))

    Cachex.put(:app_cache, "metrics", %{
      "chainSupply" => %{"chainValueZat" => 1_709_444_599_826_601},
      "valuePools" => [
        %{"id" => "transparent", "chainValueZat" => 1_207_984_858_905_016},
        %{"id" => "sprout", "chainValue" => 12_224.21094946},
        %{"id" => "sapling", "chainValueZat" => 25_615_418_115_235},
        %{"id" => "orchard", "chainValueZat" => 24_382_885_261_078},
        %{"id" => "lockbox", "chainValueZat" => 8_263_318_618_884},
        %{"id" => "ironwood", "chainValueZat" => 441_975_697_831_442}
      ]
    })
  end

  describe "Strip.current/1" do
    test "reads the figures from the cache" do
      warm(@tip_time)

      assert Strip.current(@tip_time + 36) == %{
               tip: 3_674_520,
               final: 3_674_421,
               time: "2026-12-14T02:37:49Z",
               age: 36,
               stale: false,
               mempool: %{count: 5, bytes: 53_925},
               shielded: "28.85%",
               peers: 43
             }
    end

    test "is stale once the tip is more than 10 minutes old" do
      warm(@tip_time)
      refute Strip.current(@tip_time + 600).stale
      assert Strip.current(@tip_time + 601).stale
    end

    test "is nil on a cold cache, and leaves out what the cache lacks" do
      assert Strip.current() == nil

      Cachex.put(:app_cache, "recent_blocks", [%{"height" => 50, "time" => @tip_time}])

      assert %{final: 0, mempool: nil, shielded: nil, peers: nil} =
               Strip.current(@tip_time)
    end
  end

  describe "GET /strip" do
    test "is the strip alone, public for 15s and without a cookie", %{conn: conn} do
      warm(System.os_time(:second) - 36)
      conn = get(conn, "/strip")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      refute html =~ "<header"
      assert html =~ ~r/^<div class="strip" data-strip-src="\/strip">/

      text = html |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")
      assert text =~ ~r/Tip #3,674,520 · 3\d s ago \(target 25 s\)/
      assert text =~ "Final up to #3,674,421"
      assert text =~ "Mempool 5 tx · 53.9 kB"
      assert text =~ "Shielded 28.85%"
      assert text =~ "43 peers"
      assert html =~ ~r/<time datetime="[^"]+Z" data-age="3\d">/
    end

    test "says the node may be behind when the tip is old", %{conn: conn} do
      warm(System.os_time(:second) - 720)
      html = html_response(get(conn, "/strip"), 200)

      assert html =~ ~s(<div class="strip stale")
      text = html |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

      assert text =~
               "The node may be behind: last block 12 min ago (target 25 s). Figures may be out of date."
    end

    test "is 204 and not cached on a cold cache", %{conn: conn} do
      conn = get(conn, "/strip")
      assert response(conn, 204) == ""
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end

  describe "the shell" do
    test "is on session pages and cached pages", %{conn: conn} do
      for html <- [html_response(get(conn, "/"), 200), html_response(get(conn, @tx_page), 404)] do
        assert html =~ ~s(<header class="zx band">)
        assert html =~ ~s(<a class="navlink" href="/blocks")
        assert html =~ ~s(<a class="navlink" href="/mempool")

        for path <- ~w(/broadcast /vk /payment-disclosure /nodes),
            do: assert(html =~ ~s(<a class="menu-item" href="#{path}">))

        assert html =~ ~s(<form class="search" role="search" action="/search">)
        assert html =~ ~s(name="q")
        assert html =~ ~s(<details class="menu prefs" name="menu">)
        assert html =~ "No accounts. No third-party requests."
        assert html =~ "Build <span class=\"mono\">#{LayoutView.build_sha()}</span>"
        refute html =~ "x-data"
      end
    end

    test "a cached page's strip is an empty shell, whatever the cache holds", %{conn: conn} do
      warm(System.os_time(:second) - 36)
      html = html_response(get(conn, @tx_page), 404)

      assert html =~ ~s(<div class="strip" data-strip-src="/strip"></div>)
      refute html =~ "3,674,5"
      refute html =~ "peers"
      refute html =~ "data-age"
    end

    test "marks the current section in the nav", %{conn: conn} do
      html = html_response(get(conn, "/mempool"), 200)
      assert html =~ ~s(<a class="navlink" href="/mempool" aria-current="page">)
      assert html =~ ~s(<a class="navlink" href="/blocks">)
      refute html_response(get(conn, "/"), 200) =~ "aria-current"
    end
  end

  describe "network and deployment" do
    test "a test network gets a Testnet tag and no viewing-key tool" do
      testnet = root(zcash_network: "testnet")
      assert testnet =~ ~s(<span class="tag">Testnet</span>)
      refute testnet =~ ~s(href="/vk")

      mainnet = root(zcash_network: "mainnet")
      refute mainnet =~ "Testnet"
      assert mainnet =~ ~s(href="/vk")
    end

    test "the onion line appears only when an address is configured" do
      refute root(be_onion_address: "") =~ "Onion service"

      html = root(be_onion_address: "abcdefghijklmnop.onion\n")

      assert html =~
               ~s(<a class="mono" href="http://abcdefghijklmnop.onion/">abcdefghijklmnop.onion</a>)

      assert html =~ ~s(data-copy="abcdefghijklmnop.onion")
    end
  end

  defp root(assigns) do
    Phoenix.View.render_to_string(
      LayoutView,
      "root.html",
      [conn: ZcashExplorerWeb.Endpoint, inner_content: ""] ++ assigns
    )
  end
end
