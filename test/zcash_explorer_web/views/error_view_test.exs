defmodule ZcashExplorerWeb.ErrorViewTest do
  @moduledoc """
  Pages2's error frames inside the shell: the unknown page, the search
  refusals and an unknown address, with their titles and headers. The stub
  node fails the test's assertions if a refusal reaches it.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.StubNode

  @csp "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
         "img-src 'self'; font-src 'self'; connect-src 'self'; object-src 'none'; " <>
         "base-uri 'none'; form-action 'self'; frame-ancestors 'self'"
  @vk "zxviews1q" <> String.duplicate("qpzry9x8", 30)

  defp header(headers, name), do: for({^name, value} <- headers, do: value)

  defp title(html), do: Regex.run(~r{<title>(.*?)</title>}s, html) |> List.last() |> String.trim()

  defp assert_shell(html) do
    assert html =~ ~s(<body class="zx">)
    assert html =~ ~s(<footer class="zx band ftr">)
    refute html =~ "legacy.css"
    # no session: no token, no LiveView
    refute html =~ "csrf-token"
    refute html =~ "/vendor/"
  end

  describe "an unknown path" do
    test "is the designed 404 in the shell, under the security headers", %{conn: conn} do
      {404, headers, html} = assert_error_sent(404, fn -> get(conn, "/stats") end)

      assert_shell(html)
      assert title(html) == "Not found · Zcash Explorer"
      assert html =~ ~s(<p class="eyebrow">Error 404</p>)
      assert html =~ "<h1>Not found</h1>"
      refute html =~ "nf-lead"
      assert html =~ ~s(<input id="nf-q" name="q" type="search")

      # the nav's pages
      for page <- ~w(blocks mempool pools upgrades api),
          do: assert(html =~ ~s(<a href="/#{page}">))

      assert header(headers, "content-security-policy") == [@csp]
      assert header(headers, "referrer-policy") == ["same-origin"]
      assert header(headers, "cache-control") == ["max-age=0, private, must-revalidate"]
    end

    test "asked for JSON stays JSON", %{conn: conn} do
      conn = put_req_header(conn, "accept", "application/json")
      {404, headers, body} = assert_error_sent(404, fn -> get(conn, "/stats") end)
      assert Jason.decode!(body) == "Not Found"
      assert header(headers, "content-security-policy") == [@csp]
    end
  end

  test "an error raised before the router still carries the headers", %{conn: conn} do
    {400, headers, html} = assert_error_sent(400, fn -> get(conn, "/search?q=%FF") end)

    assert header(headers, "content-security-policy") == [@csp]
    assert header(headers, "referrer-policy") == ["same-origin"]
    assert title(html) == "Bad request · Zcash Explorer"
    assert html =~ ~s(<p class="eyebrow">Error 400</p>)
  end

  test "the API answers under the same headers", %{conn: conn} do
    conn = get(conn, "/api/addr/hello")
    assert get_resp_header(conn, "content-security-policy") == [@csp]
    assert get_resp_header(conn, "referrer-policy") == ["same-origin"]
  end

  describe "input search does not recognize" do
    test "is Not recognized, with what was typed, escaped, and no node call", %{conn: conn} do
      StubNode.serve([])
      conn = get(conn, "/search?q=" <> URI.encode_www_form(~s(<b>"x"</b>)))
      html = html_response(conn, 404)

      refute_received {:rpc, _method, _params}
      assert_shell(html)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "content-security-policy") == [@csp]
      assert title(html) == "Not recognized · Zcash Explorer"
      assert html =~ ~s(<p class="eyebrow">Search · error 404</p>)
      assert html =~ "<h1>Not recognized</h1>"

      # the box holds the query; the table says what search takes
      refute html =~ "is not a block height"

      assert html =~ ~s(value="&lt;b&gt;&quot;x&quot;&lt;/b&gt;")
      refute html =~ "<b>"
    end

    test "lists the shapes search takes", %{conn: conn} do
      html = html_response(get(conn, "/search?q=xyz"), 404)

      for row <- [
            "Digits, like",
            "64 hex characters</th><td>Block or transaction",
            ~s(<span class="mono">tex1…</span></th><td>Transparent address),
            ~s(<span class="mono">zc…</span></th><td>Shielded address),
            ~s(<span class="mono">u1…</span>, <span class="mono">tu1…</span>, <span class="mono">zu1…</span></th><td>Unified address)
          ],
          do: assert(html =~ row)
    end

    test "on testnet, lists testnet's prefixes", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)

      Application.put_env(
        :zcash_explorer,
        Zcashex,
        Keyword.put(config, :zcash_network, "testnet")
      )

      html = html_response(get(conn, "/search?q=xyz"), 404)
      assert html =~ ~s(<span class="mono">textest1…</span></th><td>Transparent address)
      assert html =~ ~s(<span class="mono">zt…</span></th><td>Shielded address)

      assert html =~
               ~s(<span class="mono">utest1…</span>, <span class="mono">tutest1…</span>, <span class="mono">zutest1…</span></th><td>Unified address)

      refute html =~ ~s(<span class="mono">u1…</span>)
    end
  end

  describe "a pasted key" do
    test "is refused without a node call, naming only its prefix", %{conn: conn} do
      StubNode.serve([])
      conn = get(conn, "/search?q=" <> @vk)
      html = html_response(conn, 422)

      refute_received {:rpc, _method, _params}
      assert_shell(html)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert get_resp_header(conn, "content-security-policy") == [@csp]
      assert title(html) == "Search · Zcash Explorer"
      assert html =~ ~s(<p class="eyebrow">Error 422</p>)
      assert html =~ "<h1>Search</h1>"

      assert html =~
               ~s(<span class="mono">zxviews</span> is a Sapling viewing key, matched by its prefix. Search does not take keys, so it was not sent to the node.</span></div>)

      refute html =~ "Matched by its prefix"

      # the form starts empty and the key is nowhere on the page
      assert html =~
               ~s(<input id="key-q" name="q" type="search" autocomplete="off" spellcheck="false" placeholder="Height, txid or address">)

      refute html =~ "qpzry9x8"
    end

    test "in capitals or in quotes is refused too, never echoed", %{conn: conn} do
      StubNode.serve([])

      for q <- [String.upcase(@vk), ~s("#{@vk}")] do
        html = html_response(get(conn, "/search?q=" <> URI.encode_www_form(q)), 422)
        refute html =~ ~r/qpzry9x8/i
      end

      refute_received {:rpc, _method, _params}
    end

    test "typed into an address URL is refused the same way, without a node call", %{conn: conn} do
      StubNode.serve([])

      for path <- ["/address/" <> @vk, "/ua/uview1" <> String.duplicate("qpzry9x8", 30)] do
        conn = get(conn, path)
        html = html_response(conn, 422)
        assert get_resp_header(conn, "cache-control") == ["no-store"]
        assert title(html) == "Search · Zcash Explorer"
        refute html =~ "qpzry9x8"
      end

      for path <- ["/api/addr/" <> @vk, "/api/address/" <> @vk <> "/txs"] do
        refute get(conn, path).resp_body =~ "qpzry9x8"
      end

      refute_received {:rpc, _method, _params}
    end

    test "a spending key keeps its warning", %{conn: conn} do
      html = html_response(get(conn, "/search?q=secret-extended-key-main1qqqq"), 422)

      assert html =~
               ~s(<span class="mono">secret-extended-key-</span> is a Sapling spending key, matched by its prefix. Search does not take keys, so it was not sent to the node. Do not share it.)

      refute html =~ "main1qqqq"
    end
  end

  test "an address the node rejects is the designed 404", %{conn: conn} do
    Cachex.put(:app_cache, "metrics", %{"blocks" => 3_674_520})
    on_exit(fn -> Cachex.del(:app_cache, "metrics") end)
    bad = "t1SWupgUkHFbnM26qD55eix1XH7F11tyvG8"

    StubNode.serve([], [], nil, "No such transaction", nil, %{
      bad => "parse error: invalid Bech32 encoding"
    })

    html = html_response(get(conn, "/address/" <> bad), 404)

    assert_shell(html)
    assert title(html) == "Not found · Zcash Explorer"
    assert html =~ "<h1>Not found</h1>"
  end
end
