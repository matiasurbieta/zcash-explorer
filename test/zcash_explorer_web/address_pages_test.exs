defmodule ZcashExplorerWeb.AddressPagesTest do
  @moduledoc """
  The shielded and unified address pages (Pages2, frames 8 and 9), rendered
  dead. Sapling's tag follows NU8's status in the cached metrics, as on Home.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.{AddressView, StubNode}

  @zs "zs1das2v8wedfwnkugaufv7zfzlnmmjwl4dq0grhx5whuy2l2efz4janalwpkrwv9kxfy9yjxdfgfy"
  @zc "zcU1Cd6zYyZCd2VJF8yKgmzjxdiiU1rgTTjEwoN1CGUWCziPkUTXUjXmX7TMqdMNsTfuiGN1jQoVN4kGxUR4sAPN4XZ7pxb"
  @nu8_pending %{"upgrades" => %{}}
  @nu8_active %{
    "upgrades" => %{
      "c8e71055" => %{"name" => "NU8", "activationheight" => 3_674_510, "status" => "active"}
    }
  }

  setup do
    on_exit(fn -> Cachex.del(:app_cache, "metrics") end)
  end

  defp title(html), do: Regex.run(~r{<title>(.*?)</title>}s, html) |> List.last() |> String.trim()

  defp v2_page(html) do
    assert html =~ ~s(<body class="zx">)
    refute html =~ "legacy.css"
    refute html =~ "<img"
    refute html =~ "atl="
  end

  # The QR path back into dark cells: each "Mx y.5hn" is a run of n.
  defp qr_cells(html) do
    [d] = Regex.run(~r{<svg class="qr"[^>]*>.*?<path d="([^"]+)"}, html, capture: :all_but_first)

    for [x, y, n] <- Regex.scan(~r/M(\d+) (\d+)\.5h(\d+)/, d, capture: :all_but_first),
        [x, y, n] = Enum.map([x, y, n], &String.to_integer/1),
        i <- x..(x + n - 1),
        into: MapSet.new(),
        do: {i, y}
  end

  defp matrix_cells(text) do
    %EQRCode.Matrix{matrix: rows} = EQRCode.encode(text)

    for {row, y} <- rows |> Tuple.to_list() |> Enum.with_index(),
        {1, x} <- row |> Tuple.to_list() |> Enum.with_index(),
        into: MapSet.new(),
        do: {x, y}
  end

  describe "shielded address" do
    test "the address, what is private, then the QR, pool and network; no node call", %{
      conn: conn
    } do
      StubNode.serve([])
      Cachex.put(:app_cache, "metrics", @nu8_pending)
      html = html_response(get(conn, "/address/" <> @zs), 200)

      v2_page(html)
      assert title(html) == "Shielded address zs1das2…dfgfy · Zcash Explorer"
      assert html =~ "<h1>Shielded address</h1>"
      refute html =~ ~s(class="eyebrow">Sapling)

      # 4-character chunks, eight to a line; the last line keeps its "fy".
      assert html =~
               ~s(<p class="mono hash"><span class="sr">Address </span><span class="hl"><span class="chunk">zs1d</span><span class="chunk">as2v</span>)

      assert html =~ ~s(<span class="chunk">xdfg</span><span class="chunk">fy</span></span></p>)
      assert length(Regex.scan(~r/<span class="hl">/, html)) == 3

      assert html =~
               ~s(<button type="button" class="btn btn-ghost btn-icon" data-copy="#{@zs}" aria-label="Copy address">)

      assert html =~ ~s(<button type="button" class="btn btn-secondary" data-copy="#{@zs}">)

      assert html =~
               ~s(<p class="standfirst">This address’s balance and transactions are private by design and cannot be looked up here.</p>)

      # The private sentence once, before the rail.
      [main, rail] = String.split(html, ~s(<aside class="ad-side"))
      assert main =~ "private by design"
      refute rail =~ "private by design"
      refute html =~ "Hidden by design"

      # The QR: inline, named, and exactly the encoder's dark modules.
      assert rail =~
               ~s(<svg class="qr" width="180" height="180" viewBox="-4 -4 45 45" role="img" aria-label="QR code for this shielded address" shape-rendering="crispEdges">)

      assert qr_cells(html) == matrix_cells(@zs)
      assert rail =~ ~s(<p class="small">Encodes the address only, no amount.</p>)

      assert rail =~
               ~s(<span class="tt mt" tabindex="0" aria-describedby="kt-pool"><span class="ad-pool"><span class="pool"><span class="sw p-sapling" aria-hidden="true"></span>Sapling</span><span class="tag tag-planned">Deposits close in NU8</span></span>)

      assert rail =~
               ~s(<b>Deposits close in NU8:</b> <span class="l">planned. From then on, value can leave the Sapling pool but no longer enter it.</span>)

      assert rail =~ "<div><dt>Network</dt><dd>Mainnet</dd></div>"
      refute_received {:rpc, _method, _params}
    end

    test "once NU8 is active, or its status unknown, Sapling has no tag", %{conn: conn} do
      for metrics <- [@nu8_active, nil] do
        if metrics,
          do: Cachex.put(:app_cache, "metrics", metrics),
          else: Cachex.del(:app_cache, "metrics")

        html = html_response(get(conn, "/address/" <> @zs), 200)
        refute html =~ "Deposits close"
        refute html =~ "kt-pool"

        assert html =~
                 ~s(<dd><span class="ad-pool"><span class="pool"><span class="sw p-sapling" aria-hidden="true"></span>Sapling</span></span></dd>)
      end
    end

    test "a Sprout address and a testnet Sapling one", %{conn: conn} do
      html = html_response(get(conn, "/address/" <> @zc), 200)

      assert html =~
               ~s(<span class="sw p-sprout dots" aria-hidden="true"></span>Sprout</span><span class="tag">Frozen since NU7</span>)

      assert html =~
               ~s(<b>Frozen since NU7:</b> <span class="l">value in the Sprout pool can no longer move.</span>)

      assert html =~ "<div><dt>Network</dt><dd>Mainnet</dd></div>"

      zt = "ztestsapling1" <> String.duplicate("qpzry9x8", 9) <> "qpz"
      html = html_response(get(conn, "/address/" <> zt), 200)
      assert html =~ ">Sapling</span>"
      assert html =~ "<div><dt>Network</dt><dd>Testnet</dd></div>"
    end

    test "a string that only starts like one is the 404, with no node call", %{conn: conn} do
      StubNode.serve([])

      for bad <- ["zs1", "zsfoo", "zs1" <> String.duplicate("b", 75), "zcU1Cd6"] do
        html = html_response(get(conn, "/address/" <> bad), 404)
        assert html =~ "<h1>Not found</h1>"
      end

      refute_received {:rpc, _method, _params}
    end
  end

  describe "unified address" do
    test "the address, what is private, its receivers, then the QR", %{conn: conn} do
      StubNode.serve([])
      Cachex.put(:app_cache, "metrics", @nu8_pending)
      ua = StubNode.ua()
      html = html_response(get(conn, "/ua/" <> ua), 200)

      v2_page(html)
      assert title(html) == "Unified address u1266j7…prmz0 · Zcash Explorer"
      assert html =~ "<h1>Unified address</h1>"
      assert length(Regex.scan(~r/<span class="hl">/, html)) == 7
      assert html =~ ~s(<span class="chunk">prmz</span><span class="chunk">0</span></span></p>)

      assert html =~
               ~s(<p class="standfirst">The balance and transactions of its shielded receivers are private by design and cannot be looked up here.</p>)

      # The count is the table's to give (rule 10).
      refute html =~ ~r/3 receivers|Two shielded/

      assert html =~ ~s(<h2 id="rx-h">The addresses it bundles</h2>)
      # the source under the table it backs
      assert html =~ ~r{</table>\s*<p class="prov">z_listunifiedreceivers</p>}

      # Orchard, Sapling, transparent, each with its mark, tag and Key text;
      # the transparent and Sapling receivers link to their pages.
      rows = Regex.scan(~r{<tr>\s*<th scope="row">.*?</tr>}s, html) |> List.flatten()
      assert length(rows) == 3
      [orchard, sapling, transparent] = rows
      r = StubNode.ua_receivers()

      assert orchard =~
               ~s(<span class="sw p-orchard hatch" aria-hidden="true"></span>Orchard</span><span class="tag">Spend-only since NU6.3</span>)

      assert orchard =~
               ~s(<b>Spend-only since NU6.3:</b> <span class="l">value can leave the Orchard pool but no longer enter it.</span>)

      assert orchard =~ ~s(<td><span class="mono">#{r["orchard"]}</span></td>)

      assert sapling =~ ~s(<span class="tag tag-planned">Deposits close in NU8</span>)

      assert sapling =~
               ~s(<td><a class="mono" href="/address/#{r["sapling"]}">#{r["sapling"]}</a></td>)

      assert transparent =~
               ~s(<span class="sw p-transparent" aria-hidden="true"></span>Transparent</span><span class="tag">Public</span>)

      assert transparent =~
               ~s(<b>Public:</b> <span class="l">anyone can see its balance and payments.</span>)

      assert transparent =~
               ~s(<td><a class="mono" href="/address/#{r["p2pkh"]}">#{r["p2pkh"]}</a></td>)

      [_main, rail] = String.split(html, ~s(<aside class="ad-side" aria-label="QR code">))
      assert rail =~ ~s(role="img" aria-label="QR code for this unified address")
      assert rail =~ ~s(viewBox="-4 -4 65 65")
      assert qr_cells(html) == matrix_cells(ua)
      assert_received {:rpc, "z_listunifiedreceivers", [^ua]}
    end

    test "after NU8, Sapling's receiver has no tag", %{conn: conn} do
      StubNode.serve([])
      Cachex.put(:app_cache, "metrics", @nu8_active)
      html = html_response(get(conn, "/ua/" <> StubNode.ua()), 200)
      refute html =~ "Deposits close"
      assert html =~ "Spend-only since NU6.3"
    end

    test "an address the node rejects is the 404", %{conn: conn} do
      StubNode.serve([])
      html = html_response(get(conn, "/ua/u1qqqq"), 404)
      assert html =~ "<h1>Not found</h1>"
    end
  end

  test "receivers/1: Pages2's order, p2sh as transparent, then any other kind" do
    assert AddressView.receivers(%{
             "p2sh" => "t3x",
             "orchard" => "u1o",
             "ironwood" => "u1i",
             "sapling" => nil
           }) == [{"orchard", "u1o"}, {"transparent", "t3x"}, {"ironwood", "u1i"}]
  end
end
