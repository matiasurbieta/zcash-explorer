defmodule ZcashExplorerWeb.LegacyFixesTest do
  @moduledoc "Phase 2 fixes on today's pages, before the v2.1 redesign replaces them."
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.{BlockView, NodesLive}

  describe "day-cached pages" do
    test "say Final and drop the relative age past the reorg window" do
      assert BlockView.confirmations_text(100) == "Final"
      assert BlockView.confirmations_text(99) == 99
      assert BlockView.mined_time(1_797_215_493, 100) == "2026-12-14 02:31:33"
      assert BlockView.mined_time(1_797_215_493, 99) =~ ~r/^2026-12-14 02:31:33 \(.+ ago\)$/
    end
  end

  describe "/nodes" do
    test "summarizes peers without their addresses" do
      nodes = [
        %{"addr" => "203.0.113.7:8233", "inbound" => true, "pingtime" => 0.12},
        %{"addr" => "198.51.100.9:8233", "inbound" => false, "pingtime" => 0.04},
        %{"addr" => "192.0.2.1:8233", "inbound" => false}
      ]

      assert NodesLive.summary(nodes) == [
               {"Peers", 3},
               {"Inbound", 1},
               {"Outbound", 2},
               {"Median ping", "120 ms"}
             ]

      assert NodesLive.summary([]) |> List.last() == {"Median ping", "Not available"}
    end

    test "the page prints no IP address", %{conn: conn} do
      Cachex.put(:app_cache, "zcash_nodes", [%{"addr" => "203.0.113.7:8233", "inbound" => true}])
      on_exit(fn -> Cachex.del(:app_cache, "zcash_nodes") end)

      html = html_response(get(conn, "/nodes"), 200)
      refute html =~ "203.0.113.7"
      assert html =~ "Peers"
    end
  end

  describe "POST /api/vk/:hostname" do
    test "refuses a container nobody here started", %{conn: conn} do
      # Not the id the next test registers: Registry drops an entry only after
      # it sees the owner exit, so a shared id could still be listed here.
      conn = post(conn, "/api/vk/fedcba987654", %{"_json" => []})
      assert json_response(conn, 404) == %{"error" => "unknown container"}
    end

    test "passes results on to a viewing-key page that is open here", %{conn: conn} do
      {:ok, _} = Registry.register(ZcashExplorer.VkRegistry, "0123456789ab", nil)
      Phoenix.PubSub.subscribe(ZcashExplorer.PubSub, "VK:0123456789ab")

      conn = post(conn, "/api/vk/0123456789ab", %{"_json" => [%{"txid" => "t"}]})
      assert json_response(conn, 200) == %{"status" => "received"}
      assert_receive {:received_txs, [%{"txid" => "t"}]}
    end
  end
end
