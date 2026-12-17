defmodule ZcashExplorerWeb.LegacyFixesTest do
  @moduledoc "Phase 2 fixes on today's pages, before the v2.1 redesign replaces them."
  use ZcashExplorerWeb.ConnCase, async: false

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
