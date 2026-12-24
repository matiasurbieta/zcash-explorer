defmodule ZcashExplorerWeb.ApiTest do
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorer.Transactions.{Fee, Prevouts}
  alias ZcashExplorerWeb.ApiController

  @taddr "t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9"
  @zs "zs1das2v8wedfwnkugaufv7zfzlnmmjwl4dq0grhx5whuy2l2efz4janalwpkrwv9kxfy9yjxdfgfy"
  @fixtures Path.expand("../fixtures/tx", __DIR__)

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  describe "errors" do
    test "a shielded address is a 400 that explains why", %{conn: conn} do
      conn = get(conn, "/api/address/#{@zs}/txs")
      assert %{"error" => "shielded_address"} = json_response(conn, 400)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "something that is not an address is a 400", %{conn: conn} do
      assert %{"error" => "invalid_address"} = json_response(get(conn, "/api/addr/hello"), 400)
    end

    test "a node that does not answer is a 503, never cached" do
      Cachex.put(:app_cache, "metrics", %{"blocks" => 3_674_520})

      for path <- ["/api/address/#{@taddr}/txs", "/api/addr/#{@taddr}", "/api/v1/blocks"] do
        conn = get(build_conn(), path)
        assert %{"error" => "unavailable"} = json_response(conn, 503), path
        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end
    end

    test "API reads may come from any site", %{conn: conn} do
      conn = get(conn, "/api/addr/hello")
      assert get_resp_header(conn, "access-control-allow-origin") == ["*"]
    end
  end

  describe "caching" do
    test "a successful answer is computed once per address and shared" do
      counter = :counters.new(1, [])
      page = fn -> :counters.add(counter, 1, 1) && {:ok, [:row], 3_674_500} end

      assert ApiController.shared("esplora:t1A:100", page) == {:ok, [:row], 3_674_500}
      assert ApiController.shared("esplora:t1A:100", page) == {:ok, [:row], 3_674_500}
      assert :counters.get(counter, 1) == 1
    end

    test "an error is not kept" do
      counter = :counters.new(1, [])
      failing = fn -> :counters.add(counter, 1, 1) && {:error, :timeout} end

      assert ApiController.shared("esplora:t1B:100", failing) == {:error, :timeout}
      assert ApiController.shared("esplora:t1B:100", failing) == {:error, :timeout}
      assert :counters.get(counter, 1) == 2
    end

    test "only a cursor page whose rows are all final and resolved is cached for a day" do
      final = %{"confirmations" => 100, "delta_zat" => 5}
      recent = %{"confirmations" => 99, "delta_zat" => 5}
      # Its lookups ran out of time: a reload may resolve it.
      unresolved = %{"confirmations" => 100, "delta_zat" => nil}

      refute ApiController.day_cacheable?(:first_page, [final, final])
      assert ApiController.day_cacheable?(:cursor, [final, final])
      refute ApiController.day_cacheable?(:cursor, [final, recent])
      refute ApiController.day_cacheable?(:cursor, [final, unresolved])
      refute ApiController.day_cacheable?(:cursor, [])
    end
  end

  describe "Esplora shape" do
    test "a transparent transaction, amounts in zats and its fee" do
      txid = "709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d"
      raw = Path.join(@fixtures, "#{txid}.json") |> File.read!() |> Jason.decode!()

      outputs = fn funding ->
        (Path.join(@fixtures, "funding_#{funding}.json")
         |> File.read!()
         |> Jason.decode!())["vout"]
      end

      tx = Prevouts.enrich(raw, outputs)
      json = ApiController.esplora_tx(Map.put(tx, "fee_zat", Fee.zat(tx)))

      assert json.txid == txid
      assert json.fee == 20_700
      assert json.status.block_height == 3_674_502
      assert [%{is_coinbase: false, prevout: %{value: in_zat}}] = json.vin
      assert in_zat - Enum.sum(Enum.map(json.vout, & &1.value)) == 20_700
      refute Map.has_key?(json.status, :confirmations)
    end

    test "NU8: a v7 coinbase still has its coinbase input" do
      cb = "v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df"
      raw = Path.join(@fixtures, "#{cb}.json") |> File.read!() |> Jason.decode!()

      assert [%{is_coinbase: true, prevout: nil}] = ApiController.esplora_tx(raw).vin
    end

    test "NU8: a post-quantum output is listed under its receiver's lookup string, and the amounts add up" do
      # #3,685,001: 1 transparent input, 2 transparent outputs, 1 post-quantum one
      name = "v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29"
      raw = Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

      outputs = fn funding ->
        (Path.join(@fixtures, "funding_#{funding}.json")
         |> File.read!()
         |> Jason.decode!())["vout"]
      end

      tx = Prevouts.enrich(raw, outputs)
      json = ApiController.esplora_tx(Map.put(tx, "fee_zat", Fee.zat(tx)))

      assert json.fee == 5_000
      # The string zebra's address index takes for it, and answers with.
      lookup = ZcashExplorer.Addresses.Unified.lookup(hd(raw["pqvout"]), "mainnet")
      assert "tu1" <> _ = lookup
      assert [_, _, %{scriptpubkey_address: ^lookup, value: 1_000_000}] = json.vout
      assert [%{prevout: %{value: in_zat}}] = json.vin
      assert in_zat - Enum.sum(Enum.map(json.vout, & &1.value)) == 5_000
    end
  end
end
