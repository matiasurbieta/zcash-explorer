defmodule ZcashExplorerWeb.PagesTest do
  @moduledoc """
  Dead renders of the pages that read only the warmers' cache. The warmers are
  off in tests (config/test.exs), so the cache is cold unless a test fills it:
  a cold cache is what a booting or resyncing node gives every visitor.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  @metrics %{
    "chain" => "main",
    "blocks" => 3_674_520,
    "size_on_disk" => 284_684_833_115,
    "difficulty" => 114_709_983.50297987,
    "chainSupply" => %{
      "chainValue" => 17_094_445.99826601,
      "chainValueZat" => 1_709_444_599_826_601
    },
    "valuePools" => [
      %{
        "id" => "transparent",
        "chainValue" => 12_079_848.58905016,
        "chainValueZat" => 1_207_984_858_905_016
      },
      %{"id" => "sprout", "chainValue" => 12_224.21094946, "chainValueZat" => 1_222_421_094_946},
      %{
        "id" => "sapling",
        "chainValue" => 256_154.18115235,
        "chainValueZat" => 25_615_418_115_235
      },
      %{
        "id" => "orchard",
        "chainValue" => 243_828.85261078,
        "chainValueZat" => 24_382_885_261_078
      },
      %{"id" => "lockbox", "chainValue" => 82_633.18618884, "chainValueZat" => 8_263_318_618_884},
      %{
        "id" => "ironwood",
        "chainValue" => 4_419_756.97831442,
        "chainValueZat" => 441_975_697_831_442
      }
    ]
  }

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  defp warm do
    Cachex.put(:app_cache, "metrics", @metrics)
    Cachex.put(:app_cache, "info", %{"build" => "v8.0.0"})

    Cachex.put(:app_cache, "raw_mempool", [
      %{
        "txid" => String.duplicate("ab", 32),
        "info" => %{
          "height" => 3_674_519,
          "time" => 1_797_215_840,
          "fee" => 0.0001,
          "size" => 2_345
        }
      }
    ])

    Cachex.put(:app_cache, "recent_blocks", [
      %{
        "height" => 3_674_520,
        "size" => 39_215,
        "hash" => String.duplicate("0", 64),
        "time" => 1_797_215_869,
        "tx_count" => 2,
        "kinds" => %{coinbase: 1, deshielding: 1},
        "txs" => [
          %{
            "txid" => String.duplicate("cd", 32),
            "kind" => :deshielding,
            "size" => 250,
            "summary" => ["70 ZEC left the Ironwood pool."]
          }
        ]
      }
    ])

    Cachex.put(:app_cache, "networksolps", 36_935_868_762)
    subsidy = Path.expand("../fixtures/block/getblocksubsidy_3674502.json", __DIR__)
    Cachex.put(:app_cache, "subsidy", {3_674_520, subsidy |> File.read!() |> Jason.decode!()})
    Cachex.put(:app_cache, "next_halving", {6_132_390, 26_041_666, 52_083_333})
  end

  describe "home" do
    test "renders on a cold cache", %{conn: conn} do
      assert html_response(get(conn, "/"), 200) =~ "Not available"
    end

    test "renders the warmers' values", %{conn: conn} do
      warm()
      conn = get(conn, "/")
      html = html_response(conn, 200)
      text = html |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

      # a session page: never stored by a shared cache
      refute get_resp_header(conn, "cache-control") |> Enum.any?(&(&1 =~ "public"))
      # the band: Home's own strip, the next block from the mempool, the lane
      assert html =~
               ~r/<div class="strip band( stale)?" data-live role="region" aria-label="Network status">/

      refute html =~ "data-strip-src"
      assert text =~ "Tip #3,674,520"
      assert text =~ "Next block 1 tx · 2,345 B"
      assert text =~ "0.1% of 2 MB · ≈ 25 s"
      assert html =~ ~s(<li id="lb-3674520" class="lane-blk lane-tip">)
      assert text =~ "#3,674,520Tip 2 tx · 39,215 B"
      assert text =~ "1 of 100 confirmations Coinbase, 1 deshielding"
      assert text =~ "… 98 more blocks inside the reorg window … Final up to #3,674,421"
      # the paper
      assert text =~ "28.85% of all ZEC is shielded: 4,931,964 of 17,094,446 ZEC."
      assert text =~ "Ironwood holds 89.6% of shielded ZEC."
      assert text =~ "Orchard 243,828.85261078ZEC 1.43%"
      assert text =~ "Inside the shielded 28.85%"
      assert text =~ "100.0% of transactions touched a shielded pool"
      assert html =~ String.duplicate("cd", 32)

      assert text =~
               "Deshielding 70 ZEC left the Ironwood pool. cdcd cdcd … cdcd #3,674,520 Confirmed 1 of 100"

      assert text =~ "0.52083333ZEC issued with every block"
      assert text =~ "#6,132,390"
      assert text =~ "36.94Gsol/s"
      assert text =~ "114,709,983.5"
      assert text =~ "284.7GB"
      assert text =~ "How to read this site"
      refute text =~ "All transactions"
      refute text =~ "Track the migration"
    end

    test "a reload on a warm cache asks the node nothing", %{conn: conn} do
      warm()
      ZcashExplorerWeb.StubNode.serve([])

      assert html_response(get(conn, "/"), 200)
      assert html_response(get(build_conn(), "/"), 200)
      refute_received {:rpc, _, _}
    end
  end

  describe "mempool" do
    test "renders on a cold cache", %{conn: conn} do
      assert html_response(get(conn, "/mempool"), 200)
    end

    test "renders the warmers' values", %{conn: conn} do
      warm()
      assert html_response(get(conn, "/mempool"), 200) =~ String.duplicate("ab", 32)
    end
  end

  # zebra keys its upgrades by consensus branch id; the replay node's stand-in
  # keys, like real ones, sort apart from the heights.
  @upgrades Map.new(
              [
                {"Overwinter", 347_500},
                {"Sapling", 419_200},
                {"Blossom", 653_600},
                {"Heartwood", 903_000},
                {"Canopy", 1_046_400},
                {"NU5", 1_687_104},
                {"NU6", 2_726_400},
                {"NU6.1", 3_146_400},
                {"NU6.2", 3_364_600},
                {"NU6.3", 3_428_143},
                {"NU7", 3_543_405}
              ],
              fn {name, h} ->
                {"replay-#{name}",
                 %{"name" => name, "activationheight" => h, "status" => "active"}}
              end
            )

  # Stand-in activation block times: each upgrade's date at 00:00 UTC.
  @activated %{
    347_500 => 1_529_971_200,
    419_200 => 1_540_771_200,
    653_600 => 1_576_022_400,
    903_000 => 1_594_857_600,
    1_046_400 => 1_605_657_600,
    1_687_104 => 1_653_955_200,
    2_726_400 => 1_732_320_000,
    3_146_400 => 1_763_942_400,
    3_364_600 => 1_780_444_800,
    3_428_143 => 1_785_196_800,
    3_543_405 => 1_793_923_200
  }

  @nu8 %{"name" => "NU8", "activationheight" => 3_700_000, "status" => "pending"}

  # The cache as the page reads it: no RPC call is left to make. The tip
  # #3,674,520 is from Dec 14 2026 02:37:49 UTC.
  defp warm_upgrades(extra \\ %{}) do
    Cachex.put(:app_cache, "metrics", Map.put(@metrics, "upgrades", Map.merge(@upgrades, extra)))
    Cachex.put(:app_cache, "recent_blocks", [%{"height" => 3_674_520, "time" => 1_797_215_869}])
    for {h, time} <- @activated, do: Cachex.put(:app_cache, "upgrade_time:#{h}", time)
    Cachex.put(:app_cache, "next_halving", {6_132_390, 26_041_666, 52_083_333})
  end

  defp text(html),
    do:
      html
      |> String.replace(~r/<[^>]+>/, " ")
      |> String.replace("&nbsp;", " ")
      |> String.replace(~r/\s+/, " ")

  defp row(html, name) do
    [row] = Regex.run(~r{<th scope="row">#{Regex.escape(name)}</th>.*?</tr>}s, html)
    text(row)
  end

  describe "GET /upgrades" do
    test "is v2, public for 15s and without a cookie", %{conn: conn} do
      warm_upgrades()
      conn = get(conn, "/upgrades")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      refute html =~ "legacy.css"
      assert html =~ ~s(<body class="zx">)
      assert html =~ ~s(<a class="navlink" href="/upgrades" aria-current="page">Upgrades</a>)
      # not a LiveView page: no "Live" in its strip
      assert html =~ ~s(<header class="zx band">)
    end

    test "is 503 and not cached on a cold cache, inside the shell", %{conn: conn} do
      conn = get(conn, "/upgrades")
      html = html_response(conn, 503)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert html =~ ~s(<header class="zx band">)
      assert text(html) =~ "Network upgrades Network upgrades Not available"
    end

    test "dates the upgrades by their blocks, and gives the next halving", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert row(html, "Overwinter") =~ "#347,500 Jun 26, 2018 Transaction expiry"
      assert html =~ ~s(<a href="/blocks/347500">#347,500</a>)
      assert html =~ ~s(<time datetime="2018-06-26T00:00:00Z" data-date>Jun 26, 2018</time>)
      assert row(html, "NU7") =~ "#3,543,405 Nov 6, 2026 25 s blocks"

      # The halving: its height, the subsidy now and after it, and the two
      # halvings before it at Canopy's and NU6's blocks.
      assert text(html) =~
               "Next halving derived # 6,132,390 Not #4,406,400: NU7 tripled the blocks per halving"

      assert text(html) =~ "≈ 2,457,870 blocks left · ≈ late Nov 2028 ≈ 25 s/block"
      assert text(html) =~ "Subsidy per block Now 0.52083333 ZEC After 0.26041666 ZEC"
      assert html =~ ~s(<span class="b" style="--w:50.0"><i></i></span>)
      assert text(html) =~ "1st · Canopy #1,046,400 Nov 18, 2020"
      assert text(html) =~ "2nd · NU6 #2,726,400 Nov 23, 2024"
      assert html =~ ~s(<tr class="fin"><th scope="row">2nd<span class="z"> · NU6</span></th>)
      assert row(html, "Next") =~ "# 6,132,390 ≈ late Nov 2028 at 25 s per block"
      assert text(html) =~ "NU7 before → after Activated at #3,543,405 on Nov 6, 2026"
    end

    test "heads the timeline with the latest year's activations", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~ "Timeline by height Three of the eleven activations landed in 2026"
      assert text(html) =~ ~r/getblockchaininfo.upgrades · 11 active · as of \d\d:\d\d:\d\d UTC/
      # the bracket under NU6.2 to NU7, and the tip's label with its date
      assert html =~ ~s(<span class="tl-yr" style="--x:84.24;--x2:88.717"></span>)
      assert html =~ ~s(<div class="lbl below tipl" style="--x:92.0">)
      assert html =~ ~s(<div class="lbl far next" style="--x:96">)

      # Without one activation's time the year can't be counted.
      Cachex.del(:app_cache, "upgrade_time:347500")
      html = html_response(get(conn, "/upgrades"), 200)
      assert text(html) =~ "Timeline by height Eleven activations by height"
      refute html =~ "tl-yr"
    end

    test "says Not available for what the node could not answer", %{conn: conn} do
      warm_upgrades()
      Cachex.del(:app_cache, "upgrade_time:347500")
      Cachex.put(:app_cache, "next_halving", {3_000_000, 26_041_666, 52_083_333})
      html = html_response(get(conn, "/upgrades"), 200)

      # The test node refuses every call.
      assert row(html, "Overwinter") =~ "#347,500 Not available Transaction expiry"
      assert text(html) =~ "Next halving derived Not available"
    end

    test "NU8 without a zebra height", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~
               "Eleven upgrades are active on mainnet. NU8 has no mainnet activation height yet."

      assert text(html) =~
               "Next upgrade NU8 · Height TBD Activation height not set on mainnet yet. Blocks left Not set NU8 height − tip ≈ Date Not set at 25 s per block"

      assert html =~ ~s(aria-disabled="true" aria-describedby="ics-note")
      assert row(html, "NU8") =~ "TBD TBD Draft Proposals listed above"
      assert html =~ ~s(<a href="#nu-h">Proposals listed above</a>)
      assert text(html) =~ "What NU8 proposes Draft ZIPs: the scope can change before activation."
      assert html =~ ~s(<a href="https://zips.z.cash/zip-0317">ZIP&nbsp;317</a>)
      refute html =~ "next.ics"
    end

    test "NU8 with a zebra height", %{conn: conn} do
      warm_upgrades(%{"replay-NU8" => @nu8})
      html = html_response(get(conn, "/upgrades"), 200)

      # 25,480 blocks at 25 s after the tip: Dec 21, 2026 11:34:29 UTC.
      assert text(html) =~
               "Eleven upgrades are active on mainnet. NU8 activates at #3,700,000, ≈ Dec 21, 2026 at 25 s per block."

      assert text(html) =~
               "Next upgrade NU8 · #3,700,000 zebra reports this activation height on mainnet. Blocks left 25,480"

      assert html =~ ~s(<a class="btn btn-secondary" href="/upgrades/next.ics">)
      refute html =~ "aria-disabled"
      assert html =~ ~s(<time datetime="2026-12-21T11:34:29Z" data-date>Dec 21, 2026</time>)
      assert row(html, "NU8") =~ "#3,700,000 ≈ Dec 21, 2026 at 25 s per block Draft"
      refute html =~ ~s(href="/blocks/3700000")
      # NU8 is the top height now, past the tip; its tick is dashed.
      assert html =~ ~s(<div class="lbl far next" style="--x:92.0">)
      refute html =~ "Axis break"
    end

    test "NU8 active", %{conn: conn} do
      warm_upgrades(%{
        "replay-NU8" => %{@nu8 | "activationheight" => 3_600_000, "status" => "active"}
      })

      Cachex.put(:app_cache, "upgrade_time:3600000", 1_795_800_000)
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~ "Twelve upgrades are active on mainnet. Timeline by height"
      refute html =~ "Next upgrade"
      refute html =~ "NU8 has"
      refute html =~ "NU8 proposes"
      assert row(html, "NU8") =~ "#3,600,000 Nov 27, 2026 See the ZIP index for NU8"
      assert text(html) =~ "Four of the twelve activations landed in 2026"
    end

    test "shows the peer count from the cache, and leaves it out when cold", %{conn: conn} do
      warm_upgrades()
      refute html_response(get(conn, "/upgrades"), 200) =~ "peers connected"

      Cachex.put(:app_cache, "zcash_nodes", List.duplicate(%{}, 43))
      html = html_response(get(conn, "/upgrades"), 200)
      assert text(html) =~ "Peers 43 peers connected getpeerinfo · count only"
    end

    test "labels testnet amounts TAZ, and lists no mainnet halvings", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)
      testnet = Keyword.put(config, :zcash_network, "testnet")
      Application.put_env(:zcash_explorer, Zcashex, testnet)
      warm_upgrades()
      text = tx_text(html_response(get(conn, "/upgrades"), 200))

      assert text =~ "Subsidy per block Now 0.52083333 TAZ After 0.26041666 TAZ"
      assert text =~ "1.56250000 TAZ"
      assert text =~ "TAZ/day at 75 s"
      refute text =~ "ZEC"
      refute text =~ "1st · Canopy"
      refute text =~ "Not #4,406,400"
    end
  end

  describe "GET /upgrades.csv" do
    test "is the table's rows, public for 15s and without a cookie", %{conn: conn} do
      warm_upgrades(%{"replay-NU8" => @nu8})
      conn = get(conn, "/upgrades.csv")
      body = response(conn, 200)

      assert get_resp_header(conn, "content-type") == ["text/csv; charset=utf-8"]

      assert get_resp_header(conn, "content-disposition") == [
               ~s(attachment; filename="zcash-network-upgrades.csv")
             ]

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []

      lines = String.split(body, "\r\n", trim: true)
      assert length(lines) == 13
      assert hd(lines) == "upgrade,height,status,activation_time_utc,estimated_time_utc"
      assert Enum.at(lines, 1) == "Overwinter,347500,active,2018-06-26T00:00:00Z,"
      assert List.last(lines) == "NU8,3700000,scheduled,,2026-12-21T11:34:29Z"
    end

    test "lists NU8 without a height, and is 503 and not cached on a cold cache", %{conn: conn} do
      conn = get(conn, "/upgrades.csv")
      assert response(conn, 503)
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      warm_upgrades()
      body = response(get(build_conn(), "/upgrades.csv"), 200)
      assert String.ends_with?(body, "NU8,,not scheduled,,\r\n")
    end
  end

  describe "GET /key" do
    test "is the Key, public for 15s and without a cookie", %{conn: conn} do
      conn = get(conn, "/key")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      assert text(html) =~ "Key How to read this site The same marks and lines on every page."

      for group <- ["Pools", "Transaction kinds", "Marks", "Lines"],
          do: assert(html =~ ~s(<h3 class="eyebrow">#{group}</h3>))

      # the seven kind glyphs, 36 by 24
      assert length(Regex.scan(~r/<svg class="glyph" width="36" height="24"/, html)) == 7

      # as every v2 board draws Sapling: dashed, a planned change
      assert html =~
               ~s(<span class="key-n">Sapling</span><span class="tag tag-planned">Deposits close in NU8</span>)
    end
  end

  describe "broadcast" do
    test "starts with an empty textarea", %{conn: conn} do
      assert html_response(get(conn, "/broadcast"), 200) =~
               ~r{<textarea id="broadcast"[^>]*></textarea>}
    end

    test "sends the pasted hex without its surrounding whitespace", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      post(conn, "/broadcast", %{"tx-hex" => "  0400008085202f89\r\n"})
      assert_received {:rpc, "sendrawtransaction", ["0400008085202f89"]}
    end

    test "a tx-hex that is not a string is sent empty, not a 500", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      assert html_response(post(conn, "/broadcast", %{"tx-hex" => ["00"]}), 200)
      assert_received {:rpc, "sendrawtransaction", [""]}
    end
  end

  describe "block list (/blocks and /api/v1/blocks)" do
    setup do
      Cachex.put(:app_cache, "metrics", @metrics)
      :ok
    end

    # getblock(h, 1) for #3,674,500 to the tip, #3,674,520, but `missing`
    defp chain(missing \\ nil) do
      for h <- 3_674_500..3_674_520, h != missing do
        %{
          "height" => h,
          "hash" => h |> Integer.to_string(16) |> String.pad_leading(64, "0"),
          "time" => 1_797_215_869 - (3_674_520 - h) * 75,
          "size" => 1_000,
          "difficulty" => 1.0,
          "confirmations" => 3_674_521 - h,
          "tx" => ["ab"]
        }
      end
    end

    defp rpc_count(method, params) do
      receive do
        {:rpc, ^method, ^params} -> 1 + rpc_count(method, params)
      after
        0 -> 0
      end
    end

    test "lists every block" do
      ZcashExplorerWeb.StubNode.serve([], chain())

      html = html_response(get(build_conn(), "/blocks"), 200)
      for h <- 3_674_500..3_674_520, do: assert(html =~ ~s(href="/blocks/#{h}"))

      %{"blocks" => blocks} = json_response(get(build_conn(), "/api/v1/blocks"), 200)
      assert Enum.map(blocks, & &1["height"]) == Enum.to_list(3_674_520..3_674_501//-1)
    end

    test "a block the node does not give, asked twice, is a 503 that nothing caches" do
      ZcashExplorerWeb.StubNode.serve([], chain(3_674_510))

      conn = get(build_conn(), "/blocks")
      assert html_response(conn, 503) =~ "<h1>Not available</h1>"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert rpc_count("getblock", ["3674510", 1]) == 2
      assert Cachex.get(:app_cache, "block_headers:3674500:3674520") == {:ok, nil}

      conn = get(build_conn(), "/api/v1/blocks")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert Cachex.get(:app_cache, "block_headers:3674501:3674520") == {:ok, nil}
    end

    test "with no tip known (node down, cache cold) the page is a 503 too", %{conn: conn} do
      Cachex.del(:app_cache, "metrics")
      conn = get(conn, "/blocks")
      assert html_response(conn, 503) =~ "This node did not answer."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "heights above the tip are not mined yet: left out, asked once, kept 15 s" do
      ZcashExplorerWeb.StubNode.serve([], chain())

      %{"blocks" => blocks} =
        json_response(get(build_conn(), "/api/v1/blocks?before=3674526"), 200)

      assert Enum.map(blocks, & &1["height"]) == Enum.to_list(3_674_520..3_674_506//-1)
      assert rpc_count("getblock", ["3674521", 1]) == 1
      assert {:ok, ttl} = Cachex.ttl(:app_cache, "block_headers:3674506:3674525")
      assert ttl in 1..15_000
    end

    test "a height above the tip but below a block the node gave is a hole: 503" do
      # the metrics warmer last saw #3,674,518; the node is already at #3,674,520
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "blocks", 3_674_518))
      ZcashExplorerWeb.StubNode.serve([], chain(3_674_519))

      conn = get(build_conn(), "/api/v1/blocks?before=3674521&limit=5")
      assert %{"error" => "unavailable"} = json_response(conn, 503)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a listing that failed whole (node down) is not asked again" do
      ZcashExplorerWeb.StubNode.serve([], [])

      assert json_response(get(build_conn(), "/api/v1/blocks"), 503)
      assert rpc_count("getblock", ["3674510", 1]) == 1
    end
  end

  describe "GET /upgrades/next.ics" do
    test "is 404 and not cached when nothing is scheduled", %{conn: conn} do
      warm_upgrades()
      conn = get(conn, "/upgrades/next.ics")
      assert response(conn, 404)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "is one event at the estimated time", %{conn: conn} do
      warm_upgrades(%{"replay-NU8" => @nu8})
      conn = get(conn, "/upgrades/next.ics")
      body = response(conn, 200)

      assert get_resp_header(conn, "content-type") == ["text/calendar; charset=utf-8"]
      assert get_resp_header(conn, "content-disposition") == [~s(attachment; filename="NU8.ics")]
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]

      # Every line ends in CRLF.
      assert String.ends_with?(body, "\r\n")
      refute body =~ ~r/[^\r]\n/

      assert String.split(body, "\r\n", trim: true) == [
               "BEGIN:VCALENDAR",
               "VERSION:2.0",
               "PRODID:-//Zcash Explorer//Network upgrades//EN",
               "BEGIN:VEVENT",
               "UID:NU8-3700000@localhost",
               "DTSTAMP:20261214T023749Z",
               "DTSTART:20261221T113429Z",
               "DTEND:20261221T123429Z",
               "SUMMARY:NU8 activates at #3\\,700\\,000",
               "DESCRIPTION:Estimated at 25 s per block from block #3\\,674\\,520.",
               "END:VEVENT",
               "END:VCALENDAR"
             ]
    end

    test "is the lowest scheduled upgrade when zebra lists more", %{conn: conn} do
      nu9 = %{@nu8 | "name" => "NU9", "activationheight" => 4_200_000}
      warm_upgrades(%{"replay-NU9" => nu9, "replay-NU8" => @nu8})
      body = response(get(conn, "/upgrades/next.ics"), 200)
      assert body =~ "\r\nSUMMARY:NU8 activates at #3\\,700\\,000\r\n"
    end
  end

  # Transactions as zebra answers getrawtransaction, from the fixtures. They
  # were captured at a later tip: dfed0591 (#3,674,455) has 1,731 confirmations.
  @fixtures Path.expand("../fixtures/tx", __DIR__)
  @dfed "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"
  @coinbase "2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789"
  @transparent "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d"

  defp tx(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  # In the mempool zebra leaves out the block fields; in a block a reorg took
  # off the best chain it answers height -1 and 0 confirmations.
  defp pending(tx),
    do:
      tx
      |> Map.drop(~w(height confirmations blockhash time blocktime))
      |> Map.put("in_active_chain", false)

  defp replaced(tx),
    do:
      tx
      |> Map.drop(~w(time blocktime))
      |> Map.merge(%{"height" => -1, "confirmations" => 0, "in_active_chain" => false})

  # The muted trailing zeros and height signs join their numbers again, and a
  # count's no-break space is a space.
  defp tx_text(html),
    do:
      html
      |> String.replace(~r{<span class="z">([^<]*)</span>}, "\\1")
      |> String.replace(" ", " ")
      |> String.replace("&#39;", "'")
      |> String.replace("&amp;", "&")
      |> text()

  defp tx_page(conn, txid, status) do
    conn = get(conn, "/transactions/#{txid}")
    {conn, html_response(conn, status)}
  end

  # A part of the page, by the class its element opens with.
  defp part(html, class) do
    [_, rest] = String.split(html, ~s(class="#{class}"), parts: 2)
    rest
  end

  describe "GET /transactions/:txid" do
    test "confirming: the v2 Transaction board, cached for 15s", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([tx(@dfed) |> Map.put("confirmations", 66)])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      refute html =~ "legacy.css"
      refute html =~ "/vendor/"
      assert html =~ "<title>Transaction #{@dfed} · Zcash Explorer</title>"
      text = tx_text(html)

      # The head: crumb, stamps, H1, the txid in two lines of 8 with copy, Raw JSON, the lead.
      assert text =~
               "Blocks #3,674,455 Transaction Deshielding Confirmed 66 of 100 v6 536,254 B Transaction " <>
                 "Transaction id dfed 0591 caed ec1e 2b19 0555 b0d1 781e b386 bbcd 0584 4916 5cbd 48c8 c49f 1973 " <>
                 "Copy txid Raw JSON Print receipt " <>
                 "Deshielding: 70.00000000 ZEC left the Ironwood pool to 1 transparent output. The shielded sender stays private. " <>
                 "66 of 100 confirmations · final in ≈ 14 min at 25 s per block"

      assert html =~ ~s(data-copy="#{@dfed}")

      assert html =~
               ~s(<a class="btn btn-ghost raw" href="/transactions/#{@dfed}/raw">Raw JSON</a>)

      assert html =~ ~s(<button type="button" class="btn btn-ghost print" data-print>)

      # The rail: block, mined (UTC clock and weekday), size, version, Times in.
      assert text =~
               "Block #3,674,455 Mined 02:11:33 UTC Mon, Dec 14, 2026 Size 536,254 B Version 6 Times in Local UTC Unix"

      assert html =~
               ~s(<time class="num" datetime="2026-12-14T02:11:33Z" data-clock>02:11:33 UTC</time>)

      assert html =~ ~s(<time class="day" datetime="2026-12-14T02:11:33Z" data-day>)
      assert html =~ ~s(<input class="sr" type="radio" name="time-in" value="utc" checked>)

      # The stepper: Mined, Confirming with the 100-tick rail, Final; no Seen.
      assert text =~
               "Mined in #3,674,455 65 blocks below the tip #3,674,520 Mined #3,674,455 " <>
                 "Confirming 66 of 100 34 blocks more to Final Confirming: 66 of 100 " <>
                 "Final in 34 blocks (≈ 14 min at 25 s per block) when the tip reaches #3,674,554 Final : in 34 blocks"

      assert html =~
               ~s(aria-valuenow="66" aria-valuetext="66 of 100 confirmations, final in 34 blocks" style="--n:66")

      refute text =~ "Seen"

      assert text =~
               "Public on chain Recipient t1SWupg…tyvG9 Amount 70.00000000 ZEC Fee derived 0.00170000 ZEC " <>
                 "Pool Ironwood net valueBalance 70.00170000 ZEC out"

      assert html =~
               ~s(<a class="mono" href="/address/t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9" title="t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9">)

      # Hidden by design, with the seal tape, at every width.
      assert html =~ ~s(<div class="tape hatch" aria-hidden="true"></div>)

      assert text =~
               "Hidden by design Shielded senders, amounts and memos never leave the pool. Nothing here is estimated. " <>
                 "Sender(s) Hidden by design Notes spent Hidden by design Memo Hidden by design " <>
                 "Amounts inside the pool Hidden by design"

      assert text =~
               "Deshielding: shielded in → public out Hidden by design derived computed by this explorer " <>
                 "What this means From here on the 70 ZEC is public"

      assert text =~
               "Fee derived 0.00170000 ZEC 170,000 zats Transparent inputs − transparent outputs + the pools' " <>
                 "value balances. Since NU7, 40% goes to the miner and 60% is removed from supply (ZIP 235)."

      # The flow: the board's heading and its drawing, the table and the definitions.
      assert text =~
               "Flow 70 ZEC came out of Ironwood; the inside stays sealed " <>
                 "getrawtransaction · vout + Ironwood valueBalance · widths to scale"

      assert html =~ ~s(d="M752 126C848 126 848 126 944 126V174C848 174 848 174 752 174Z")
      assert html =~ ~s(<path class="fl-fee" d="M752 222C848 222 848 238 944 238">)
      assert html =~ "169 actions · amounts hidden"
      assert html =~ "→ 40% miner · 60% removed"
      assert text =~ "Show as table"
      assert text =~ "Ironwood pool, net valueBalance In 70.00170000"
      assert text =~ "Data & definitions"
      refute html =~ ".csv"

      # The details: in-page tabs, the Overview with its toggletips, Advanced, Reproduce.
      assert text =~ "Overview Inputs & outputs 0 → 1 Pools 1 Reproduce Raw"
      assert html =~ ~s(<a class="on" href="#overview">Overview</a>)

      assert text =~
               "Confirmations i 100 confirmations make a transaction Final here: zebra can roll back at most 99 blocks. " <>
                 "Confirmed 66 of 100 Final in 34 blocks (≈ 14 min at 25 s per block)"

      assert text =~
               "Time i Block time as the miner set it in the block header. Mon, Dec 14, 2026 · 02:11:33 UTC"

      assert text =~
               "Version i The transaction format decides which pools' parts it can carry. 6 the shielded part sits in the Ironwood bundle (NU6.3)"

      assert text =~ "Expiry height i Expiry height past it"
      assert text =~ "#3,674,574 after this height an unmined copy is dropped"
      assert text =~ "Ironwood Active since NU6.3"
      assert html =~ ~s(<details class="adv" data-advanced>)
      # The trimmed fixture keeps no proofs or signatures, so Advanced names none.
      assert html =~ ~s(Advanced<span class="z">versiongroupid · expiryheight</span>)

      assert html =~ ~s(<span class="s">"#{@dfed}"</span>)
      assert html =~ ~s(<a class="s" href="/transactions/#{@dfed}/raw">)
      assert html =~ ~s(href="https://blockchair.com/zcash/transaction/#{@dfed}" rel="noreferrer")

      # MobileTx's tab bar, as in-page links.
      assert part(html, "tabbar band") =~ ~r{href="#top".*href="#flow".*href="#raw"}s
      refute html =~ "data-age"
      refute html =~ "SAMPLE"
    end

    test "final: the gold Final stamp and UTC only, cached for a day", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([tx(@dfed)])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      text = tx_text(html)
      assert text =~ "Deshielding Final v6 536,254 B"

      assert text =~
               "Mined in #3,674,455 Dec 14, 2026, 02:11:33 UTC Mined #3,674,455 " <>
                 "Confirming Past the reorg window zebra can roll back at most 99 blocks Past the reorg window " <>
                 "Final Final since the tip reached #3,674,554 Final " <>
                 "Final = 100 confirmations: zebra can roll back at most 99 blocks."

      assert html =~ ~s(<span class="stamp stamp-final">)
      refute html =~ ~s(role="meter")

      # Nothing that changes while it is cached for a day.
      for changing <- [
            "of 100",
            "Confirmed",
            " ago",
            "data-age",
            "≈",
            "below the tip",
            "blocks more"
          ],
          do: refute(html =~ changing, "a final page says #{changing}")
    end

    test "pending: in the mempool until its expiry height, cached for 5s", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([pending(tx(@dfed))])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=5"]
      text = tx_text(html)
      assert text =~ "Mempool Transaction Deshielding Pending · expires #3,674,574 v6"
      assert text =~ "Block Not mined yet Size 536,254 B Version 6"
      assert text =~ "Mined Pending · expires at #3,674,574 in this node's mempool"
      refute html =~ "<time"
      refute html =~ "Times in"
      refute html =~ ~s(role="meter")
    end

    test "replaced by reorg: found only off the best chain", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([replaced(tx(@dfed))])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert html =~ ~s(<span class="stamp stamp-warn">Replaced by reorg</span>)
      assert tx_text(html) =~ "Block Not in the best chain"
      refute html =~ ~s(href="/blocks/)
      refute html =~ "40% miner"
    end

    test "a coinbase pays no fee, hides nothing, and its flow starts at the new coins", %{
      conn: conn
    } do
      # The node has no getblocksubsidy here, so the lead gives the total only.
      ZcashExplorerWeb.StubNode.serve([tx(@coinbase) |> Map.put("confirmations", 19)])
      {_conn, html} = tx_page(conn, @coinbase, 200)
      text = tx_text(html)

      assert text =~ "Coinbase: 0.45882094 ZEC paid out at #3,674,502."
      # 81 blocks to go at 25 s: 33.75 min, to the nearest minute
      assert text =~ "19 of 100 confirmations · final in ≈ 34 min at 25 s per block"
      # the miner's own words, as the block page will show them
      assert text =~
               "Coinbase text self-declared 🌸 Mined by milledgeville " <>
                 "whoever mines a block may write anything here; nothing checks it"

      assert text =~ "Amount 0.45882094 ZEC Fee derived No fee"
      assert text =~ "Fee derived No fee A coinbase collects the block's fees; it pays none."
      refute text =~ "Hidden by design"
      refute html =~ ~s(class="tape)
      assert text =~ "Flow 0.45882094 ZEC paid out to 2 outputs"
      assert html =~ ~s(<text class="fl-h" x="0" y="16">New coins</text>)
      assert html =~ "Coinbase · new coins and fees"
      assert text =~ "Pools touched i"
      assert text =~ "None transparent only"
      assert html =~ ~s(Advanced<span class="z">versiongroupid · expiryheight</span>)
    end

    test "transparent: inputs resolved through their funding transactions", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([
        tx(@transparent),
        tx("funding_ed1a7cb9c3b031df4e33db15f903d2ec77bf8cc4b681a417d35bd4a1699af654"),
        tx("funding_eabaf621a01376497f5bef022982cea95f2e43efebed8f81ba57c1b44667238f")
      ])

      {_conn, html} = tx_page(conn, @transparent, 200)
      text = tx_text(html)

      assert text =~ "Amount 0.03034541 ZEC Fee derived 0.00020700 ZEC"
      assert text =~ "No expiry"
      refute text =~ "Hidden by design"
      assert text =~ "Flow 0.03034541 ZEC moved in the open, from 1 input to 1 output"
      assert html =~ "everything here is public"
      # Every input and output in the table, each linking to its address.
      assert html =~ ~s(<a class="mono" href="/address/t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F">)
      assert text =~ "Node Side Amount (ZEC)"
    end

    test "Sapling parts with a zero value balance (the old labels' 500) render", %{conn: conn} do
      sapling =
        tx(@transparent)
        |> Map.merge(%{
          "vShieldedSpend" => [%{}],
          "vShieldedOutput" => [%{}],
          "valueBalanceZat" => 0
        })

      ZcashExplorerWeb.StubNode.serve([sapling])
      {_conn, html} = tx_page(conn, @transparent, 200)
      text = tx_text(html)

      assert text =~ "Mixed: 1 transparent input and 1 output plus a shielded part in Sapling."
      assert text =~ "Fee derived Not available Pool Sapling net valueBalance 0.00000000 ZEC"
      assert html =~ "1 spend and 1 output · amounts hidden"
      assert html =~ "Net public valueBalance: no change"
    end

    test "not found: Pages2's frame inside the shell, with the id and a way back, never cached",
         %{
           conn: conn
         } do
      ZcashExplorerWeb.StubNode.serve([])
      {conn, html} = tx_page(conn, @dfed, 404)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert html =~ ~s(<body class="zx">)
      assert html =~ ~s(<header class="zx band">)
      assert html =~ "<title>Transaction not found · Zcash Explorer</title>"

      assert text(html) =~
               "Transaction · error 404 Transaction not found Searched for dfed 0591 caed ec1e 2b19 0555 b0d1 781e " <>
                 "b386 bbcd 0584 4916 5cbd 48c8 c49f 1973 " <>
                 "No transaction with this id is in the chain or in this node’s mempool."

      assert html =~
               ~s(<form class="nf-search" role="search" aria-label="Search again" action="/search">)

      assert html =~ ~r{<a class="btn btn-ghost" href="/">.*Home</a>}s
    end

    test "node down: 503 and not cached, saying nothing about the transaction", %{conn: conn} do
      # No stub node: the test node refuses the connection.
      {conn, html} = tx_page(conn, @dfed, 503)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert html =~ "<title>Transaction not available · Zcash Explorer</title>"

      assert text(html) =~
               "Transaction · error 503 Not available Looked up dfed 0591 caed ec1e 2b19 0555 b0d1 781e " <>
                 "b386 bbcd 0584 4916 5cbd 48c8 c49f 1973 This node did not answer"

      refute html =~ "not found"
      assert html =~ ~s(<a class="btn btn-secondary" href="/transactions/#{@dfed}">Try again</a>)

      conn = get(build_conn(), "/transactions/#{@dfed}/raw")
      assert conn.status == 503
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "the raw route is 404 only for a transaction the node does not have", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/transactions/#{@dfed}/raw")

      assert conn.status == 404
      assert conn.resp_body =~ "No such mempool or main chain transaction"
    end

    test "a final page whose inputs the node could not resolve is not kept for a day", %{
      conn: conn
    } do
      # The funding transaction is missing, so the sender and the fee are unknown.
      ZcashExplorerWeb.StubNode.serve([tx(@transparent)])
      {conn, html} = tx_page(conn, @transparent, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert tx_text(html) =~ "Fee derived Not available"
    end

    test "a test network's coin is TAZ in every sentence, and ZIP 235 is not assumed", %{
      conn: conn
    } do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)

      Application.put_env(
        :zcash_explorer,
        Zcashex,
        Keyword.put(config, :zcash_network, "testnet")
      )

      ZcashExplorerWeb.StubNode.serve([tx(@dfed) |> Map.put("confirmations", 66)])
      {_conn, html} = tx_page(conn, @dfed, 200)
      text = tx_text(html)

      assert text =~ "Deshielding: 70.00000000 TAZ left the Ironwood pool"
      assert text =~ "From here on the 70 TAZ is public"
      assert text =~ "Flow 70 TAZ came out of Ironwood"
      assert html =~ ~s(<meta name="description" content="Deshielding: 70.00000000 TAZ left)
      refute text =~ "ZEC"
      refute text =~ "ZIP 235"
      refute html =~ "40% miner"
    end

    test "every transaction fixture renders, in its kind's words", %{conn: conn} do
      txs =
        for path <- Path.wildcard(Path.join(@fixtures, "*.json")),
            do: path |> File.read!() |> Jason.decode!()

      ZcashExplorerWeb.StubNode.serve(txs)

      for tx <- txs, tx["vin"] || tx["vout"] do
        {_conn, html} = tx_page(conn, tx["txid"], 200)
        text = tx_text(html)
        kind = ZcashExplorer.Transactions.Kind.of(tx)

        assert text =~ ZcashExplorer.Transactions.Kind.label(kind), tx["txid"]

        assert text =~
                 ZcashExplorer.Transactions.Summary.flow_title(tx)
                 |> String.replace("\u00A0", " ")

        assert html =~ ~s(<p class="standfirst tx-lead">)
      end
    end

    test "only a txid's shape reaches the node, and nothing else is printed back", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      {conn, html} = tx_page(conn, "zxviews1qqqqqqqq", 404)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      refute_received {:rpc, _method, _params}
      refute html =~ "zxviews"
      refute html =~ "Searched for"
    end
  end

  # Block #3,674,502 as zebra answers getblock 1 (its transactions, the
  # funding transactions its transparent inputs spend, the subsidy) and its
  # neighbours, with 2 transactions each.
  @block_fixtures Path.expand("../fixtures/block", __DIR__)
  @block_hash "000000000023191e34cda8a1889f5d459b56b48f66affa82a07152e73b25dd32"
  @prev_hash "000000000058850f95659337bb8e9022a524234e82468f17e53e2a39910cf0d4"
  @next_hash "00000000003fc3506d03d02f78346b6e1bf2c92ed54d31f355c8b2b038ef0dcf"

  defp block_fixture(name),
    do: Path.join(@block_fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  defp serve_block(block, opts \\ []) do
    n = block["confirmations"]

    neighbours = [
      %{
        "height" => 3_674_501,
        "hash" => @prev_hash,
        "time" => 1_797_215_370,
        "tx" => ["a", "b"],
        "confirmations" => n + 1
      },
      %{
        "height" => 3_674_503,
        "hash" => @next_hash,
        "time" => 1_797_215_460,
        "tx" => ["c", "d"],
        "confirmations" => n - 1
      }
    ]

    txs =
      Keyword.get_lazy(opts, :txs, fn ->
        for(id <- block_fixture("getblock_3674502")["tx"], do: tx(id)) ++
          [
            tx("funding_ed1a7cb9c3b031df4e33db15f903d2ec77bf8cc4b681a417d35bd4a1699af654"),
            tx("funding_eabaf621a01376497f5bef022982cea95f2e43efebed8f81ba57c1b44667238f")
          ]
      end)

    subsidy = Keyword.get(opts, :subsidy, block_fixture("getblocksubsidy_3674502"))
    neighbours = Enum.take(neighbours, Keyword.get(opts, :neighbours, 2))
    ZcashExplorerWeb.StubNode.serve(txs, [block | neighbours], subsidy)
  end

  defp block(confirmations),
    do: block_fixture("getblock_3674502") |> Map.put("confirmations", confirmations)

  defp block_page(conn, id, status) do
    conn = get(conn, "/blocks/#{id}")
    {conn, html_response(conn, status)}
  end

  describe "GET /blocks/:hash" do
    test "confirming: the v2 Block board, cached for 15s", %{conn: conn} do
      serve_block(block(19))
      {conn, html} = block_page(conn, 3_674_502, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      refute html =~ "legacy.css"
      # The full height, for explorer-check.
      assert html =~ "<title>Block 3674502 · Zcash Explorer</title>"
      # The transactions by the hash getblock 1 gave, not by the height asked.
      assert_received {:rpc, "getblock", [@block_hash, 2]}
      text = tx_text(html)

      # The head: status, H1, the lead, the hash with copy, the time, the neighbours.
      assert text =~
               "Confirmed 19 of 100 final in 81 blocks (≈ 34 min at 25 s per block) Block #3,674,502 " <>
                 "Mined 58 s after #3,674,501, more than twice the target. 4 of its 10 transactions touched " <>
                 "a shielded pool, and the block is still inside zebra's 99-block reorg window. " <>
                 "Block hash 0000 0000 0023 191e 34cd a8a1 889f 5d45 9b56 b48f 66af fa82 a071 52e7 3b25 dd32"

      assert html =~ ~s(data-copy="#{@block_hash}")

      assert text =~
               "Dec 14, 2026, 02:30:28 UTC · mined 58 s after #3,674,501 (target 25 s) " <>
                 "Previous block #3,674,501 (2 tx) Next block #3,674,503 (2 tx)"

      # The rail: the 100-tick rail, then the facts.
      assert html =~
               ~s(aria-valuenow="19" aria-valuetext="19 of 100 confirmations, final in 81 blocks" style="--n:19")

      assert text =~
               "Final when the tip reaches #3,674,601, ≈ 34 min at 25 s per block. " <>
                 "Confirmations 19 of 100 Transactions 10 Size 39,215 B Difficulty 113,717,857.08"

      # Reward: the figure row, the split, the fees on their own scale, the check.
      assert text =~
               "80% of the new coins went to the miner getblocksubsidy(3674502) · fees from getblock 3674502 1 · exact " <>
                 "0.41666668 Miner + 0.04166666 Zcash Community Grants + 0.06249999 Lockbox = 0.52083333 ZEC Block subsidy " <>
                 "Subsidy split Shares fixed by ZIP 1015 80% Paid in the coinbase, plus 40% of fees 8% t1MkHnk… 12% Not circulating"

      assert text =~
               "Plus fees · own scale 0.00121900 ZEC Split by ZIP 235, since NU7 (#3,543,405) " <>
                 "40% · Miner 0.00048760 Added to the miner's coinbase output " <>
                 "60% · Removed from supply 0.00073140 Network Sustainability Mechanism: taken out of circulation"

      assert text =~
               "The coinbase adds up derived Coinbase 2ec6 a6f3 … 8789 pays outputs 0.45882094 = 0.41666668 subsidy " <>
                 "+ 0.00048760 miner's share of fees + 0.04166666 ZCG. The lockbox's 0.06249999 is not an output."

      # What's inside: the chips, the bracket and BlockFinal2's tiles.
      assert text =~
               "Half the transactions were fully transparent getblock 3674502 2 · all 10 transactions · exact " <>
                 "Highlight transactions by kind or by pool touched All 10 Coinbase 1 Fully shielded 1 Pool migration 1 " <>
                 "Shielding 1 Deshielding 1 Transparent 5 Pool touched Ironwood 3 Sapling 1 Orchard 1 Touched a shielded pool"

      assert html =~ ~s(<input class="sr" type="radio" name="f" id="f-all" checked>)
      assert html =~ ~s(style="--l:13.46")
      assert length(String.split(html, ~s(<a class="tile ))) == 11

      assert html =~
               ~s(href="/transactions/b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e" data-p="ironwood" style="--x:13.46;--y:0.00;--w:21.80;--h:100.00")

      assert html =~ ~s(data-p="ironwood orchard")

      assert html =~
               ~s(aria-label="Tx 3 of 10, deshielding, 2,763 B, fee 0.00015 ZEC, touched Sapling")

      assert html =~
               ~s(aria-label="Tx 9 of 10, pool migration, 15,150 B, fee 0.00015 ZEC, touched Ironwood and Orchard")

      assert text =~
               "Deshielding · Tx 3 3fa1 9881 … 80c9 2,763 B size 0.00015000 ZEC fee Sapling pool touched"

      refute text =~ "logical"

      assert text =~
               "Area is size in bytes (943 B minimum). The 4 that touched a shielded pool carry 36,392 of 37,727 B."

      # Show as table: every transaction with its exact fee; the block's total.
      assert text =~ "2 709c dd3a … a95d Transparent 0.03034541 207 B 0.00020700"
      assert text =~ "8 b8e9 e1f1 … 703e Fully shielded Hidden by design 9,166 B 0.00010000"
      assert text =~ "Total 10 transactions 37,727 B 0.00121900"
      assert text =~ "With its 1,487 B header and 1 B transaction count, the block is 39,215 B."

      # The chart recipe's downloads, by hash like the page's own getblock 2.
      assert html =~ ~s(href="/blocks/#{@block_hash}/transactions.csv" download)
      assert html =~ ~s(href="/blocks/#{@block_hash}/map.svg" download)
      assert text =~ "Show as table"
      assert text =~ "Download the transactions as CSV Download the map as SVG Data & definitions"

      # This block moved: the four pools that changed, on one scale.
      assert text =~
               "This block moved Net change per pool (valueDelta, getblock 3674502 1) · one scale for all four " <>
                 "Ironwood +32.80866050 ZEC"

      assert text =~ "Transparent −28.99719512 ZEC"
      refute text =~ "Sprout +"
      refute html =~ ~s(<span class="sw p-lockbox dots" aria-hidden="true"></span>Lockbox</span>)

      # Capacity and coinbase.
      assert text =~
               "The block used 1.96% of the 2 MB limit getblock 3674502 1 · exact Size 39,215 B of 2,000,000 B 1.96%"

      assert text =~ "Transactions 37,727 B, header 1,487 B, transaction count 1 B."
      assert text =~ "Interval 58 s after #3,674,501 target 25 s this block"
      assert text =~ "#3,674,501 was mined at 02:29:30 UTC , this block at 02:30:28 UTC ."
      # Read by its pushes, as the transaction page reads it.
      assert text =~ "// height push 03 86 11 38 = 3,674,502 🌸 Mined by milledgeville"
      assert text =~ "Coinbase text self-declared"

      for absent <- ["SAMPLE", "sample", "24h", "mean", "median", "data-age", " ago"],
          do: refute(text =~ absent, "the page says #{absent}")
    end

    test "final: the gold Final stamp and UTC only, cached for a day", %{conn: conn} do
      serve_block(block(120))
      {conn, html} = block_page(conn, @block_hash, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      text = tx_text(html)
      assert text =~ "Final Block #3,674,502 Mined 58 s after #3,674,501"

      assert text =~
               "Finality Final Past the reorg window Zebra never reorganizes more than 99 blocks deep"

      assert text =~ "Transactions 10 Size 39,215 B Difficulty 113,717,857.08"
      refute html =~ ~s(role="meter")

      # Nothing that changes while it is cached for a day.
      for changing <- [
            " of 100",
            "Confirmed",
            "Confirmations",
            " ago",
            "data-age",
            "≈",
            "below the tip"
          ],
          do: refute(html =~ changing, "a final page says #{changing}")
    end

    test "a final page the node could not complete is not kept for a day", %{conn: conn} do
      serve_block(block(120), subsidy: nil)
      {conn, html} = block_page(conn, 3_674_502, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]

      assert tx_text(html) =~
               "Reward The block reward Not available The node did not give this block's subsidy."
    end

    test "over 250 transactions: the same page, its txids listed instead of the map", %{
      conn: conn
    } do
      ids = for i <- 1..260, do: String.pad_leading(Integer.to_string(i, 16), 64, "0")
      serve_block(Map.put(block(19), "tx", [@coinbase | ids]), txs: [tx(@coinbase)])
      {_conn, html} = block_page(conn, 3_674_502, 200)

      refute_received {:rpc, "getblock", [_, 2]}
      text = tx_text(html)

      assert text =~
               "It holds 261 transactions, and the block is still inside zebra's 99-block reorg window."

      refute html =~ "transactions.csv"

      assert text =~
               "261 transactions, listed by txid getblock 3674502 1 · txids only above 250 transactions"

      assert text =~ "1 2ec6 a6f3 … 8789 coinbase 2 0000 0000 … 0001"
      refute html =~ ~s(class="tile)
      refute text =~ "Show as table"
      # The reward and the coinbase text still come from its coinbase.
      assert text =~ "The coinbase adds up"
      assert text =~ "Mined by milledgeville"
    end

    test "replaced by reorg: off the best chain", %{conn: conn} do
      serve_block(block(-1))
      {conn, html} = block_page(conn, @block_hash, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]

      text = tx_text(html)
      assert text =~ "Finality Replaced by reorg Not in the best chain Transactions 10"

      # The Block board's banner, under the head.
      assert text =~
               "Replaced by reorg A reorg took this block off the best chain. Its transactions may be " <>
                 "in the replacing block or back in the mempool. Go to the replacing block Reward"

      assert html =~ ~s(<a href="/blocks/3674502">Go to the replacing block)
    end

    test "at exactly 100 confirmations the next block is at 99: not kept for a day", %{
      conn: conn
    } do
      serve_block(block(100))
      {conn, html} = block_page(conn, @block_hash, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert html =~ "(2 tx)"
    end

    test "a final page without the next block is not kept for a day", %{conn: conn} do
      serve_block(block(120), neighbours: 1)
      {conn, _html} = block_page(conn, @block_hash, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
    end

    test "off mainnet no target, so no 25 s estimate", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)

      Application.put_env(
        :zcash_explorer,
        Zcashex,
        Keyword.put(config, :zcash_network, "testnet")
      )

      serve_block(block(19))
      {_conn, html} = block_page(conn, @block_hash, 200)
      text = tx_text(html)

      assert text =~ "Confirmed 19 of 100 final in 81 blocks Block #3,674,502"
      assert text =~ "Final when the tip reaches #3,674,601. "
      refute text =~ "25 s"
    end

    test "the gauge's name says before when the block is timestamped before its parent", %{
      conn: conn
    } do
      serve_block(Map.put(block(19), "time", 1_797_215_367))
      {_conn, html} = block_page(conn, @block_hash, 200)

      assert html =~
               ~s(aria-label="Timestamped 3 s before the previous block, against a 25 second target)
    end

    test "the map's CSV: the table's rows, cached for a day once final", %{
      conn: conn
    } do
      serve_block(block(120))
      conn = get(conn, "/blocks/#{@block_hash}/transactions.csv")
      csv = response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      assert get_resp_header(conn, "content-type") == ["text/csv; charset=utf-8"]

      assert get_resp_header(conn, "content-disposition") ==
               [~s(attachment; filename="zcash-block-3674502.csv")]

      assert [
               "Tx,Txid,Kind,Amount (ZEC),Size (B),Fee (ZEC)",
               "1,2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789,Coinbase,0.45882094,174,",
               "2,709cdd3a" <> _,
               _,
               _,
               _,
               _,
               _,
               "8,b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e,Fully shielded,,9166,0.00010000",
               _,
               _,
               ""
             ] = String.split(csv, "\r\n")

      assert csv =~ ",Transparent,0.03034541,207,0.00020700\r\n"
    end

    test "the map's SVG: the page's tiles, 15 s while confirming", %{conn: conn} do
      serve_block(block(19))
      conn = get(conn, "/blocks/#{@block_hash}/map.svg")
      svg = response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "content-type") == ["image/svg+xml; charset=utf-8"]
      assert svg =~ ~s(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1280 360")
      assert length(String.split(svg, "<g><title>Tx ")) == 11
      # Tx 8 at BlockFinal2's 13.46% x 0%, 21.80% x 100%, in its kind's fill and the hatch.
      assert svg =~ ~s(<rect x="172.73" y="0.50" width="278.01" height="359.00" fill="#2B1520"/>)
      assert svg =~ ~s{fill="url(#hatch)"}
      assert svg =~ "Tx 8 of 10, Fully shielded, 9,166 B, b8e9e1f1"
    end

    test "no download above 250 transactions: the page draws no map", %{conn: conn} do
      ids = for i <- 1..260, do: String.pad_leading(Integer.to_string(i, 16), 64, "0")
      serve_block(Map.put(block(19), "tx", [@coinbase | ids]), txs: [tx(@coinbase)])
      assert response(get(conn, "/blocks/#{@block_hash}/map.svg"), 404)
    end

    test "the downloads of a block the node does not have are a 404", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/blocks/99999999/transactions.csv")
      assert response(conn, 404)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "the downloads with the node down are a 503", %{conn: conn} do
      conn = get(conn, "/blocks/3674502/transactions.csv")
      assert response(conn, 503)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a coinbase with no payout address (a shielded coinbase's 500) renders", %{conn: conn} do
      coinbase = tx(@coinbase)

      coinbase =
        put_in(coinbase, ["vout", Access.at(0), "scriptPubKey"], %{"type" => "nonstandard"})

      serve_block(block(19), txs: [coinbase | for(id <- tl(block(19)["tx"]), do: tx(id))])
      {_conn, html} = block_page(conn, 3_674_502, 200)
      assert html =~ "Block #3,674,502"
    end

    test "a block the node does not have is a 404", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/blocks/99999999")
      assert html_response(conn, 404) =~ "This page does not exist."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "with the node down it is a 503, not a 404", %{conn: conn} do
      conn = get(conn, "/blocks/3674502")
      assert html_response(conn, 503) =~ "This node did not answer."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end

  describe "GET /api/v1/supply" do
    test "is 503 and not cached on a cold cache", %{conn: conn} do
      conn = get(conn, "/api/v1/supply?q=totalSupply")
      assert response(conn, 503)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "answers in exact 8-decimal ZEC", %{conn: conn} do
      warm()
      assert response(get(conn, "/api/v1/supply?q=totalSupply"), 200) == "17094445.99826601"
      assert response(get(conn, "/api/v1/supply?q=circulatingSupply"), 200) == "17011812.81207717"
      assert [%{"id" => "transparent"} | _] = json_response(get(conn, "/api/v1/supply"), 200)
      assert response(get(conn, "/api/v1/supply?q=other"), 404)
    end

    test "subtracts nothing when there is no lockbox pool", %{conn: conn} do
      metrics =
        Map.update!(@metrics, "valuePools", &Enum.reject(&1, fn p -> p["id"] == "lockbox" end))

      Cachex.put(:app_cache, "metrics", metrics)
      assert response(get(conn, "/api/v1/supply?q=circulatingSupply"), 200) == "17094445.99826601"
    end
  end
end
