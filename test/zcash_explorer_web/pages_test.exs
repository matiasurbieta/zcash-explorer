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

  describe "mempool and blockchain info" do
    test "render on a cold cache", %{conn: conn} do
      assert html_response(get(conn, "/mempool"), 200)
      assert html_response(get(conn, "/blockchain-info"), 200)
    end

    test "render the warmers' values", %{conn: conn} do
      warm()
      assert html_response(get(conn, "/mempool"), 200) =~ String.duplicate("ab", 32)
      assert html_response(get(conn, "/blockchain-info"), 200) =~ "243828.85261078"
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
