defmodule ZcashExplorerWeb.SearchTest do
  use ZcashExplorerWeb.ConnCase, async: true

  alias ZcashExplorerWeb.SearchController

  @zs "zs1das2v8wedfwnkugaufv7zfzlnmmjwl4dq0grhx5whuy2l2efz4janalwpkrwv9kxfy9yjxdfgfy"
  @txid "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"

  describe "classify/1" do
    test "reads each kind of input from its shape" do
      assert SearchController.classify("3674502") == :height
      assert SearchController.classify(@txid) == :hash
      assert SearchController.classify(String.upcase(@txid)) == :hash
      assert SearchController.classify("t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9") == :transparent
      assert SearchController.classify(@zs) == :shielded
      assert SearchController.classify("u1" <> String.duplicate("qpzry9x8", 20)) == :unified
    end

    test "recognizes keys before anything that could be looked up" do
      assert SearchController.classify("zxviews1q" <> String.duplicate("qpzry9x8", 30)) ==
               {:key, :viewing}

      assert SearchController.classify("uview1" <> String.duplicate("qpzry9x8", 30)) ==
               {:key, :viewing}

      assert SearchController.classify("secret-extended-key-main1qqqq") == {:key, :spending}
      # The textbook WIF examples, uncompressed and compressed.
      assert SearchController.classify("5HueCGU8rMjxEXxiPuD5BDku4MkFqeZyd4dZ1jvhTVqvbTLvyTJ") ==
               {:key, :spending}

      assert SearchController.classify("KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn") ==
               {:key, :spending}
    end

    test "anything else is not recognized" do
      assert SearchController.classify("") == :unknown
      assert SearchController.classify("hello") == :unknown
      assert SearchController.classify(String.duplicate("a", 63)) == :unknown
    end
  end

  describe "GET /search" do
    test "a height goes straight to its block", %{conn: conn} do
      assert redirected_to(get(conn, "/search?q=3674502")) == "/blocks/3674502"
    end

    test "the old qs parameter still works", %{conn: conn} do
      assert redirected_to(get(conn, "/search?qs=#{@zs}")) == "/address/#{@zs}"
    end

    test "a hash the node does not know as a block goes to the transaction page", %{conn: conn} do
      # The test node refuses every call, so the header lookup fails.
      assert redirected_to(get(conn, "/search?q=#{String.upcase(@txid)}")) ==
               "/transactions/#{@txid}"
    end

    test "a key is refused, with nothing sent to the node and nothing cached", %{conn: conn} do
      conn = get(conn, "/search?q=zxviews1q" <> String.duplicate("qpzry9x8", 30))
      assert html_response(conn, 422) =~ "This looks like a viewing key"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "unrecognized input gets a 404 that is not cached", %{conn: conn} do
      conn = get(conn, "/search?q=hello")
      assert html_response(conn, 404) =~ "Invalid input"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end
end
