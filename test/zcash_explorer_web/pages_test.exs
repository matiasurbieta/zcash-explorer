defmodule ZcashExplorerWeb.PagesTest do
  @moduledoc """
  Dead renders of the pages that read only the warmers' cache. The warmers are
  off in tests (config/test.exs), so the cache is cold unless a test fills it:
  a cold cache is what a booting or resyncing node gives every visitor.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.PageView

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
      text = html |> untip() |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

      # a session page: never stored by a shared cache
      refute get_resp_header(conn, "cache-control") |> Enum.any?(&(&1 =~ "public"))
      # the band: Home's own strip, the next block from the mempool, the lane
      assert html =~
               ~r/<div class="strip band( stale)?" data-live role="region" aria-label="Network status">/

      refute html =~ "data-strip-src"
      assert text =~ "Tip #3,674,520"
      assert text =~ "Mempool 1 tx · 2.3 kB"
      assert text =~ "Next block From the mempool"
      assert html =~ ~s(<li id="lb-3674520" class="lane-blk lane-tip">)
      assert text =~ "#3,674,520Tip 2 tx · 39,215 B"
      assert text =~ "1 of 100 confirmations Coinbase, 1 deshielding"

      assert text =~
               "… 98 more blocks inside the reorg window … Final past zebra’s 99-block reorg window"

      # the paper
      assert text =~ "4,931,964 ZEC shielded, of 17,094,446 ZEC in all."
      assert text =~ "Ironwood 4,419,756.97831442ZEC 25.85%"
      assert text =~ "Inside the shielded derived Ironwood 89.6%"
      assert text =~ "Transactions by kind getblock · 1 non-coinbase"
      assert text =~ "Touched a shielded pool Fully shielded"
      assert html =~ String.duplicate("cd", 32)

      assert text =~
               "Deshielding 70 ZEC left the Ironwood pool. cdcd cdcd … cdcd #3,674,520 Confirmed 1 of 100"

      assert text =~ ~r/New coins per block ?getblocksubsidy ?0.52083333ZEC ?Miner/
      assert text =~ "#6,132,390"
      assert text =~ "36.94Gsol/s"
      assert text =~ "114,709,983.5"
      assert text =~ "284.7GB"
      refute text =~ "How to read this site"
      refute text =~ "All transactions"
      refute text =~ "Track the migration"
    end

    test "the Key is on its marks, as tooltips, and no longer a section", %{conn: conn} do
      warm()
      html = html_response(get(conn, "/"), 200)

      # each recent transaction's status; its summary says what its kind reveals
      assert html =~ ~s(<div class="kind-cell"><span class="stamp">)

      assert html =~
               ~s(<td><span class="tt mt" tabindex="0" aria-describedby="kt-s0"><span class="stamp stamp-confirmed">)

      assert html =~
               ~s(id="kt-s0" role="tooltip" aria-hidden="true"><b>In a block,</b> <span class="l">but the network can still replace recent blocks.)

      # the mix's kinds, DERIVED, and the lockbox's dots
      assert html =~ ~s(aria-describedby="kt-deshielding"><span class="kk">)

      for id <- ~w(kt-lens kt-halv),
          do: assert(html =~ ~r{aria-describedby="#{id}"><span class="tag tag-derived})

      assert html =~
               ~s(<span class="tt-box" id="kt-c2" role="tooltip" aria-hidden="true"><b>Not circulating:</b> <span class="l">set aside by the protocol to fund future development.</span></span>)

      refute html =~ "How to read this site"
      refute html =~ ~s(class="key")
      refute html =~ ~s(href="/key")
    end

    test "says each fact once: the strip's figures are not restated", %{conn: conn} do
      warm()
      html = html_response(get(conn, "/"), 200)
      [_shell, body] = String.split(html, ~s(aria-label="Chain lane"), parts: 2)
      [body, _footer] = String.split(body, "<footer", parts: 2)
      body = tx_text(body)

      # the strip's shielded share, final height, target and mempool
      for gone <- [
            "28.85%",
            "#3,674,421",
            "Target 25 s",
            "2,345 B",
            "of 2 MB",
            "tip #",
            "At tip",
            "Ironwood holds",
            "own zebra node",
            "issued with every block",
            "Closes Sapling deposits",
            "final at",
            "(not shielded)"
          ],
          do: refute(body =~ gone, "#{gone} is on the page")

      # Transparent's share of the supply and of the window's transactions
      # is on its card and in the kinds key, not again on the bars.
      assert count(body, "70.67%") == 1
      assert count(body, "Last 1 block") == 1
      assert count(body, "as of") == 1
      assert count(body, "0.24M") == 0
    end

    test "puts the recent transactions and their status before the statistics", %{conn: conn} do
      warm()
      html = html_response(get(conn, "/"), 200)
      at = &(:binary.match(html, &1) |> elem(0))

      # spec rule 11: what a visitor checks first (the recent blocks with
      # their confirmations, then the recent transactions with their
      # status), then the figures; phones keep the same order
      assert at.(~s(class="band lane-sec")) < at.(~s(id="recent-h"))
      assert at.(~s(id="recent-h")) < at.(~s(id="issue-h"))
      assert at.(~s(id="recent-h")) < at.(~s(id="privacy-h"))
      assert at.(~s(id="recent-h")) < at.(~s(id="mix-h"))
      assert at.(~s(id="recent-h")) < at.(~s(id="glance-h"))
    end

    test "post-quantum coins under Transparent, and what is held outside the supply",
         %{conn: conn} do
      warm()
      html = html_response(get(conn, "/"), 200)
      # still counting (or zebra too old to report it): neither line
      refute html =~ ~r/Post-quantum|Removed from supply/

      # getblockchaininfo's nsmValueBalance and the count at #3,688,042 (Dec 18, 2026)
      nsm = %{"id" => "nsm", "chainValue" => 417.21828582, "chainValueZat" => 41_721_828_582}
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "nsmValueBalance", nsm))

      Cachex.put(:app_cache, "post_quantum", %{
        "height" => 3_687_943,
        "final" => 3_687_943,
        "coins" => Map.new(1..41, &{"t#{&1}:0", if(&1 == 1, do: 1_203_062_315 - 40, else: 1)})
      })

      html = html_response(get(conn, "/"), 200)

      # In the Transparent card, after its share, marked as worked out here.
      [card] = Regex.run(~r{<li>(?:(?!</li>).)*?Transparent</span>.*?</li>}s, html)
      assert tx_text(card) =~ "% Public Post-quantum 12.03062315 ZEC derived"

      assert card =~
               "<b>Post-quantum coins:</b> <span class=\"l\">transparent coins locked with Bonsai hash-based signatures (ZIPs 273, 274), " <>
                 "part of the transparent pool and as public. 41 not spent yet, counted by this explorer from NU8 to block #3,687,943, the last final one.</span>"

      # Under the cards, outside the bar and the pool shares.
      assert tx_text(html) =~ "Removed from supply 417.21828582 ZEC"
      assert html =~ "<b>Outside the supply:</b>"
    end

    test "the Future Dev and Legal Defense Fund: hidden while empty, then drawn like the Lockbox",
         %{conn: conn} do
      warm()
      # zebra 8.0.0 before NU8: the pool is listed, empty and not monitored.
      fdldf = %{"id" => "fdldf", "chainValue" => 0.0, "chainValueZat" => 0, "monitored" => false}
      Cachex.put(:app_cache, "metrics", Map.update!(@metrics, "valuePools", &(&1 ++ [fdldf])))
      html = html_response(get(conn, "/"), 200)
      refute html =~ ~r/fdldf|Legal Defense/i

      # From NU8 it takes 0.04166666 ZEC a block: 100 blocks in.
      holding = %{fdldf | "chainValue" => 4.166666, "chainValueZat" => 416_666_600}
      Cachex.put(:app_cache, "metrics", Map.update!(@metrics, "valuePools", &(&1 ++ [holding])))
      html = html_response(get(conn, "/"), 200)

      # Its card, after the Lockbox's: dotted, its one name (as New coins and
      # the bar's text give it), not circulating.
      assert html =~
               ~s(aria-describedby="kt-p-fdldf"><span class="pool"><span class="sw p-fdldf dots" aria-hidden="true"></span>Future Dev and Legal Defense Fund</span>)

      assert html =~
               ~s(id="kt-p-fdldf" role="tooltip" aria-hidden="true"><b>Not circulating:</b> <span class="l">set aside by the protocol under ZIP 1018.</span>)

      [card] = Regex.run(~r{kt-p-fdldf.*?</li>}s, html)
      assert tx_text(card) =~ "4.16666600 ZEC 0.00% Not circulating"

      # The supply bar: a dotted segment after the Lockbox's, named in the bar's text.
      assert html =~
               ~s(<span class="p-lockbox dots" style="--w:0.48"></span><span class="p-fdldf dots" style="--w:0.00"></span>)

      assert html =~
               "Lockbox 0.48% not circulating, Future Dev and Legal Defense Fund 0.00% not circulating"

      assert html =~ ~s(<i class="lb-fdldf" style="--w:0.00"></i>)

      # Not shielded value (home_test checks the strip's share).
      assert html =~ "4,931,964"
      refute html =~ "Fdldf"
    end

    test "after NU8, new coins go to the miner and two lockboxes", %{conn: conn} do
      warm()
      nu8 = Path.expand("../fixtures/block/getblocksubsidy_3685000.json", __DIR__)
      Cachex.put(:app_cache, "subsidy", {3_685_000, nu8 |> File.read!() |> Jason.decode!()})
      html = html_response(get(conn, "/"), 200)
      [issue] = Regex.run(~r{<section class="issue".*?</section>}s, html)

      assert tx_text(issue) =~
               "Miner 0.41666668 ZEC · 80% Lockbox 0.06249999 ZEC · 12% " <>
                 "Future Dev and Legal Defense Fund 0.04166666 ZEC · 8%"

      refute issue =~ "Grants"

      # three segments, the lockboxes dotted, each in its pool's colour
      assert issue =~
               ~s(<span class="coin" style="--w:80.00"></span><span class="p-lockbox dots" style="--w:12.00"></span><span class="p-fdldf dots" style="--w:8.00"></span>)

      # the tooltip opens with the tag, not the name it sits on
      assert issue =~
               ~s(<b>Not circulating:</b> <span class="l">set aside by the protocol under ZIP 1018.</span>)

      # zebra lists no upgrade after NU8: none is invented.
      nu8 = %{"name" => "NU8", "activationheight" => 3_685_000, "status" => "active"}
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "upgrades", %{"42e13092" => nu8}))
      [glance] = Regex.run(~r{id="glance-h".*?</section>}s, html_response(get(conn, "/"), 200))
      assert tx_text(glance) =~ "Next upgrade None scheduled"
      refute glance =~ "NU9"
    end

    test "Sapling's \"Deposits close in NU8\" stands only while NU8 is pending", %{conn: conn} do
      warm()

      pools = fn status ->
        nu8 = %{"name" => "NU8", "activationheight" => 3_685_000, "status" => status}
        Cachex.put(:app_cache, "metrics", Map.put(@metrics, "upgrades", %{"42e13092" => nu8}))
        hd(Regex.run(~r{<ul class="pools".*?</ul>}s, html_response(get(conn, "/"), 200)))
      end

      assert pools.("pending") =~ ~s(<span class="tag tag-planned">Deposits close in NU8</span>)
      # Active: zebra can't say whether ZIP 219 shipped, so Sapling has no tag.
      refute pools.("active") =~ "Deposits close"
      # Without zebra's upgrades nothing is claimed either.
      warm()

      refute hd(Regex.run(~r{<ul class="pools".*?</ul>}s, html_response(get(conn, "/"), 200))) =~
               "Deposits close"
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

  # A mark's Key tooltip shows only on demand, so it is not the page's text.
  defp untip(html),
    do:
      String.replace(
        html,
        ~r{<span class="tt-box"[^>]* aria-hidden="true"><b>.*?</b>( <span class="l">[^<]*</span>)?</span>},
        ""
      )

  defp text(html),
    do:
      html
      |> untip()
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
      assert text(html) =~ "Network upgrades Not available"
    end

    test "dates the upgrades by their blocks, and gives the next halving", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert row(html, "Overwinter") =~ "#347,500 Jun 26, 2018 Transaction expiry"
      assert html =~ ~s(<a href="/blocks/347500">#347,500</a>)
      assert html =~ ~s(<time datetime="2018-06-26T00:00:00Z" data-date>Jun 26, 2018</time>)
      # NU7's changes are in its card, which the row points at
      assert row(html, "NU7") =~ "#3,543,405 Nov 6, 2026 Sprout frozen · before → after below"
      assert html =~ ~s(<a href="#nu7-h">before → after below</a>)

      # The halving: its height and the subsidy after it. Now's subsidy is
      # the NU7 card's After, so its bar keeps only the label.
      assert text(html) =~
               "Next halving derived # 6,132,390 Not #4,406,400: halvings still come ≈ every 4 years. ≈ 2,457,870 blocks left · ≈ late Nov 2028 ≈ 25 s/block"

      assert text(html) =~ "Subsidy per block Now After 0.26041666 ZEC NU7 before → after"
      assert html =~ ~s(<span class="b" style="--w:50.0"><i></i></span>)
      assert tx_text(html) =~ "Subsidy per block 1.56250000 ZEC 0.52083333 ZEC"
      refute html =~ "Halvings by height"
      refute text(html) =~ "Activated at"
    end

    test "says each fact once", %{conn: conn} do
      warm_upgrades()
      Cachex.put(:app_cache, "zcash_nodes", List.duplicate(%{}, 43))
      body = main_text(html_response(get(conn, "/upgrades"), 200))

      # The tip and the peers are the strip's; the activations' heights and
      # statuses the table's, their count the timeline prov's.
      for gone <- [
            "Eleven",
            "eleven",
            "peers",
            "active on",
            "#3,674,520",
            "Proposals listed",
            "at 75 s"
          ],
          do: refute(body =~ gone, "#{gone} is on the page")

      for once <- [
            "#3,543,405",
            "#347,500",
            "11 active",
            "as of",
            "at 25 s per block",
            "0.52083333"
          ],
          do: assert(count(body, once) == 1, "#{once} is not on the page once")
    end

    test "brackets the timeline's latest year, labels the tip with its date", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~ "Timeline Activations by height"
      assert text(html) =~ ~r/getblockchaininfo.upgrades · 11 active · as of \d\d:\d\d:\d\d UTC/
      # the bracket under NU6.2 to NU7, and the tip's label with its date
      assert html =~ ~s(<span class="tl-yr" style="--x:84.24;--x2:88.717"></span>)
      assert html =~ ~s(<div class="lbl below tipl" style="--x:92.0">)
      assert html =~ ~s(<div class="lbl far next" style="--x:96">)

      # Labels name the upgrades on their positions; the table has the rest.
      refute html =~ ~s(<p class="h">)
      refute text(html) =~ "Tip #"

      # Without one activation's time the year can't be bracketed.
      Cachex.del(:app_cache, "upgrade_time:347500")
      html = html_response(get(conn, "/upgrades"), 200)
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
               "Network upgrades Next upgrade NU8 · Height TBD Activation height not set on mainnet yet. Blocks left Not set NU8 height − tip ≈ Date Not set at 25 s per block"

      assert html =~ ~s(aria-disabled="true" aria-describedby="ics-note")
      # the card is NU8's row
      refute html =~ ~s(<th scope="row">NU8</th>)
      assert text(html) =~ "What NU8 proposes The scope can change before activation."
      assert html =~ ~s(<a href="https://zips.z.cash/zip-0317">ZIP&nbsp;317</a>)
      refute html =~ "next.ics"
    end

    test "NU8 with a zebra height", %{conn: conn} do
      warm_upgrades(%{"replay-NU8" => @nu8})
      html = html_response(get(conn, "/upgrades"), 200)

      # 25,480 blocks at 25 s after the tip: Dec 21, 2026 11:34:29 UTC.
      assert text(html) =~
               "Network upgrades Next upgrade NU8 · #3,700,000 zebra reports this activation height on mainnet. Blocks left 25,480"

      assert html =~ ~s(<a class="btn btn-secondary" href="/upgrades/next.ics">)
      # The page's own controls: the search dialog's format rows are after it.
      refute hd(String.split(html, "<dialog")) =~ "aria-disabled"
      assert html =~ ~s(<time datetime="2026-12-21T11:34:29Z" data-date>Dec 21, 2026</time>)
      refute html =~ ~s(<th scope="row">NU8</th>)
      refute html =~ ~s(href="/blocks/3700000")
      # NU8 is the top height now, past the tip; its tick is dashed.
      assert html =~ ~s(<div class="lbl far next" style="--x:92.0">)
      refute html =~ "Axis break"
    end

    test "NU8 active: 12 upgrades, and no next upgrade invented", %{conn: conn} do
      # zebra's getblockchaininfo once NU8 is active, read by the metrics
      # warmer as in production; NU8's block gives its date.
      tip = %{"height" => 3_685_120, "hash" => String.duplicate("e", 64), "time" => 1_797_454_200}

      nu8_block = %{
        "height" => 3_685_000,
        "hash" => String.duplicate("8", 64),
        "time" => 1_797_451_200
      }

      nu8 = %{@nu8 | "activationheight" => 3_685_000, "status" => "active"}

      info =
        @metrics
        |> Map.put("blocks", 3_685_120)
        |> Map.put("upgrades", Map.put(@upgrades, "42e13092", nu8))

      ZcashExplorerWeb.StubNode.serve([], [nu8_block, tip], nil, "", info)
      {:ok, [{"metrics", metrics}]} = ZcashExplorer.Metrics.MetricsWarmer.execute(nil)
      warm_upgrades()
      Cachex.put(:app_cache, "metrics", metrics)
      Cachex.put(:app_cache, "recent_blocks", [tip])

      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~
               "Network upgrades Next upgrade None scheduled zebra lists no upgrade after NU8 on mainnet. Timeline"

      refute html =~ "NU8 has"
      refute html =~ "NU8 proposes"
      refute html =~ "Height TBD"
      refute html =~ "Blocks left"
      refute html =~ "next.ics"

      assert row(html, "NU8") =~
               "#3,685,000 Dec 16, 2026 Future Dev and Legal Defense Fund in place of the ZCG stream, v7 transactions"

      assert html =~ ~s(<a href="/blocks/3685000">#3,685,000</a>)
      assert_received {:rpc, "getblockheader", ["3685000"]}
      assert text(html) =~ "getblockchaininfo.upgrades · 12 active"

      assert html =~
               ~s(id="kt-fdldf" role="tooltip" aria-hidden="true"><b>Not circulating:</b> <span class="l">set aside by the protocol under ZIP 1018.</span>)

      # Nothing is scheduled, so no calendar file either.
      assert response(get(build_conn(), "/upgrades/next.ics"), 404)
    end

    test "labels testnet amounts TAZ, and leaves out mainnet's halving note", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)
      testnet = Keyword.put(config, :zcash_network, "testnet")
      Application.put_env(:zcash_explorer, Zcashex, testnet)
      warm_upgrades()
      text = tx_text(html_response(get(conn, "/upgrades"), 200))

      assert text =~ "Subsidy per block Now After 0.26041666 TAZ"
      assert text =~ "1.56250000 TAZ"
      assert text =~ "≈ 1,800 TAZ/day"
      refute text =~ "ZEC"
      refute text =~ "Not #4,406,400"
    end
  end

  test "/upgrades: DERIVED and the lockbox's dots carry the Key", %{conn: conn} do
    warm_upgrades()
    html = html_response(get(conn, "/upgrades"), 200)

    for id <- ~w(kt-halv kt-est),
        do: assert(html =~ ~r{aria-describedby="#{id}"><span class="tag tag-derived})

    assert html =~
             ~s(aria-describedby="kt-lockbox"><span><span class="sw p-lockbox dots" aria-hidden="true"></span>Lockbox</span><span class="tt-box" id="kt-lockbox" role="tooltip" aria-hidden="true"><b>Not circulating:</b> <span class="l">set aside by the protocol to fund future development.</span></span></span> and Zcash Community Grants)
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

  test "/key is gone: its Key is on the marks", %{conn: conn} do
    assert_error_sent(404, fn -> get(conn, "/key") end)
  end

  describe "broadcast" do
    test "starts with an empty textarea", %{conn: conn} do
      assert html_response(get(conn, "/broadcast"), 200) =~
               ~r{<textarea class="in" id="bc-hex"[^>]*></textarea>}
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

    # getblock(h, 1) for #3,674,500 to the tip, #3,674,520, but `missing`;
    # `tip` is the node's tip for the confirmations (past #3,674,520, those
    # blocks are older than the tip served).
    defp chain(missing \\ nil, tip \\ 3_674_520) do
      for h <- 3_674_500..3_674_520, h != missing do
        %{
          "height" => h,
          "hash" => h |> Integer.to_string(16) |> String.pad_leading(64, "0"),
          "time" => 1_797_215_869 - (3_674_520 - h) * 75,
          "size" => 1_000,
          "difficulty" => 1.0,
          "confirmations" => tip + 1 - h,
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
      for h <- 3_674_501..3_674_520, do: assert(html =~ ~s(href="/blocks/#{h}"))
      refute html =~ ~s(href="/blocks/3674500")

      %{"blocks" => blocks} = json_response(get(build_conn(), "/api/v1/blocks"), 200)
      assert Enum.map(blocks, & &1["height"]) == Enum.to_list(3_674_520..3_674_501//-1)
    end

    test "the first page: 20 confirming blocks, cached 15 s, without a session" do
      ZcashExplorerWeb.StubNode.serve([], chain())
      conn = get(build_conn(), "/blocks")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      refute html =~ "legacy.css"
      refute html =~ "csrf"
      assert html =~ "<title>Blocks · Zcash Explorer</title>"
      assert html =~ "<h1>Blocks</h1>"
      # the list is the answer: no lead, no heading restating it
      refute html =~ "standfirst"
      refute html =~ "<h2"

      assert html =~
               ~r{<th scope="row"><a href="/blocks/3674520">#3,674,520</a></th>\s*<td><time datetime="2026-12-14T02:37:49Z">Dec 14, 2026, 02:37:49</time></td>\s*<td class="r">1<span class="ph"> tx</span></td>\s*<td class="r">1,000<span class="ph"> B</span></td>}

      for n <- 1..20, do: assert(html =~ "Confirmed #{n} of 100</span>")

      assert html =~
               ~s(<span class="meter" aria-hidden="true"><i class="on"></i><i class="on"></i><i></i>)

      refute html =~ ">Final<"
      # the status's Key on the mark, and the finality line under the last
      # row, with no note: the stamps say it (rule 10)
      assert html =~ ~s(<span class="tt mt" tabindex="0" aria-describedby="kt-s19">)
      assert [_, last] = String.split(html, ~s(<tr class="fin">))
      refute last =~ "<tr"
      refute html =~ "Finality line"
      refute html =~ "reorg window"
      refute html =~ "Final up to"

      # the source under the list (rule 11)
      assert html =~
               ~r{</table>\s*</div>\s*<div class="bl-foot">\s*<p class="prov num">getblock · 20 per page · newest first</p>}

      assert html =~ ~s(<a class="btn btn-secondary" role="link" aria-disabled="true">)
      assert html =~ ~s(<a class="btn btn-secondary" href="/blocks?block=3674500">Older)
      assert html =~ ~s|Time (<span data-tz>UTC</span>)|
    end

    test "an older page that is final is cached for a day and shows no counts" do
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "blocks", 3_674_700))
      ZcashExplorerWeb.StubNode.serve([], chain(nil, 3_674_700))

      conn = get(build_conn(), "/blocks?block=3674520")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      assert get_resp_header(conn, "set-cookie") == []
      assert length(String.split(html, ">Final</span>")) == 21
      refute html =~ "Confirmed"
      refute html =~ "of 100"
      refute html =~ "fin-note"
      refute html =~ "data-age"
      refute html =~ "data-clock"
      assert html =~ "Mainnet · older blocks"
      assert html =~ ~s(<a class="btn btn-secondary" href="/blocks?block=3674540">)
      assert html =~ ~s(<a class="btn btn-secondary" href="/blocks?block=3674500">Older)
    end

    test "an older page inside the reorg window is cached 15 s; its newer page is the first" do
      ZcashExplorerWeb.StubNode.serve([], chain())

      conn = get(build_conn(), "/blocks?block=3674519")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert html =~ "Confirmed 2 of 100"
      refute html =~ "Confirmed 1 of 100"
      assert html =~ ~s(<a class="btn btn-secondary" href="/blocks">)
    end

    test "a block parameter that is not a height lists from the tip, as the first page" do
      ZcashExplorerWeb.StubNode.serve([], chain())

      for q <- ["block=abc", "block=-5", "block[]=1&limit[]=2"] do
        conn = get(build_conn(), "/blocks?" <> q)
        html = html_response(conn, 200)
        assert get_resp_header(conn, "cache-control") == ["public, max-age=15"], q
        assert html =~ "Mainnet · latest", q
        refute html =~ "older blocks", q
        assert html =~ ~s(<a class="btn btn-secondary" role="link" aria-disabled="true">), q
        assert html =~ "Confirmed 20 of 100", q
      end
    end

    test "heights the chain has not reached are a 404 that nothing caches" do
      ZcashExplorerWeb.StubNode.serve([], chain())

      conn = get(build_conn(), "/blocks?block=3674600&limit=3")
      assert html_response(conn, 404) =~ "Not found"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a block the node does not give, asked twice, is a 503 that nothing caches" do
      ZcashExplorerWeb.StubNode.serve([], chain(3_674_510))

      conn = get(build_conn(), "/blocks")
      assert html_response(conn, 503) =~ "<h1>Not available</h1>"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert rpc_count("getblock", ["3674510", 1]) == 2
      assert Cachex.get(:app_cache, "block_headers:3674501:3674520") == {:ok, nil}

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

  describe "GET /nodes" do
    @peers [
      %{"addr" => "203.0.113.7:8233", "inbound" => true, "pingtime" => 0.121},
      %{"addr" => "198.51.100.23:8233", "inbound" => false, "pingtime" => 0.043},
      %{"addr" => "[2001:db8::1]:8233", "inbound" => false, "pingtime" => 0.087},
      %{"addr" => "192.0.2.41:8233", "inbound" => false}
    ]

    test "counts the peers and describes the node, with no address, no session, 15 s", %{
      conn: conn
    } do
      Cachex.put(:app_cache, "zcash_nodes", @peers)
      Cachex.put(:app_cache, "info", %{"build" => "v8.0.0", "subversion" => "/Zebra:8.0.0/"})
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "estimatedheight", 3_674_530))

      conn = get(conn, "/nodes")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      refute html =~ "data-phx"
      refute html =~ "phoenix_live_view"
      assert html =~ "<title>Node status · Zcash Explorer</title>"

      for ip <- ["203.0.113.7", "198.51.100.23", "2001:db8", "192.0.2.41", ":8233"],
          do: refute(html =~ ip)

      # the peer count is this page's (the strip leaves it out here); the
      # strip's stale warning gives the tip's age, so there is no Sync (rule 10)
      assert html =~ ~s(<p class="fig-v live-value">4<span class="fig-u">connected</span></p>)
      assert File.read!("priv/static/css/app.css") =~ "body:has(.nd) .st-peers{display:none}"
      refute html =~ "Sync"
      assert html =~ ~s(<p class="eyebrow">Inbound</p>\n        <p class="fig-v live-value">1</p>)
      assert html =~ ~s(<p class="fig-v live-value">3</p>)
      # the median of 43, 87 and 121 ms
      assert html =~ ~s(<p class="fig-v live-value">87<span class="fig-u">ms</span></p>)

      assert html =~
               ~s(<p class="eyebrow fig-tag">Outbound<span class="tt mt" tabindex="0" aria-describedby="kt-out"><span class="tag tag-derived">derived</span>)

      assert html =~ "Zebra 8.0.0"
      assert html =~ "Mainnet"
      assert html =~ ~s(<span class="num">284.7</span><span class="fig-u">GB</span>)

      # the sources under the figures they back (rule 11)
      assert html =~
               ~r{</div>\s*</div>\s*<p class="prov">getpeerinfo · counts only</p>}

      assert html =~ ~r{</div>\s*</div>\s*<p class="prov">getinfo · getblockchaininfo</p>}
    end

    test "on a cold cache every figure is Not available", %{conn: conn} do
      html = html_response(get(conn, "/nodes"), 200)
      assert length(String.split(html, "Not available")) == 8
    end

    test "the median ping is the middle one, or the mean of the two middle ones" do
      assert PageView.peers([%{"pingtime" => 0.12}, %{"pingtime" => 0.04}]).ping_ms == 80

      assert PageView.peers([%{"inbound" => true}]) == %{
               peers: 1,
               inbound: 1,
               outbound: 0,
               ping_ms: nil
             }

      assert PageView.peers(nil) == nil
    end

    test "names the software from the user agent only" do
      assert PageView.software(%{"subversion" => "/Zebra:8.0.0/"}) == "Zebra 8.0.0"
      assert PageView.software(%{"subversion" => "/replay/"}) == nil
      assert PageView.software(%{"build" => "v8.0.0"}) == nil
    end
  end

  describe "GET /privacy.html" do
    test "states what the explorer does, in the shell, without a session", %{conn: conn} do
      conn = get(conn, "/privacy.html")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "set-cookie") == []
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert html =~ ~s(<body class="zx">)
      assert html =~ "<title>Privacy · Zcash Explorer</title>"
      assert html =~ "<h1>Privacy</h1>"

      # the headers it prints are the ones every response carries
      csp = get_resp_header(conn, "content-security-policy") |> hd()

      for directive <- String.split(csp, "; ") do
        [name | _] = String.split(directive)
        assert html =~ "\n  " <> name
      end

      assert html =~ ~s(<span class="s">&#39;self&#39;</span>)
      assert html =~ ~s(<span class="k">referrer-policy:</span> same-origin)

      assert html =~
               ~s(data-copy="content-security-policy: #{Phoenix.HTML.html_escape(csp) |> Phoenix.HTML.safe_to_string()})

      assert html =~ "_zcash_explorer_key"
      # the board's icon before the words
      assert html =~ ~s(aria-label="Copy the response headers"><svg class="ic i-copy")
      refute html =~ "Request logging is off"

      assert html =~
               "The operator’s web server, in front of the explorer, may keep its own access logs."

      assert html =~ "One cookie, set only by the pages listed here"
      assert html =~ "A key is recognized by its prefix and is never sent to the node."
      assert html =~ "the key is sent to this server, which scans the chain with it"

      # the 2021 text claimed things the code does not do
      for gone <- ["Twitter", "cloud provider", "Children", "preferences you have specified"],
          do: refute(html =~ gone)
    end

    test "the cookie it names is set only by the pages it lists", %{conn: conn} do
      cookie? = fn path ->
        get(conn, path)
        |> get_resp_header("set-cookie")
        |> Enum.any?(&(&1 =~ "_zcash_explorer_key="))
      end

      for path <- ~w(/ /mempool /broadcast /vk), do: assert(cookie?.(path), path)

      for path <- ~w(/blocks /nodes /privacy.html /upgrades /payment-disclosure),
          do: refute(cookie?.(path), path)
    end

    test "request logging is off in production, as it says" do
      prod = File.read!(Path.expand("../../config/prod.exs", __DIR__))
      assert prod =~ ~r/^config :phoenix, :logger, false$/m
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
  # testnet #4,747,972's coinbase, a v7 one (NU8, ZIP 248)
  @v7_txid "bc3054af2b63a16629c4c18898051d0b961290417b8dbe5b860b5d440fdfe22e"
  @v7 "v7_coinbase_" <> @v7_txid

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
      # a line-break hint, not a space
      |> String.replace("<wbr></wbr>", "")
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
      # the kinds table on Pools
      assert html =~ ~s(</span></span><a href="/pools#kinds">What each kind reveals</a></div>)
      assert html =~ "<title>Transaction #{@dfed} · Zcash Explorer</title>"
      text = tx_text(html)

      # The head: crumb, the kind stamp, H1, the txid in two lines of 8 with
      # copy; no lead and no Raw JSON button (Reproduce links the raw route).
      # The phone's one status line follows, then the rail: only the time.
      assert text =~
               "Blocks #3,674,455 Transaction Deshielding What each kind reveals Transaction " <>
                 "Transaction id dfed 0591 caed ec1e 2b19 0555 b0d1 781e b386 bbcd 0584 4916 5cbd 48c8 c49f 1973 " <>
                 "Copy txid Print receipt Final in ≈ 14 min at 25 s per block " <>
                 "Mined 02:11:33 UTC Mon, Dec 14, 2026 Status and finality"

      assert html =~ ~s(data-copy="#{@dfed}")
      refute html =~ ~s(class="btn btn-ghost raw")
      assert html =~ ~s(<button type="button" class="btn btn-ghost print" data-print>)

      assert html =~
               ~s(<time class="num" datetime="2026-12-14T02:11:33Z" data-clock>02:11:33 UTC</time>)

      assert html =~ ~s(<time class="day" datetime="2026-12-14T02:11:33Z" data-day>)

      # The stepper holds the status: Mined, Confirming with the 100-tick rail, Final; no Seen.
      assert text =~
               "Mined in #3,674,455 Mined #3,674,455 " <>
                 "Confirming 66 of 100 Confirming: 66 of 100 " <>
                 "Final in ≈ 14 min at 25 s per block when the tip reaches #3,674,554 Final " <>
                 "Final after 100 confirmations: until then the network can still replace its block."

      assert html =~
               ~s(aria-valuenow="66" aria-valuetext="66 of 100 confirmations" style="--n:66")

      refute text =~ "Seen"

      # Inputs and outputs, visible, in plain words: From (the pool, its
      # sender hidden) → To (the address), the fee beside them. The drawing
      # is the same rows, folded, with its provenance.
      assert text =~
               "Flow Inputs and outputs From ZEC Ironwood Sender hidden by design " <>
                 "70.00170000 To ZEC t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9 70.00000000 " <>
                 "Fee derived 0.00170000 ZEC Paid to have this transaction mined. " <>
                 "Show as diagram getrawtransaction · vout + Ironwood valueBalance Ironwood pool"

      assert html =~
               ~s(<a class="mono" href="/address/t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9">t1SWupgUkHFbnM26qD<wbr></wbr>55eix1XH7F11tyvG9</a>)

      # The Fee card's DERIVED carries its Key.
      assert html =~ ~s(aria-describedby="kt-fee"><span class="tag tag-derived">derived</span>)

      assert html =~ ~r{<details class="io-dia">\s*<summary class="dd">Show as diagram}
      assert html =~ ~s(d="M752 126C848 126 848 126 944 126V174C848 174 848 174 752 174Z")
      assert html =~ ~s(<path class="fl-fee" d="M752 222C848 222 848 238 944 238">)
      assert html =~ ~s(<text class="fl-m fl-c" x="592" y="166">169 actions</text>)
      refute text =~ "Show as table"

      assert text =~
               "Data & definitions Input values are read from the transactions they spend. Strand width"

      refute html =~ ".csv"

      # What stays hidden: the list marks the sender, the panel the rest,
      # with the seal tape. The Public half is gone: the list holds it.
      assert html =~ ~s(<div class="tape hatch" aria-hidden="true"></div>)

      assert text =~
               "What stays hidden Hidden by design Nothing here is estimated. " <>
                 "Notes spent Hidden by design Memo Hidden by design " <>
                 "Amounts inside the pool Hidden by design"

      refute text =~ "Public on chain"
      refute text =~ "Sender(s)"

      # No key line: the kind stamp's tooltip and the list say what it said.
      assert text =~
               "Amounts inside the pool Hidden by design " <>
                 "What this means From here on this value is public: anyone can follow the receiving " <>
                 "address and everything it does next."

      refute html =~ "key-line"

      # The technical details, last: in-page tabs, Times in, the block hash,
      # size, version, expiry, the fee's formula, Advanced, Reproduce. Phones
      # show the rail's time under the status.
      assert text =~
               "Technical Transaction details Inputs & outputs Reproduce Raw Times in Local UTC Unix " <>
                 "Block hash i The id of the block that holds this transaction. " <>
                 "0000 0000 0072 86b7 d9e4 080b 8f21 ff65 7158 d973 e2b8 f20d 3622 1d1e 7c64 8a3b Size i"

      assert html =~ ~s(<input class="sr" type="radio" name="time-in" value="utc" checked>)
      refute html =~ ~s(<div class="ph-only">)

      assert text =~
               "Version i The transaction format decides which pools' parts it can carry. 6 Expiry height i"

      assert text =~
               "it never expires. #3,674,574 How the fee is computed Transparent inputs − transparent outputs " <>
                 "+ the pools' value balances. Since NU7, 40% goes to the miner and 60% is removed from supply " <>
                 "(ZIP 235). Advanced"

      assert html =~ ~s(<details class="adv" data-advanced>)
      # The trimmed fixture keeps no proofs or signatures, so Advanced names none.
      assert html =~ ~s(Advanced<span class="z">versiongroupid · locktime</span>)

      assert html =~ ~s(<span class="s">"#{@dfed}"</span>)
      assert html =~ ~s(<a class="s" href="/transactions/#{@dfed}/raw">)
      # No links to third-party explorers: the owner found them broken (Dec 16),
      # and the raw JSON and the Reproduce call cover checking a tx.
      refute html =~ "3xpl.com"
      refute html =~ "blockchair.com"
      refute html =~ "Check elsewhere"

      # MobileTx's tab bar, as in-page links.
      assert part(html, "tabbar band") =~ ~r{href="#top".*href="#flow".*href="#raw"}s
      refute html =~ "data-age"
      refute html =~ "SAMPLE"

      # Each fact once (rule 10). Some are drawn twice for two widths, never
      # both shown: the stepper's value and its phone label. The block is also the breadcrumb, which is
      # navigation; the folded drawing is the list's other view.
      body = main_text(html)

      for {fact, n} <- [
            {"66 of 100", 2},
            {"≈ 14 min", 2},
            {"#3,674,554", 1},
            {"#3,674,455", 3},
            # the fee, and inside 70.00170000
            {"0.00170000", 2},
            {"70.00170000", 1},
            {"70.00000000", 1},
            {"536,254", 1},
            {"#3,674,574", 1},
            {"Hidden by design", 4}
          ],
          do: assert(count(body, fact) == n, "#{fact} appears #{count(body, fact)} times")

      for repeat <- [
            "Confirmed",
            "below the tip",
            "more to Final",
            "in 34 blocks",
            "zats",
            "40% miner",
            "amounts hidden",
            "widths to scale",
            "Net public valueBalance",
            "net valueBalance",
            "Pools touched",
            "bundle",
            "never leave the pool",
            "as the miner set it Mon",
            "unmined copy is dropped",
            "Source:",
            "Fee =",
            "came out of Ironwood",
            "left the Ironwood pool"
          ],
          do: refute(body =~ repeat, "the page repeats #{repeat}")

      # No Overview or Pools tab: the rail and the list hold them.
      refute html =~ ~s(href="#overview")
      refute html =~ ~s(href="#pools")

      refute html =~ ~s(<span class="tag plain num">)
    end

    test "answers first: the txid, the status, then inputs and outputs; technical detail last",
         %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([tx(@dfed) |> Map.put("confirmations", 66)])
      {_conn, html} = tx_page(conn, @dfed, 200)
      at = &(:binary.match(html, &1) |> elem(0))

      # spec rule 11, in the HTML (phones keep the same order)
      order = [
        ~s(id="tx-h1"),
        ~s(class="mono hash"),
        ~s(class="tx-steps"),
        ~s(id="flow-h"),
        ~s(id="io-from"),
        ~s(id="io-to"),
        ~s(id="fee-h"),
        ~s(<details class="io-dia">),
        ~s(class="tx-ph"),
        ~s(id="det-h"),
        ~s(id="tt-size"),
        ~s(id="tt-version"),
        ~s(<details class="adv"),
        ~s(id="reproduce")
      ]

      assert Enum.map(order, at) == Enum.sort(Enum.map(order, at))
      # The rail beside the head keeps the time only.
      assert part(html, "tx-facts") |> String.split("</aside>") |> hd() =~ "Mined"
      refute part(html, "tx-facts") |> String.split("</aside>") |> hd() =~ "Size"
    end

    test "final: the gold Final stamp and UTC only, cached for a day", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([tx(@dfed)])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      text = tx_text(html)
      assert text =~ "Transaction Deshielding What each kind reveals Transaction Transaction id"

      # The Final step's stamp is the status, once.
      assert text =~
               "Mined in #3,674,455 Mined #3,674,455 " <>
                 "Confirming Done Confirming: Done " <>
                 "Final Final since the tip reached #3,674,554 Final " <>
                 "Final after 100 confirmations: until then the network can still replace its block."

      # The stepper's stamp, and the phone's status line (never both shown).
      assert count(html, ~s(<span class="stamp stamp-final">)) == 2
      assert html =~ ~s(<p class="tx-line"><span class="stamp stamp-final">)
      assert count(main_text(html), "Dec 14, 2026") == 1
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
      assert text =~ "Mempool Transaction Deshielding What each kind reveals Transaction"
      # No time, so no rail: the expiry is in the technical details.
      refute html =~ ~s(class="tx-facts")
      assert text =~ "it never expires. #3,674,574 How the fee is computed"

      assert text =~
               "Mined Pending in this node's mempool Mined Confirming Once it is mined Confirming Final Final"

      assert html =~ ~s(<p class="tx-line"><span class="stamp stamp-pending">)

      assert count(main_text(html), "#3,674,574") == 1
      refute text =~ "Not mined yet"
      refute text =~ "At 100 confirmations"
      refute html =~ "<time"
      refute html =~ "Times in"
      refute html =~ ~s(role="meter")
    end

    test "replaced by reorg: found only off the best chain", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([replaced(tx(@dfed))])
      {conn, html} = tx_page(conn, @dfed, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert html =~ ~s(<span class="stamp stamp-warn">Replaced by reorg</span>)
      assert count(main_text(html), "Replaced by reorg") == 2

      assert tx_text(html) =~
               "Mined Replaced by reorg Mined Confirming Confirming Final Final " <>
                 "The block that held this transaction was replaced by another one. It may be mined " <>
                 "again, or be back in the mempool; until then it is not confirmed. Final after 100"

      refute tx_text(html) =~ "best chain"
      refute html =~ ~s(href="/blocks/)
      refute html =~ "40% miner"
    end

    test "a coinbase pays no fee, hides nothing, and its flow starts at the new coins", %{
      conn: conn
    } do
      # The node has no getblocksubsidy here, so no output is named.
      ZcashExplorerWeb.StubNode.serve([tx(@coinbase) |> Map.put("confirmations", 19)])
      {_conn, html} = tx_page(conn, @coinbase, 200)
      text = tx_text(html)

      refute text =~ "paid out at"
      # 81 blocks to go at 25 s: 33.75 min, to the nearest minute
      assert text =~ "Final in ≈ 34 min at 25 s per block"
      # the miner's own words, once, tagged, in the technical details
      assert text =~ "Coinbase text self-declared 🌸 Mined by milledgeville Advanced"
      assert count(main_text(html), "Mined by milledgeville") == 1
      refute text =~ "nothing checks it"

      # From the new coins to each output; no output named without the reward.
      assert text =~
               "Flow Inputs and outputs From ZEC New coins and fees 0.45882094 " <>
                 "To ZEC t1PEp2GJLSdhDfCKqc2J211WKDUS1NfoQNy 0.41715428 " <>
                 "t1MkHnkxVjNpNbCrSs3AJ8J7ZSp6NTYiUcG 0.04166666 " <>
                 "Fee No fee " <>
                 "Show as diagram getrawtransaction · vout"

      refute text =~ "Hidden by design"
      refute html =~ ~s(class="tape)
      # The list says what a coinbase is: no "What this means", no panel.
      refute html =~ ~s(class="tx-ph")
      # Without the block's reward, no reward row.
      refute text =~ "Block reward"
      # no fee, so no fee formula
      refute text =~ "How the fee is computed"
      assert html =~ ~s(<text class="fl-h" x="0" y="16">New coins</text>)
      assert html =~ "Coinbase · new coins and fees"
      assert html =~ ">vout 1</text>"
      refute text =~ "Pools touched"
      assert html =~ ~s(Advanced<span class="z">versiongroupid · locktime</span>)
    end

    test "a coinbase's drawing names whom each output pays, in place of the lead", %{
      conn: conn
    } do
      serve_block(block(19))
      {_conn, html} = tx_page(conn, @coinbase, 200)

      assert html =~ ~s(<text class="fl-m fl-r" x="1260" y="89">Miner</text>)
      assert html =~ ~s(<text class="fl-m fl-r" x="1260" y="181">Zcash Community Grants</text>)
      # The phone's boxes take the width (no fee line), so the name fits beside the address.
      assert html =~ ~s(<text class="fl-m fl-r" x="342" y="364">Zcash Community Grants</text>)
      refute html =~ ">vout 0</text>"
      assert html =~ "Out: Miner, t1PEp2G"
      assert html =~ "; Zcash Community Grants, t1MkHnk"
      refute tx_text(html) =~ "to the miner"

      # What its outputs do not show, once, in the technical details.
      text = tx_text(html)

      assert text =~
               "Block reward The miner's output includes 0.00048760 ZEC of fees. " <>
                 "0.06249999 ZEC went to the Lockbox. 0.00073140 ZEC of the 0.00121900 ZEC " <>
                 "in fees was removed from supply. The block's reward"

      assert html =~ ~s(<a href="/blocks/3674502#reward-h">The block's reward</a>)

      for fact <- ["0.00048760", "0.06249999", "0.00073140", "0.00121900"],
          do: assert(count(main_text(html), fact) == 1, "#{fact} is not on the page once")
    end

    test "a coinbase from NU8 pays the miner only; each lockbox's share is named", %{conn: conn} do
      serve_nu8_block(19)
      {_conn, html} = tx_page(conn, @coinbase, 200)
      text = tx_text(html)

      assert text =~
               "From ZEC New coins and fees 0.41715428 To ZEC t1PEp2GJLSdhDfCKqc2J211WKDUS1NfoQNy Miner 0.41715428 Fee No fee"

      # its one output, in both drawings, is the miner's
      assert Regex.scan(~r{<text class="fl-m fl-r"[^>]*>([^<]*)</text>}, html,
               capture: :all_but_first
             ) ==
               [["Miner"], ["Miner"]]

      refute html =~ "Grants"

      assert text =~
               "Block reward The miner's output includes 0.00048760 ZEC of fees. " <>
                 "0.06249999 ZEC went to the Lockbox. 0.04166666 ZEC went to the Future Dev and Legal Defense Fund. " <>
                 "0.00073140 ZEC of the 0.00121900 ZEC in fees was removed from supply."

      assert html =~
               ~s|<meta name="description" content="Coinbase: 0.41715428 ZEC paid out at #3,674,502: 0.41715428 to the miner (incl. 0.00048760 fees).|
    end

    test "a v7 coinbase (NU8): Coinbase, its outputs, its text, and no fee", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)

      Application.put_env(
        :zcash_explorer,
        Zcashex,
        Keyword.put(config, :zcash_network, "testnet")
      )

      # testnet #4,747,972's coinbase as zebra answers it, once final
      ZcashExplorerWeb.StubNode.serve([tx(@v7) |> Map.put("confirmations", 120)])
      {conn, html} = tx_page(conn, @v7_txid, 200)
      text = tx_text(html)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      assert html =~ ~s(<span class="stamp stamp-final">)
      assert html =~ ~s(<a class="num" href="/blocks/4747972">)

      assert text =~
               "From TAZ New coins and fees 0.26041666 To TAZ tmTwLU5Y855hfBZ25ZaWuTvcrqjrCMFAZR9 0.26041666 Fee No fee"

      refute html =~ ~s(aria-describedby="kt-fee")
      assert text =~ "Coinbase text self-declared 🌸 Foundry Zcash Pool #PrivacyMatters"
      assert html =~ ~s(<dd><span class="b num">7</span></dd>)
      # the node gave no subsidy: the reward is not guessed
      refute text =~ "Block reward"

      assert html =~
               ~s(<meta name="description" content="Coinbase: 0.26041666 TAZ paid out at #4,747,972.">)
    end

    test "fully shielded: the pool's amount on both sides is sealed; the fee is the Fee card's",
         %{
           conn: conn
         } do
      fully = "b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e"
      ZcashExplorerWeb.StubNode.serve([tx(fully) |> Map.put("confirmations", 19)])
      {_conn, html} = tx_page(conn, fully, 200)

      assert tx_text(html) =~
               "From ZEC Ironwood Sender hidden by design Hidden by design " <>
                 "To ZEC Ironwood Recipient hidden by design Hidden by design " <>
                 "Fee derived 0.00010000 ZEC"

      assert count(main_text(html), "0.00010000") == 1
    end

    test "transparent: inputs resolved through their funding transactions", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([
        tx(@transparent),
        tx("funding_ed1a7cb9c3b031df4e33db15f903d2ec77bf8cc4b681a417d35bd4a1699af654"),
        tx("funding_eabaf621a01376497f5bef022982cea95f2e43efebed8f81ba57c1b44667238f")
      ])

      {_conn, html} = tx_page(conn, @transparent, 200)
      text = tx_text(html)

      # Every input and output, each linking to its address.
      assert text =~
               "From ZEC t1UdNSmCCR9vyVv8mioTsiGTVYj86QD67WH 0.03055241 " <>
                 "To ZEC t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F 0.03034541 Fee"

      assert text =~ "it never expires. No expiry"
      refute text =~ "Hidden by design"

      assert text =~
               "What this means Anyone can follow these addresses and everything they do next."

      assert html =~ ">Transaction</text>"
      refute html =~ "everything here is public"

      assert html =~
               ~s(<a class="mono" href="/address/t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F">)

      refute text =~ "Node Side Amount"
    end

    test "a long side lists five rows, the rest folded under Show n more", %{conn: conn} do
      base = tx(@transparent)
      out = hd(base["vout"])
      outs = for n <- 0..6, do: Map.put(out, "n", n)
      ZcashExplorerWeb.StubNode.serve([Map.put(base, "vout", outs)])
      {_conn, html} = tx_page(conn, @transparent, 200)

      [_, to_side] = String.split(html, ~s(id="io-to"), parts: 2)
      [shown, rest] = String.split(to_side, ~s(<details class="io-rest">), parts: 2)
      assert count(shown, ~s(href="/address/t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F")) == 5
      assert tx_text(rest) =~ ~r/^\s*Show 2 more/

      assert count(
               rest |> String.split("</details>") |> hd(),
               ~s(href="/address/t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F")
             ) == 2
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

      assert html =~
               ~s(<meta name="description" content="Mixed: 1 transparent input and 1 output plus a shielded part in Sapling.")

      # The pool, with no net change, on the From side beside the inputs: its
      # amount sealed, never 0. (the input's funding transaction is not
      # served: its value is not known)
      assert text =~
               "From ZEC Sapling Sender hidden by design Hidden by design Not available Not available " <>
                 "To ZEC t1YNVd3RDPyhKPpnAkEgff3LHYw9rmPH82F 0.03034541 Fee Not available"

      assert html =~ ">1 spend and 1 output</text>"
      # Nothing left for What this means to say about a mixed transaction.
      refute text =~ "What this means"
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
               "Transaction · error 404 Not found Searched for dfed 0591 caed ec1e 2b19 0555 b0d1 781e " <>
                 "b386 bbcd 0584 4916 5cbd 48c8 c49f 1973 " <>
                 "Looked in the best chain and in this node’s mempool."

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

    test "the raw route sends only a txid's shape to the node", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/transactions/xyz/raw")

      assert conn.status == 404
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      refute conn.resp_body =~ "xyz"
      refute_received {:rpc, "getrawtransaction", _params}
    end

    test "zebra 8.0's not-found wording is a 404 too, on the page and the raw route", %{
      conn: conn
    } do
      ZcashExplorerWeb.StubNode.serve(
        [],
        [],
        nil,
        "Transaction not found in mempool or best chain"
      )

      {conn, html} = tx_page(conn, @dfed, 404)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert html =~ "<title>Transaction not found · Zcash Explorer</title>"

      conn = get(build_conn(), "/transactions/#{@dfed}/raw")
      assert conn.status == 404
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a final page whose inputs the node could not resolve is not kept for a day", %{
      conn: conn
    } do
      # The funding transaction is missing, so the sender and the fee are unknown.
      ZcashExplorerWeb.StubNode.serve([tx(@transparent)])
      {conn, html} = tx_page(conn, @transparent, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert tx_text(html) =~ "Fee Not available"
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

      assert text =~
               "From TAZ Ironwood Sender hidden by design 70.00170000 To TAZ"

      assert html =~ ~s(<meta name="description" content="Deshielding: 70.00000000 TAZ left)
      refute text =~ "ZEC"
      refute text =~ "ZIP 235"
      refute html =~ "40% miner"
    end

    test "NU8: post-quantum outputs and inputs are listed, and the fee is the one stated",
         %{conn: conn} do
      # #3,685,000's 83f66776… sends Ironwood value to a post-quantum output;
      # #3,685,005's 309b61c5… spends two (2b0b16f3…'s and 8c28b3a8…'s) into Ironwood.
      out = "83f66776cfa231520328e554f860648cc35b5fd8887a9dd87538803c9cc55024"
      into = "309b61c56ad4a7c971dd8a902592eba8c5f7495fc9ce3610290fd090b1413b45"

      ZcashExplorerWeb.StubNode.serve(
        for id <- [
              out,
              into,
              "2b0b16f36501d4afbfc6cfa5ccc22f97e9aea8e880c344808933d3a9e736d3c6",
              "8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1"
            ],
            do: tx("v7_" <> id)
      )

      {_conn, html} = tx_page(conn, out, 200)
      text = tx_text(html)
      assert text =~ "Deshielding"
      assert text =~ "From ZEC Ironwood Sender hidden by design 0.00204000"
      assert text =~ "To ZEC Post-quantum output 0.00200000"
      assert text =~ "Fee 0.00004000"
      assert text =~ "The transaction states its fee"
      refute html =~ "kt-fee"
      refute html =~ ">derived<"
      refute text =~ "Not available"

      {_conn, html} = tx_page(conn, into, 200)
      text = tx_text(html)
      assert text =~ "Shielding"
      assert text =~ "From ZEC Post-quantum input 0.00100000 Post-quantum input 0.00090000"
      assert text =~ "Fee 0.00022000"
      refute text =~ "Not available"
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
        assert text =~ "Flow Inputs and outputs", tx["txid"]

        if m = ZcashExplorer.Transactions.Summary.meaning(tx),
          do: assert(text =~ "What this means " <> m, tx["txid"]),
          else: refute(text =~ "What this means", tx["txid"])

        refute html =~ "tx-lead"
      end
    end

    test "only a txid's shape reaches the node, and nothing else is printed back", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([])
      {conn, html} = tx_page(conn, "zxviews1qqqqqqqq", 404)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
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

  # Block #3,674,502 as NU8 (#3,685,000) would have mined it: its coinbase
  # pays only the miner, and the ZCG share goes into the fdldf pool (ZIP
  # 1018's lockbox) instead of the transparent pool.
  @zcg 4_166_666

  defp nu8_block(confirmations) do
    Map.update!(block(confirmations), "valuePools", fn pools ->
      for(
        %{"id" => id} = pool <- pools,
        do:
          if(id == "transparent",
            do: Map.update!(pool, "valueDeltaZat", &(&1 - @zcg)),
            else: pool
          )
      ) ++
        [
          %{
            "id" => "fdldf",
            "chainValueZat" => @zcg,
            "valueDeltaZat" => @zcg,
            "monitored" => false
          }
        ]
    end)
  end

  defp serve_nu8_block(confirmations) do
    txs =
      for(id <- block_fixture("getblock_3674502")["tx"], do: tx(id)) ++
        [
          tx("funding_ed1a7cb9c3b031df4e33db15f903d2ec77bf8cc4b681a417d35bd4a1699af654"),
          tx("funding_eabaf621a01376497f5bef022982cea95f2e43efebed8f81ba57c1b44667238f")
        ]

    txs =
      for tx <- txs,
          do:
            if(tx["txid"] == @coinbase, do: Map.update!(tx, "vout", &Enum.take(&1, 1)), else: tx)

    serve_block(nu8_block(confirmations),
      txs: txs,
      subsidy: block_fixture("getblocksubsidy_3685000")
    )
  end

  # The page's own text, without the shell (the strip states the target too).
  defp main_text(html) do
    [_, main] = String.split(html, "<main", parts: 2)
    [main, _] = String.split(main, "</main>", parts: 2)
    tx_text("<main" <> main)
  end

  defp count(text, fact), do: length(String.split(text, fact)) - 1

  test "a transaction's kind stamp carries what the kind reveals; the stepper explains itself",
       %{conn: conn} do
    ZcashExplorerWeb.StubNode.serve([tx(@dfed) |> Map.put("confirmations", 66)])
    {_conn, html} = tx_page(conn, @dfed, 200)

    assert html =~
             ~s(<div class="stamps"><span class="tt mt" tabindex="0" aria-describedby="kt-kind"><span class="stamp">)

    assert html =~
             ~s(id="kt-kind" role="tooltip" aria-hidden="true"><b>Reveals</b> <span class="l">the amount and the public recipient; not the sender.</span>)

    # The kind stamp and the Fee card's DERIVED.
    assert count(html, ~s(class="tt mt")) == 2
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

      # The head: the status, H1, the time, the neighbours. No lead; the hash
      # is in the header section, last.
      assert text =~
               "Confirmed 19 of 100 Block #3,674,502 Dec 14, 2026, 02:30:28 UTC " <>
                 "Previous block #3,674,501 (2 tx) Next block #3,674,503 (2 tx)"

      # The rail: when it becomes final, said once. The table numbers the
      # transactions, so the rail has no count.
      assert text =~
               "Finality Final when the tip reaches #3,674,601, ≈ 34 min at 25 s per block. " <>
                 "What's inside"

      # The header, last: the hash with copy, the difficulty.
      assert text =~
               "Header Hash and difficulty " <>
                 "Block hash 0000 0000 0023 191e 34cd a8a1 889f 5d45 9b56 b48f 66af fa82 a071 52e7 3b25 dd32 " <>
                 "Difficulty 113,717,857.08"

      assert html =~ ~s(data-copy="#{@block_hash}")

      # Reward: the figure row, the split, the fees on their own scale, the check.
      assert text =~
               "The block reward getblocksubsidy(3674502) · fees from getblock 3674502 1 · exact " <>
                 "0.41666668 Miner + 0.04166666 Zcash Community Grants + 0.06249999 Lockbox = 0.52083333 ZEC Block subsidy " <>
                 "Subsidy split Shares fixed by ZIP 1015 80% 8% t1MkHnk… 12% Not circulating"

      assert text =~
               "Plus fees · own scale 0.00121900 ZEC Split by ZIP 235, since NU7 (#3,543,405) " <>
                 "40% · Miner 0.00048760 60% · Removed from supply 0.00073140 Network Sustainability Mechanism"

      # The check names its parts: the figures above give their amounts.
      assert text =~
               "The coinbase adds up derived The coinbase pays outputs 0.45882094: " <>
                 "the miner's subsidy and share of fees, plus the share of ZCG. The lockbox's share is not an output."

      # What's inside: the chips, the Transactions table, then the bracket
      # and BlockFinal2's tiles under their own heading.
      assert text =~
               "What's inside Transactions " <>
                 "Highlight transactions by kind or by pool touched All Coinbase 1 Fully shielded 1 Pool migration 1 " <>
                 "Shielding 1 Deshielding 1 Transparent 5 Pool touched Ironwood 3 Sapling 1 Orchard 1 Tx Kind"

      assert text =~ "Fee 0.00003000 9,313 B Transactions by kind Touched a shielded pool"

      assert html =~ ~s(<input class="sr" type="radio" name="f" id="f-all" checked>)
      assert html =~ ~s(style="--l:13.46")
      assert length(String.split(html, ~s(<a class="tile ))) == 11

      # A tile is its glyph and number, and links to its row by txid: the
      # table holds the rest. A wallet links /blocks/<height>#tx-<txid> the
      # same way, and the browser never sends the txid.
      [_, txid] =
        Regex.run(
          ~r|href="#tx-([0-9a-f]{64})" data-k="fully" data-p="ironwood" style="--x:13.46;--y:0.00;--w:21.80;--h:100.00" aria-label="Tx 8, fully shielded"|,
          html
        )

      assert html =~ ~s(<tr id="tx-#{txid}" data-k="fully" data-p="ironwood">)

      assert html =~ ~s(data-k="migration" data-p="ironwood orchard")
      refute html =~ ~s(<span class="card")
      refute text =~ ~r/Tx \d+ of/

      assert text =~
               "Area is size in bytes (943 B minimum). Those under the bracket carry 36,392 B."

      # The Transactions table, always open: every transaction with its summary and exact fee.
      assert text =~
               "Tx Kind Txid Summary Fee (ZEC) Size " <>
                 "1 Coinbase 2ec6 a6f3 … 8789 Pays the block reward No fee 174 B " <>
                 "2 Transparent 709c dd3a … a95d 1 input → 1 output, 0.03034541 ZEC . Fee 0.00020700 207 B"

      # What a kind reveals is its mark's tooltip, not a sentence per row.
      assert text =~
               "8 Fully shielded b8e9 e1f1 … 703e Value moved inside the Ironwood pool. " <>
                 "Fee 0.00010000 9,166 B"

      refute text =~ "Every address and amount is public."

      assert html =~
               ~s(<td><span class="tt mt" tabindex="0" aria-describedby="kt-k8"><span class="kd">)

      # The source, under the answers: in Data & definitions.
      assert text =~ "Data & definitions getblock 3674502 2 · exact A tile"
      # The coinbase's txid is row 1's: the check does not repeat it.
      assert count(
               html,
               ~s(href="/transactions/2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789")
             ) == 1

      assert html =~ ~s(<table class="t dense blk-t" aria-labelledby="inside-h">)
      # On phones a row stacks without its header, so its fee says "Fee".
      assert html =~ ~s(<td class="r num"><span class="ph-l">Fee </span>)

      assert html =~
               ~s(<a class="mono" href="/transactions/b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e")

      refute text =~ "Show as table"
      refute text =~ "Total"

      # The chart recipe's downloads, by hash like the page's own getblock 2.
      assert html =~ ~s(href="/blocks/#{@block_hash}/transactions.csv" download)
      assert html =~ ~s(href="/blocks/#{@block_hash}/map.svg" download)
      assert text =~ "Download the transactions as CSV Download the map as SVG Data & definitions"

      # This block moved, after the reward: the four pools that changed, on
      # one scale. Its end is the largest change, which Ironwood's figure gives.
      assert text =~
               "Pools This block moved Net change per pool (valueDelta, getblock 3674502 1) · " <>
                 "one scale for all four Ironwood +32.80866050 ZEC out 0 in"

      refute text =~ "±"

      assert text =~ "Transparent −28.99719512 ZEC"
      refute text =~ "Sprout +"

      refute html =~
               ~s(<span class="pool"><span class="sw p-lockbox dots" aria-hidden="true"></span>Lockbox</span>)

      # Capacity and coinbase.
      assert text =~
               "Size, interval and coinbase text getblock 3674502 1 · exact Size 39,215 B of 2,000,000 B 1.96%"

      assert text =~ "Transactions 37,727 B, header 1,487 B, transaction count 1 B."
      assert text =~ "Interval 58 s after #3,674,501 this block 0 s target 25 s 60 s 90 s 120 s"
      # Read by its pushes, as the transaction page reads it.
      assert text =~ "// height push 03 86 11 38 = 3,674,502 🌸 Mined by milledgeville"
      assert text =~ "Coinbase text self-declared vin[0].coinbase"

      # Each fact once (rule 10): the interval, the target, the confirmations,
      # the final height, the size, the fees and the coinbase's outputs.
      body = main_text(html)

      for {fact, n} <- [
            {"58 s", 1},
            {"target 25 s", 1},
            {"19 of 100", 1},
            {"#3,674,601", 1},
            {"39,215", 1},
            {"0.00121900", 1},
            {"0.45882094", 1},
            {"0.41666668", 1},
            {"0.06249999", 1},
            {"Self-declared", 0}
          ],
          do: assert(count(body, fact) == n, "#{fact} appears #{count(body, fact)} times")

      for repeat <- [
            "final in",
            "Confirmations",
            "Mined 58 s",
            "mined 58 s",
            "touched a shielded pool",
            "reorg window",
            "went to the miner",
            "Paid in the coinbase",
            "Added to the miner",
            "taken out of circulation",
            "Nothing checks it",
            "was mined at",
            "of 37,727",
            "2 MB limit"
          ],
          do: refute(body =~ repeat, "the page repeats #{repeat}")

      for absent <- ["SAMPLE", "sample", "24h", "mean", "median", "data-age", " ago"],
          do: refute(text =~ absent, "the page says #{absent}")
    end

    test "answers first: the status and the transactions, then the reward, the pools, the header",
         %{conn: conn} do
      serve_block(block(19))
      {_conn, html} = block_page(conn, 3_674_502, 200)
      at = &(:binary.match(html, &1) |> elem(0))

      # spec rule 11, in the HTML (phones keep the same order)
      order = [
        ~s(class="stamp stamp-confirmed"),
        ~s(id="blk-h1"),
        ~s(class="small num blk-time"),
        ~s(id="inside-h"),
        ~s(id="f-all"),
        ~s(<tr id="tx-#{@coinbase}"),
        ~s(<tr id="tx-0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e"),
        ~s(class="map-h"),
        ~s(class="tiles"),
        ~s(id="reward-h"),
        ~s(id="moved-h"),
        ~s(id="cap-h"),
        ~s(id="hdr-h"),
        ~s(aria-label="Copy block hash"),
        ">Difficulty<"
      ]

      assert Enum.map(order, at) == Enum.sort(Enum.map(order, at))
    end

    test "the Key is on its marks: the confirming stamp and DERIVED", %{conn: conn} do
      serve_block(block(19))
      {_conn, html} = block_page(conn, 3_674_502, 200)

      assert html =~
               ~s(<div class="stamps num"><span class="tt mt" tabindex="0" aria-describedby="kt-st"><span class="stamp stamp-confirmed">)

      assert html =~
               ~s(id="kt-st" role="tooltip" aria-hidden="true"><b>In a block,</b> <span class="l">but the network)

      assert html =~ ~s(aria-describedby="kt-cb"><span class="tag tag-derived">derived</span>)
      # the stamp, DERIVED, the Lockbox's share, and each row's kind (its
      # summary no longer says it)
      assert count(html, ~s(class="tt mt")) == 13

      assert html =~
               ~s(aria-describedby="kt-r2"><span class="sw-name"><span class="sw p-lockbox dots" aria-hidden="true"></span>Lockbox</span>)
    end

    test "final: the gold Final stamp and UTC only, cached for a day", %{conn: conn} do
      Cachex.put(:app_cache, "metrics", @metrics)
      serve_block(block(120))
      {conn, html} = block_page(conn, @block_hash, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      text = tx_text(html)
      assert text =~ "Final Block #3,674,502 Dec 14, 2026, 02:30:28 UTC"

      # The head stamp says Final; the rail says only why.
      assert text =~
               "Finality Final after 100 confirmations: the network can no longer replace this block. " <>
                 "What's inside"

      refute text =~ "Zebra never"

      assert count(html, ~s(class="stamp stamp-final")) == 1
      # the rail says what Final means, so the stamp has no tooltip
      assert html =~ ~s(<div class="stamps num"><span class="stamp stamp-final">)
      refute text =~ "Past the reorg window"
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

    test "the block an upgrade activated at says so, once", %{conn: conn} do
      nu = %{"name" => "NU6.3", "activationheight" => 3_674_502, "status" => "active"}
      Cachex.put(:app_cache, "metrics", Map.put(@metrics, "upgrades", %{"x" => nu}))
      serve_block(block(120))
      {_conn, html} = block_page(conn, @block_hash, 200)

      assert html =~
               ~s(<p class="small blk-nu">The first block of NU6.3. <a href="/upgrades">Network upgrades</a></p>)

      assert count(html, "The first block of") == 1

      Cachex.put(:app_cache, "metrics", @metrics)
      refute html_response(get(conn, "/blocks/#{@block_hash}"), 200) =~ "The first block of"
    end

    test "the last block before NU8: Miner, Zcash Community Grants and Lockbox", %{conn: conn} do
      # zebra 8.0.0's getblocksubsidy at #3,684,999, on #3,674,502's block
      serve_block(block(19), subsidy: block_fixture("getblocksubsidy_3684999"))
      text = tx_text(elem(block_page(conn, 3_674_502, 200), 1))

      assert text =~
               "0.41666668 Miner + 0.04166666 Zcash Community Grants + 0.06249999 Lockbox = 0.52083333 ZEC Block subsidy " <>
                 "Subsidy split Shares fixed by ZIP 1015 80% 8% t1MkHnk… 12% Not circulating"

      assert text =~
               "the miner's subsidy and share of fees, plus the share of ZCG. The lockbox's share is not an output."
    end

    test "from NU8: Miner, Lockbox and the Future Dev and Legal Defense Fund", %{conn: conn} do
      serve_nu8_block(19)
      {_conn, html} = block_page(conn, 3_674_502, 200)
      text = tx_text(html)

      assert text =~
               "0.41666668 Miner + 0.06249999 Lockbox + 0.04166666 Future Dev and Legal Defense Fund " <>
                 "= 0.52083333 ZEC Block subsidy " <>
                 "Subsidy split Shares fixed by ZIP 1015 and 1018 80% 12% Not circulating 8% Not circulating"

      # three segments, each lockbox in its pool's dots
      assert html =~
               ~s(<span class="coin" style="--w:80.00"></span><span class="p-lockbox dots" style="--w:12.00"></span><span class="p-fdldf dots" style="--w:8.00"></span>)

      assert html =~
               ~s(id="kt-r2" role="tooltip" aria-hidden="true"><b>Not circulating:</b> <span class="l">set aside by the protocol under ZIP 1018.</span>)

      # The coinbase pays only the miner, and still adds up: no ZCG output expected.
      assert text =~
               "The coinbase adds up derived The coinbase pays outputs 0.41715428: " <>
                 "the miner's subsidy and share of fees. The lockboxes' shares are not outputs."

      refute text =~ "Grants"
      refute text =~ "ZCG"
      # fees from the coinbase identity, fdldf aside, as before NU8
      assert text =~ "Plus fees · own scale 0.00121900 ZEC"

      # This block moved: the circulating pools only; Reward shows each lockbox's share.
      [moved] = Regex.run(~r{id="moved-h".*?</section>}s, html)
      refute moved =~ ~r/fdldf|Legal Defense/
      assert tx_text(moved) =~ "Transparent −29.03886178 ZEC"
      # no zebra upgrades cached: Sapling's planned tag is not claimed
      refute moved =~ "Deposits close"
    end

    test "This block moved tags Sapling \"Deposits close in NU8\" only while NU8 is pending" do
      serve_block(block(19))

      moved = fn status ->
        nu8 = %{"name" => "NU8", "activationheight" => 3_685_000, "status" => status}
        Cachex.put(:app_cache, "metrics", %{"upgrades" => %{"42e13092" => nu8}})
        {_conn, html} = block_page(build_conn(), 3_674_502, 200)
        hd(Regex.run(~r{id="moved-h".*?</section>}s, html))
      end

      assert tx_text(moved.("pending")) =~
               "Sapling −3.33371344 ZEC out 0 in Deposits close in NU8"

      refute moved.("active") =~ "Deposits close"
    end

    test "a v7 coinbase (NU8): no inputs, its data's text, no fee", %{conn: conn} do
      v7 = tx(@v7)

      block =
        block(120)
        |> Map.merge(%{"height" => v7["height"], "hash" => v7["blockhash"], "tx" => [v7["txid"]]})
        |> Map.drop(~w(previousblockhash nextblockhash valuePools))

      serve_block(block, txs: [v7], subsidy: nil, neighbours: 0)
      {_conn, html} = block_page(conn, v7["blockhash"], 200)
      text = tx_text(html)

      assert text =~ "1 Coinbase bc30 54af … e22e Pays the block reward No fee 141 B"
      assert html =~ ~s(<span class="mono cb-src">coinbase.coinbaseData</span>)
      assert text =~ "🌸 Foundry Zcash Pool #PrivacyMatters"
      refute text =~ "height push"
      refute text =~ "no readable text"
      # no subsidy from this node: said so, nothing made up
      assert text =~ "The block reward Not available"
    end

    test "a block of one transaction: its row, no chips and no map", %{conn: conn} do
      serve_block(Map.put(block(19), "tx", [@coinbase]), txs: [tx(@coinbase)])
      {_conn, html} = block_page(conn, 3_674_502, 200)

      assert html =~ ~s(<tr id="tx-#{@coinbase}")
      refute html =~ ~s(id="f-all")
      refute html =~ ~s(class="map-h")
      refute html =~ ~s(class="tile)
      refute html =~ "map.svg"
    end

    test "fees the page could not work out are left blank, and said why once", %{conn: conn} do
      # The funding transactions are not served: the transparent inputs' values are unknown.
      serve_block(block(19), txs: for(id <- block_fixture("getblock_3674502")["tx"], do: tx(id)))
      {_conn, html} = block_page(conn, 3_674_502, 200)

      refute html =~ "Not available</td>"

      assert tx_text(html) =~
               "A blank fee is not worked out here: the node did not give the value of every " <>
                 "input it spends. Each transaction's page has its fee."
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

      refute html =~ "transactions.csv"

      # The numbered list has the count, the note says why only txids, then the source.
      assert text =~
               "What's inside Transactions 1 2ec6 a6f3 … 8789 coinbase 2 0000 0000 … 0001"

      refute text =~ "Transactions 261"
      refute text =~ "261 transactions"
      # A private link (#tx-<txid>) reaches its item here too.
      assert html =~ ~s(<li id="tx-#{List.last(ids)}">)

      assert text =~
               "A block of more than 250 transactions is listed by txid; each transaction's page " <>
                 "gives its kind, size and fee. getblock 3674502 1 · exact"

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
      # The head stamp says it; the rail has no finality, the banner only what follows.
      assert text =~ "Replaced by reorg Block #3,674,502"

      assert text =~
               "Previous block #3,674,501 (2 tx) Next block #3,674,503 (2 tx) Its transactions"

      assert count(main_text(html), "Replaced by reorg") == 1
      refute text =~ "Finality"
      refute html =~ "blk-rail"

      # The Block board's banner, under the head.
      assert text =~
               "Its transactions may be in the replacing block or back in the mempool. " <>
                 "Go to the replacing block What's inside"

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

      assert text =~ "Confirmed 19 of 100 Block #3,674,502"
      assert text =~ "Final when the tip reaches #3,674,601. "
      refute text =~ "25 s"
      # No target: the gauge's axis keeps its quarters.
      assert text =~ "this block 0 s 30 s 60 s 90 s 120 s"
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
      assert html_response(conn, 404) =~ "<h1>Not found</h1>"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "with the node down it is a 503, not a 404", %{conn: conn} do
      conn = get(conn, "/blocks/3674502")
      assert html_response(conn, 503) =~ "This node did not answer."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a height counted from the tip moves every block: sent, uncached, to the height", %{
      conn: conn
    } do
      # The tip is #3,674,503, so zebra reads -2 as #3,674,502.
      serve_block(block(120))
      conn = get(conn, "/blocks/-2")
      assert redirected_to(conn, 302) == "/blocks/3674502"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert_received {:rpc, "getblockheader", ["-2"]}
      refute_received {:rpc, "getblock", _params}

      conn = get(build_conn(), "/blocks/-1/map.svg")
      assert redirected_to(conn, 302) == "/blocks/3674503/map.svg"
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      # "-" spelled %2D: the decoded height, never back to the same URL.
      conn = get(build_conn(), "/blocks/%2D2/transactions.csv")
      assert redirected_to(conn, 302) == "/blocks/3674502/transactions.csv"

      conn = get(build_conn(), "/blocks/-99999999")
      assert html_response(conn, 404) =~ "<h1>Not found</h1>"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "a height counted from the tip with the node down is a 503", %{conn: conn} do
      conn = get(conn, "/blocks/-150")
      assert html_response(conn, 503) =~ "This node did not answer."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end

  describe "GET /pools" do
    # The node's own answers, recorded Dec 18 2026: getblockchaininfo at
    # #3,688,552 and getblock 3428143 1 (NU6.3's activation block).
    @chain "../fixtures/chain/getblockchaininfo_3688552.json"
           |> Path.expand(__DIR__)
           |> File.read!()
           |> Jason.decode!()
    @nu63 "../fixtures/block/getblock_3428143.json"
          |> Path.expand(__DIR__)
          |> File.read!()
          |> Jason.decode!()

    defp warm_pools(metrics \\ @chain) do
      Cachex.put(:app_cache, "metrics", metrics)
      Cachex.put(:app_cache, "nu63_pools", Map.take(@nu63, ~w(height time valuePools)))
    end

    test "the node's pools sum to its chainSupply, and the page says so", %{conn: conn} do
      zats = for pool <- @chain["valuePools"], do: pool["chainValueZat"]
      assert Enum.sum(zats) == @chain["chainSupply"]["chainValueZat"]

      %{pools: pools, supply: supply} = ZcashExplorer.Home.privacy(@chain)
      assert Enum.sum(for {_id, zat} <- pools, do: zat) == supply

      warm_pools()
      html = html_response(get(conn, "/pools"), 200)
      assert text(html) =~ "Total = chainSupply 17,101,750.88593188 100.00%"
      assert text(html) =~ "3 of 3 pass"
      assert text(html) =~ "Pools sum exactly to chainSupply"
      assert text(html) =~ "81.44% of the 21M cap issued"
    end

    test "says so when the pools do not sum to chainSupply", %{conn: conn} do
      warm_pools(put_in(@chain, ["chainSupply", "chainValueZat"], 1_710_175_088_593_189))
      html = text(html_response(get(conn, "/pools"), 200))
      assert html =~ "2 of 3 pass"
      assert html =~ "Pools sum to 17,101,750.88593188 ZEC, not chainSupply"
      refute html =~ "Pools sum exactly"
    end

    test "is v2, public for 15s, without a cookie, and in the nav", %{conn: conn} do
      warm_pools()
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/pools")
      html = html_response(conn, 200)
      # read from the warmers' cache alone
      refute_received {:rpc, _method, _params}

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      assert html =~ ~s(<body class="zx">)
      assert html =~ ~s(<a class="navlink" href="/pools" aria-current="page">Pools</a>)
      # The lead: the shielded total, which no row and not the strip gives.
      assert text(html) =~ "Value pools 4,915,255 ZEC sits in the shielded pools."
    end

    test "is 503 and not cached on a cold cache, inside the shell", %{conn: conn} do
      conn = get(conn, "/pools")
      html = html_response(conn, 503)

      assert get_resp_header(conn, "cache-control") == ["no-store"]
      assert html =~ ~s(<header class="zx band">)
      assert text(html) =~ "Value pools Not available"
    end

    test "lists the ZIP 233 removals the final blocks hold, or says it is still counting",
         %{conn: conn} do
      warm_pools()
      assert text(html_response(get(conn, "/pools"), 200)) =~ "Counting from NU8"

      Cachex.put(:app_cache, "post_quantum", %{
        "height" => 3_688_400,
        "final" => 3_688_400,
        "coins" => %{},
        "removals" => []
      })

      html = html_response(get(conn, "/pools"), 200)
      assert text(html) =~ "No transaction has removed value yet."

      assert text(html) =~
               "ZIP 1018 asks the Zcash Community Grants Committee to remove 50,000 ZEC"

      rows = [
        [String.duplicate("a", 64), 3_686_000, 2_500_000_000_000],
        [String.duplicate("b", 64), 3_688_000, 7]
      ]

      Cachex.put(:app_cache, "post_quantum", %{
        "height" => 3_688_400,
        "final" => 3_688_400,
        "coins" => %{},
        "removals" => rows
      })

      html = html_response(get(conn, "/pools"), 200)

      assert text(html) =~ "25,000.00000007 ZEC removed in 2 transactions."
      assert html =~ ~s(href="/transactions/#{String.duplicate("b", 64)}")
      # newest first
      [first | _] = Regex.run(~r{href="/transactions/(\w)}, html, capture: :all_but_first)
      assert first == "b"
    end

    test "lists zebra's pools in display order with their status", %{conn: conn} do
      warm_pools()
      html = html_response(get(conn, "/pools"), 200)

      names = for [_, id] <- Regex.scan(~r/<tr id="pool-([a-z]+)"/, html), do: id
      assert names == ~w(ironwood sapling orchard sprout transparent lockbox fdldf)

      assert pool_row(html, "ironwood") =~
               "Ironwood Active since NU6.3 #3,428,143 4,419,564.49371795 25.84%"

      assert pool_row(html, "sprout") =~
               "Sprout Frozen since NU7 #3,543,405 12,224.21094946 0.07%"

      assert pool_row(html, "transparent") =~ "Transparent Public addresses and amounts visible"
      # NU8 is active: zebra can't say whether Sapling's deposits closed.
      assert pool_row(html, "sapling") =~ "Sapling 247,825.03014406 1.45%"
      assert pool_row(html, "fdldf") =~ "Future Dev and Legal Defense Fund Not circulating"
    end

    test "hides an empty unmonitored pool, and lists an unknown one that holds value last, by its id",
         %{conn: conn} do
      extra = [
        %{"id" => "emptypool", "chainValueZat" => 0, "monitored" => false},
        %{"id" => "newpool", "chainValueZat" => 100_000_000, "monitored" => false}
      ]

      warm_pools(Map.update!(@chain, "valuePools", &(extra ++ &1)))
      html = html_response(get(conn, "/pools"), 200)

      refute html =~ "emptypool"
      names = for [_, id] <- Regex.scan(~r/<tr id="pool-([a-z]+)"/, html), do: id
      assert List.last(names) == "newpool"
      assert pool_row(html, "newpool") =~ ~r/^ newpool 1\. 00000000 0\.00%/
    end

    test "compares each pool with NU6.3's activation block, exactly", %{conn: conn} do
      warm_pools()
      html = html_response(get(conn, "/pools"), 200)

      assert pool_row(html, "orchard", "since") =~
               "Orchard 3,661,233.41339978 −3,425,592.41560937"

      assert pool_row(html, "ironwood", "since") =~ "Ironwood 0. 00000000 +4,419,564.49371795"
      assert text(html) =~ "Net +255,644.47038708"
      assert text(html) =~ "valuePools at #3,428,143 (Jul 28, 2026) and #3,688,552"
    end

    test "leaves the comparison out until the NU6.3 block is cached", %{conn: conn} do
      Cachex.put(:app_cache, "metrics", @chain)
      html = html_response(get(conn, "/pools"), 200)
      assert text(html) =~ "Since NU6.3 How the pools changed Not available"
    end

    test "says what each of the 7 kinds reveals, where the transaction page links", %{conn: conn} do
      warm_pools()
      html = html_response(get(conn, "/pools"), 200)
      [kinds] = Regex.run(~r{<section[^>]* id="kinds".*?</section>}s, html)

      assert length(Regex.scan(~r/<li>/, kinds)) == 7
      assert text(kinds) =~ "Fully shielded Reveals only the fee and the pools touched."
      assert text(kinds) =~ "Transparent Reveals everything: addresses and amounts."
    end

    defp pool_row(html, id, prefix \\ "pool") do
      [row] = Regex.run(~r{<tr id="#{prefix}-#{id}".*?</tr>}s, html)
      text(row)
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

    test "subtracts NU8's lockbox (fdldf) too: it is not circulating", %{conn: conn} do
      fdldf = %{"id" => "fdldf", "chainValueZat" => 416_666_600, "monitored" => false}
      Cachex.put(:app_cache, "metrics", Map.update!(@metrics, "valuePools", &(&1 ++ [fdldf])))
      # 17,011,812.81207717 before it, less 4.16666600
      assert response(get(conn, "/api/v1/supply?q=circulatingSupply"), 200) == "17011808.64541117"
    end
  end

  # Phase 15. Blocks.Stats is empty in tests, so every page above is the
  # page "without the data"; here each element is checked both ways. The
  # day StubDay gives ends at the tip #3,674,520: 3,455 intervals of 10, 20,
  # 30 or 40 s (mean 25.0, median 30, 9 in 10 within 40), 1,728 transactions
  # besides the coinbases, half of them fully shielded.
  describe "the last 3,456 blocks (Blocks.Stats)" do
    alias ZcashExplorer.StubDay

    defp calls do
      receive do
        {:rpc, method, _params} -> [method | calls()]
      after
        0 -> []
      end
    end

    test "Home: the lane's caption, the mix over the day and the slow end of the interval", %{
      conn: conn
    } do
      warm()
      ZcashExplorerWeb.StubNode.serve([])
      without = text(html_response(get(conn, "/"), 200))

      refute without =~ "24 h"
      assert without =~ "Last 1 block Transactions by kind"
      assert without =~ "Block interval Not available"

      StubDay.fill(3_674_520)
      html = html_response(get(conn, "/"), 200)
      text = text(html)

      assert html =~ ~s(<p class="lane-cap num">24 h mean 25 s · median 30 s</p>)

      assert text =~
               "Last 3,456 blocks (24 h) Transactions by kind getblock · 1,728 non-coinbase · exact"

      assert html =~
               ~s(aria-label="Last 3,456 blocks \(24 h\), 1,728 non-coinbase transactions: fully shielded 864 \(50.0%\), pool migration 0 \(0.0%\))

      assert text =~ "Fully shielded 864 · 50.0%"
      assert text =~ "Block interval 40 s or less, 9 in 10 40 s longest Last 3,456 blocks"
      # the mean and the median are the lane's: said once
      assert count(text, "median") == 1
      refute text =~ "s mean"
      # read from memory
      assert calls() == []
    end

    test "Mempool: next block in, from the measured spacing", %{conn: conn} do
      warm()
      ZcashExplorerWeb.StubNode.serve([])
      refute text(html_response(get(conn, "/mempool"), 200)) =~ "Next block in"

      StubDay.fill(3_674_520)
      text = text(html_response(get(conn, "/mempool"), 200))

      assert text =~
               "Next block in 30 s median 40 s for 9 in 10 Mean 25 s over the last 3,456 blocks (24 h)"

      assert calls() == []
    end

    test "Upgrades: the measured spacing beside NU7's target", %{conn: conn} do
      warm_upgrades()
      ZcashExplorerWeb.StubNode.serve([])
      without = html_response(get(conn, "/upgrades"), 200)
      assert row(without, "Target spacing") == " Target spacing 75 s 25 s "

      StubDay.fill(3_674_520)
      html = html_response(get(conn, "/upgrades"), 200)

      assert row(html, "Target spacing") ==
               " Target spacing 75 s 25 s measured over the last 3,456 blocks: " <>
                 "mean 25 s, median 30 s, 9 in 10 within 40 s, longest 40 s "

      assert calls() == []
    end

    test "a confirming transaction: the wait counts the day's mean, and says so", %{conn: conn} do
      ZcashExplorerWeb.StubNode.serve([tx(@coinbase) |> Map.put("confirmations", 19)])
      {_conn, html} = tx_page(conn, @coinbase, 200)
      assert tx_text(html) =~ "Final in ≈ 34 min at 25 s per block when"
      refute html =~ "24 h mean"

      StubDay.fill(3_674_520)
      {_conn, html} = tx_page(conn, @coinbase, 200)
      text = tx_text(html)
      assert text =~ "Final in ≈ 34 min at 25 s per block (24 h mean)"
      assert count(text, "(24 h mean)") == 2
    end

    test "the wait follows the mean, not the target" do
      tx = %{"confirmations" => 19, "height" => 100}
      day = %{interval: %{mean: 31.4}}

      # 81 blocks at 31.4 s are 42.39 min
      assert {:confirmed, 19, 199, "42 min at 31.4 s per block (24 h mean)"} =
               ZcashExplorerWeb.TransactionView.status(tx, day)

      assert {:confirmed, 19, 199, "34 min at 25 s per block"} =
               ZcashExplorerWeb.TransactionView.status(tx, nil)
    end

    test "a block: its size and interval against the 3,456 blocks before it", %{conn: conn} do
      serve_block(block(19))
      {_conn, html} = block_page(conn, 3_674_502, 200)
      without = calls()
      refute html =~ "blocks before it"
      refute html =~ ~s(class="g-t" style="--x:2.50")

      # #3,671,046 to #3,674,501: three blocks of 50,000 B among 1,000 B ones.
      StubDay.fill(3_674_501)
      {conn, html} = block_page(conn, 3_674_502, 200)
      text = tx_text(html)

      assert text =~
               "37.6× the mean of the 3,456 blocks before it (1,042 B); the largest was 50,000 B."

      assert text =~
               "Of the 3,456 blocks before it, half came within 20 s and 9 in 10 within 40 s."

      # the largest, marked on the size gauge at 2.5% of 2 MB and named for screen readers
      assert html =~ ~s(<span class="g-t" style="--x:2.50"></span>)

      assert html =~
               "39,215 of 2,000,000 bytes used, 1.96%. The largest of the 3,456 blocks before it used 50,000 bytes, 2.50%"

      assert text =~ "≈ 34 min at 25 s per block (24 h mean)."
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      # no node call the page did not make without the store
      assert calls() -- without == []
    end

    test "a final block keeps its day cache with the comparison, and without it", %{conn: conn} do
      serve_block(block(120))
      warm()
      {conn, _html} = block_page(conn, 3_674_502, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]

      StubDay.fill(3_674_501)
      {conn, html} = block_page(build_conn(), 3_674_502, 200)
      assert get_resp_header(conn, "cache-control") == ["public, max-age=86400"]
      assert html =~ "blocks before it"
      # a final page says nothing that moves
      refute html =~ "24 h"
    end

    test "a block with fewer than 3,456 rows before it says nothing", %{conn: conn} do
      serve_block(block(19))
      # the store ends one block short of #3,674,501
      StubDay.fill(3_674_500)
      {_conn, html} = block_page(conn, 3_674_502, 200)
      refute html =~ "blocks before it"
    end
  end

  describe "GET /pools, Phase 15" do
    alias ZcashExplorer.StubDay

    @marks "../fixtures/chain/pool_history_3688552.json"
           |> Path.expand(__DIR__)
           |> File.read!()
           |> Jason.decode!()
           |> Map.fetch!("blocks")

    defp warm_history(marks \\ @marks) do
      fetch = fn h -> Enum.find_value(marks, :error, &(&1["height"] == h && {:ok, &1})) end

      Cachex.put(
        :app_cache,
        "pool_history",
        ZcashExplorer.Home.pool_history(%{}, 3_688_552, fetch)
      )
    end

    test "no history section until all 31 samples are in", %{conn: conn} do
      warm_pools()
      refute html_response(get(conn, "/pools"), 200) =~ ~s(id="history")

      warm_history(tl(@marks))
      refute html_response(get(conn, "/pools"), 200) =~ ~s(id="history")
    end

    test "the history: two charts drawn on the server, and the same figures as a table", %{
      conn: conn
    } do
      warm_pools()
      warm_history()
      ZcashExplorerWeb.StubNode.serve([])
      conn = get(conn, "/pools")
      html = html_response(conn, 200)
      text = text(html)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      # the samples were in the cache: the page asked the node nothing
      refute_received {:rpc, _, _}

      assert text =~
               "History The shielded pools over 30 days getblock · 31 final samples, one every 3,456 blocks · exact"

      assert text =~ "Shielded ZEC by pool · since Nov 17, 2026 Sprout 12,224 Orchard 235,641"

      [_, history] = String.split(html, ~s(id="history"), parts: 2)
      [history, _] = String.split(history, "</section>", parts: 2)

      # inline SVG, no script and no image request
      assert count(history, "<svg viewBox=\"0 0 100 100\"") == 2
      refute history =~ "<script"
      refute history =~ "<img"

      # one band per shielded pool the node lists, the largest at the bottom,
      # each with its pool's mark (hatch, dots), not colour alone
      assert Regex.scan(~r/<i class="pc-band ([^"]+)"/, history) |> Enum.map(&List.last/1) ==
               ["p-ironwood", "p-sapling", "p-orchard hatch", "p-sprout dots"]

      # every band is an outline of 32 points up and 32 back
      [_, clip] =
        Regex.run(~r/class="pc-band p-ironwood" style="--p:polygon\(([^)]*)\)"/, history)

      assert length(String.split(clip, ",")) == 64

      # Ironwood is tall enough to be named on the chart itself
      assert history =~ ~r{<span class="pc-n" style="--y:[\d.]+">Ironwood</span>}
      # NU8 activated inside these 30 days
      assert history =~
               ~r{<span class="pc-nu num[^"]*" style="--x:[\d.]+">NU8 · #3,685,000</span>}

      # the charts' accessible names carry the first and last figures
      assert history =~
               ~r/aria-label="Stacked area chart of shielded ZEC by pool since Nov 17, 2026: Ironwood [\d,]+ then and 4,419,564 now; Sapling [\d,]+ then and 247,825 now; Orchard/

      assert history =~
               ~r/aria-label="Line chart of the shielded share of supply: \d\d\.\d\d% on Nov 17, 2026, 28\.74% now\."/

      # the table: now, then the 31 samples, newest first, every pool listed
      assert history =~ "<summary class=\"dd\">Show as table"
      assert count(history, "<tr>") == 33

      assert text =~
               "Date (UTC) Block Ironwood Sapling Orchard Sprout Transparent Lockbox Future Dev and Legal Defense Fund Shielded share"

      assert text =~
               "Dec 17, 2026 #3,687,552 4,419,127 247,895 235,647 12,224 12,102,782 83,448 106 28.74%"
    end

    test "adoption: the last day's transactions by kind, only with the store's day", %{conn: conn} do
      warm_pools()
      ZcashExplorerWeb.StubNode.serve([])
      without = text(html_response(get(conn, "/pools"), 200))
      refute without =~ "touched a shielded pool"
      assert without =~ "Transactions What each kind reveals Coinbase Reveals"

      StubDay.fill(3_688_552)
      html = html_response(get(conn, "/pools"), 200)
      text = text(html)

      assert text =~
               "Transactions What each kind reveals getblock · last 3,456 blocks (24 h) · exact " <>
                 "50.0% of the last day’s transactions touched a shielded pool: 864 of 1,728, coinbases aside."

      assert html =~
               ~s(<div class="pbar mixbar" role="img" aria-label="Last 3,456 blocks \(24 h\), 1,728 non-coinbase transactions:)

      assert text =~ "Fully shielded 864 · 50.0% Reveals"
      assert text =~ "Transparent 864 · 50.0% Reveals"
      # a coinbase is not counted: no figure beside it
      assert text =~ "Coinbase Reveals"
      refute_received {:rpc, _, _}
    end
  end
end
