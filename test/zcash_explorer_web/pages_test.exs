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

    Cachex.put(:app_cache, "block_cache", [
      %{
        "height" => 3_674_520,
        "size" => 39_215,
        "hash" => String.duplicate("0", 64),
        "time" => "2026-12-14 02:37:49 (36 s ago)",
        "tx_count" => 10,
        "output_total" => "0.45882094"
      }
    ])

    Cachex.put(:app_cache, "transaction_cache", [
      %{
        "txid" => String.duplicate("cd", 32),
        "block_height" => 3_674_520,
        "time" => "2026-12-14 02:37:49 (36 s ago)",
        "tx_out_total" => "0.45882094",
        "size" => 250,
        "type" => "coinbase"
      }
    ])
  end

  describe "home" do
    test "renders on a cold cache", %{conn: conn} do
      assert html_response(get(conn, "/"), 200) =~ "Not available"
    end

    test "renders the warmers' values", %{conn: conn} do
      warm()
      html = html_response(get(conn, "/"), 200)
      assert html =~ "284.7 GB"
      assert html =~ "243828.85261078"
      assert html =~ "3674520"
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

  describe "block page" do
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
