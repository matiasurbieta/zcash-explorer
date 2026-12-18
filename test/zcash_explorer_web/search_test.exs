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

    test "names the prefix that matched, never more of the key" do
      assert SearchController.key("zxviews1q" <> String.duplicate("qpzry9x8", 30)) ==
               {:viewing, "zxviews", "Sapling viewing key"}

      assert SearchController.key("uivk1" <> String.duplicate("qpzry9x8", 30)) ==
               {:viewing, "uivk", "unified incoming viewing key"}

      assert SearchController.key("SK" <> String.duplicate("a", 50)) ==
               {:spending, "SK", "Sprout spending key"}

      assert SearchController.key("KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn") ==
               {:spending, "K", "transparent private key"}

      assert SearchController.key("t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9") == nil
    end

    test "a key in capitals, in quotes or after a label is still a key" do
      vk = "zxviews1q" <> String.duplicate("qpzry9x8", 30)

      assert SearchController.key(String.upcase(vk)) ==
               {:viewing, "ZXVIEWS", "Sapling viewing key"}

      assert SearchController.classify(~s("#{vk}")) == {:key, :viewing}

      assert SearchController.classify("UFVK: uview1" <> String.duplicate("qpzry9x8", 30)) ==
               {:key, :viewing}

      assert SearchController.classify("‘KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn’") ==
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

    test "a bech32 address in capitals, as a QR code carries it, is read in lower case", %{
      conn: conn
    } do
      assert redirected_to(get(conn, "/search?q=#{String.upcase(@zs)}")) == "/address/#{@zs}"
      assert redirected_to(get(conn, "/search?q=U1QQQQ")) == "/ua/u1qqqq"
      # Base58 is case sensitive: a transparent address is never changed.
      assert redirected_to(get(conn, "/search?q=t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9")) ==
               "/address/t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9"
    end

    test "a hash the node does not know as a block goes to the transaction page", %{conn: conn} do
      # The test node refuses every call, so the header lookup fails.
      assert redirected_to(get(conn, "/search?q=#{String.upcase(@txid)}")) ==
               "/transactions/#{@txid}"
    end

    test "a key is refused, with nothing sent to the node and nothing cached", %{conn: conn} do
      conn = get(conn, "/search?q=zxviews1q" <> String.duplicate("qpzry9x8", 30))
      assert html_response(conn, 422) =~ "is a Sapling viewing key, matched by its prefix."
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "unrecognized input gets a 404 that is not cached", %{conn: conn} do
      conn = get(conn, "/search?q=hello")
      assert html_response(conn, 404) =~ "<h1>Not recognized</h1>"
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end
  end
end
