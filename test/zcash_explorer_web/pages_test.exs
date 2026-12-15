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
    Cachex.put(:app_cache, "next_halving", {6_132_390, 26_041_666})
  end

  defp text(html), do: html |> String.replace(~r/<[^>]+>/, " ") |> String.replace(~r/\s+/, " ")

  defp row(html, name) do
    [row] = Regex.run(~r{<th scope="row">#{Regex.escape(name)}</th>.*?</tr>}s, html)
    text(row)
  end

  describe "GET /upgrades" do
    test "is v2.1, public for 15s and without a cookie", %{conn: conn} do
      warm_upgrades()
      conn = get(conn, "/upgrades")
      html = html_response(conn, 200)

      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      assert get_resp_header(conn, "set-cookie") == []
      refute html =~ "legacy.css"
      assert html =~ ~s(<body class="zx">)
      assert html =~ ~s(<a class="navlink" href="/upgrades" aria-current="page">Upgrades</a>)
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

      assert row(html, "Overwinter") =~ "#347,500 Jun 26, 2018 Active Transaction expiry"
      assert html =~ ~s(<a href="/blocks/347500">#347,500</a>)
      assert html =~ ~s(<time datetime="2018-06-26T00:00:00Z" data-date>Jun 26, 2018</time>)
      assert row(html, "NU7") =~ "#3,543,405 Nov 6, 2026 Active 25 s blocks"

      assert text(html) =~
               "Next halving #6,132,390, ≈ late Nov 2028 at 25 s per block Subsidy after it 0.26041666 ZEC"
    end

    test "says Not available for what the node could not answer", %{conn: conn} do
      warm_upgrades()
      Cachex.del(:app_cache, "upgrade_time:347500")
      Cachex.put(:app_cache, "next_halving", {3_000_000, 26_041_666})
      html = html_response(get(conn, "/upgrades"), 200)

      # The test node refuses every call.
      assert row(html, "Overwinter") =~ "#347,500 Not available Active"
      assert text(html) =~ "Next halving Not available Subsidy after it Not available"
    end

    test "NU8 without a zebra height", %{conn: conn} do
      warm_upgrades()
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~
               "11 upgrades are active on mainnet. NU8 has no mainnet activation height yet."

      assert row(html, "NU8") =~ "Not set — Not scheduled Draft ZIPs"
      assert html =~ ~s(<a href="#nu8-drafts">Draft ZIPs</a>)
      assert html =~ ~s|<p class="small" id="nu8-drafts">Proposed for NU8 (drafts):|
      assert html =~ ~s(<a href="https://zips.z.cash/zip-0317">ZIP&nbsp;317 rev&nbsp;3</a>)
      refute html =~ "next.ics"
    end

    test "NU8 with a zebra height", %{conn: conn} do
      warm_upgrades(%{"replay-NU8" => @nu8})
      html = html_response(get(conn, "/upgrades"), 200)

      # 25,480 blocks at 25 s after the tip: Dec 21, 2026 11:34:29 UTC.
      assert text(html) =~
               "11 upgrades are active on mainnet. NU8 activates at #3,700,000, ≈ Dec 21, 2026 at 25 s per block. Add to calendar"

      assert html =~ ~s(<a href="/upgrades/next.ics">Add to calendar</a>)
      assert html =~ ~s(<time datetime="2026-12-21T11:34:29Z" data-date>Dec 21, 2026</time>)

      assert row(html, "NU8") =~
               "#3,700,000 ≈ Dec 21, 2026 at 25 s per block Scheduled Draft ZIPs"

      refute html =~ ~s(href="/blocks/3700000")
      assert html =~ ~s(id="nu8-drafts")
      # NU8 just past NU7 crowds the timeline: its box widens past 900 px.
      assert html =~ ~s( style="--w:1106">)
    end

    test "NU8 active", %{conn: conn} do
      warm_upgrades(%{
        "replay-NU8" => %{@nu8 | "activationheight" => 3_600_000, "status" => "active"}
      })

      Cachex.put(:app_cache, "upgrade_time:3600000", 1_795_800_000)
      html = html_response(get(conn, "/upgrades"), 200)

      assert text(html) =~ "12 upgrades are active on mainnet. Upgrades"
      refute html =~ "NU8 has"
      refute html =~ "NU8 activates"
      refute html =~ "nu8-drafts"
      assert row(html, "NU8") =~ "#3,600,000 Nov 27, 2026 Active ZIP index for NU8"
    end

    test "labels testnet amounts TAZ", %{conn: conn} do
      config = Application.get_env(:zcash_explorer, Zcashex)
      on_exit(fn -> Application.put_env(:zcash_explorer, Zcashex, config) end)
      testnet = Keyword.put(config, :zcash_network, "testnet")
      Application.put_env(:zcash_explorer, Zcashex, testnet)
      warm_upgrades()
      text = text(html_response(get(conn, "/upgrades"), 200))

      assert text =~ "Subsidy after it 0.26041666 TAZ"
      assert text =~ "Subsidy (TAZ)"
      assert text =~ "Issuance per day (TAZ)"
      refute text =~ "ZEC"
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
