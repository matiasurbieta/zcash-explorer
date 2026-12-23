defmodule ZcashExplorerWeb.FormsTest do
  @moduledoc """
  The three Tools forms (Pages2, frames 3 to 5): Broadcast transaction,
  Payment disclosure and Viewing key, with the scan page's states. A fake
  `docker` first on PATH stands in for the scan container: it records each
  call and answers from files the test writes, so no image is pulled.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias Phoenix.LiveView.Socket
  alias ZcashExplorerWeb.{PageView, StubNode, VkLive}

  @txid "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"
  @vk "zxviews1q" <> String.duplicate("qpzry9x8", 30)

  defp text(html),
    do: html |> String.replace(~r/<[^>]+>/, "") |> String.replace(~r/\s+/, " ")

  defp v2_page(html, title) do
    assert html =~ ~s(<body class="zx">)
    refute html =~ "legacy.css"
    assert html =~ "<title>#{title} · Zcash Explorer</title>"
    assert html =~ ~s(<p class="eyebrow">Tools</p>)
  end

  # The CSRF check runs as in production (ConnTest skips it by default).
  defp checked(conn), do: put_private(conn, :plug_skip_csrf_protection, false)

  describe "broadcast" do
    test "the form, its hidden token and no result yet", %{conn: conn} do
      html = html_response(get(conn, "/broadcast"), 200)
      v2_page(html, "Broadcast transaction")
      assert html =~ "<h1>Broadcast transaction</h1>"

      assert html =~
               ~s(<p class="standfirst">Sends a signed transaction to the network through this explorer’s node.</p>)

      assert html =~ ~s(<form class="tool-form" action="/broadcast" method="post">)
      assert html =~ ~r{<input type="hidden" name="_csrf_token" value="[^"]+">}
      assert html =~ ~s(<button type="submit" class="btn btn-primary">Broadcast</button>)
      refute html =~ "tool-res"
    end

    test "a send: Pending, Sent, the txid and a link to it", %{conn: conn} do
      StubNode.serve([%{"txid" => @txid, "hex" => "0500008085"}])
      html = html_response(post(conn, "/broadcast", %{"tx-hex" => " 0500008085\n"}), 200)
      assert_received {:rpc, "sendrawtransaction", ["0500008085"]}

      # the hex stays in the textarea, trimmed, as the board draws it
      assert html =~ ~r{<textarea class="in" id="bc-hex"[^>]*>0500008085</textarea>}
      assert html =~ ~s(<div class="res" role="status">)

      assert html =~
               ~s(<span class="stamp stamp-pending"><span class="ring" aria-hidden="true"></span>Pending</span>)

      assert text(html) =~
               ~r/PendingNot in a block yet: .* to be mined\.Sent The node accepted it and returned this transaction id\./

      refute html =~ "sendrawtransaction"

      assert html =~
               ~s(<span class="hl"><span class="chunk">dfed</span><span class="chunk">0591</span><span class="chunk">caed</span><span class="chunk">ec1e</span></span>)

      assert html =~ ~s(data-copy="#{@txid}" aria-label="Copy transaction id")

      assert html =~
               ~s(<a class="btn btn-secondary" href="/transactions/#{@txid}">View transaction)

      refute html =~ "res-err"
    end

    test "a refusal: plain words, the node's message folded under them", %{conn: conn} do
      StubNode.serve([])
      html = html_response(post(conn, "/broadcast", %{"tx-hex" => "00"}), 200)

      assert html =~ ~s(<div class="res res-err" role="alert">)

      assert html =~
               "The node could not read this as a transaction. Check that the whole raw transaction was pasted, in hex."

      assert html =~
               ~r{<summary class="dd">Error message.*</summary>\s*<p class="mono">io error: failed to fill whole buffer</p>}s

      refute html =~ "Pending"
    end

    test "a node that does not answer", %{conn: conn} do
      # no StubNode: the test config's node refuses the connection
      html = html_response(post(conn, "/broadcast", %{"tx-hex" => "00"}), 200)
      assert html =~ "The node did not answer. Try again in a minute"
      assert html =~ ~s(<p class="mono">econnrefused</p>)
    end

    test "the node's messages in plain words" do
      assert PageView.broadcast_error("timeout") =~ "did not answer"
      assert PageView.broadcast_error("Unknown error.") =~ "did not answer"
      assert PageView.broadcast_error("Odd number of digits") =~ "could not read"
      assert PageView.broadcast_error("Invalid character 'x' at position 3") =~ "could not read"

      assert PageView.broadcast_error("transaction did not pass consensus validation") ==
               "The node refused the transaction, so it was not sent."
    end

    # zebra's own mempool errors (zebrad/src/components/mempool/error.rs and
    # storage.rs), as sendrawtransaction gives them
    test "zebra's mempool errors: has it, already mined, or refused" do
      effects = "any transaction with the same effects will be rejected from the mempool until "

      for m <- [
            "transaction already exists in mempool",
            "transaction dropped because it is already queued for download"
          ],
          do: assert(PageView.broadcast_error(m) == "The node already has this transaction.")

      assert PageView.broadcast_error(
               effects <> "a chain reset: transaction was committed to the best chain"
             ) == "This transaction is already in a block."

      for m <- [
            effects <>
              "the next chain tip block: transaction rejected because another transaction in the mempool has already spent some of its inputs",
            effects <>
              "a chain reset: transaction inputs were spent, or nullifiers were revealed, in the best chain"
          ],
          do:
            assert(
              PageView.broadcast_error(m) ==
                "The node refused the transaction: another transaction already spends the same funds."
            )

      assert PageView.broadcast_error(
               "mempool is disabled since synchronization is behind the chain tip"
             ) == "The node refused the transaction, so it was not sent."
    end

    test "a POST without the form's token is refused before the node", %{conn: conn} do
      StubNode.serve([])

      assert_error_sent 403, fn ->
        post(checked(conn), "/broadcast", %{"tx-hex" => "00"})
      end

      refute_received {:rpc, _, _}
    end
  end

  describe "payment disclosure" do
    test "says zebra cannot verify one, and its form is disabled", %{conn: conn} do
      StubNode.serve([])
      conn = get(conn, "/payment-disclosure")
      html = html_response(conn, 200)
      v2_page(html, "Payment disclosure")
      # no form, so no session: no cookie, and caches may keep it 15 s
      assert get_resp_header(conn, "set-cookie") == []
      assert get_resp_header(conn, "cache-control") == ["public, max-age=15"]
      refute html =~ "_csrf_token"
      assert html =~ "<h1>Payment disclosure</h1>"

      assert html =~
               ~s(<p class="standfirst">A payment disclosure reveals the details of one shielded payment.</p>)

      assert html =~ ~s(<div class="note pd-note" id="pd-note" role="status">)
      assert html =~ "This node does not support payment disclosures."

      assert text(html) =~
               "This node does not support payment disclosures.zebra, the node software behind this explorer, cannot check them."

      # the method's name under the form, not above it
      assert html =~
               ~r{Verify</button></div>\s*<p class="prov">The check needs <span class="mono">z_validatepaymentdisclosure</span>, a zcashd method that zebra does not have.</p>}

      assert html =~
               ~r{<textarea class="in" id="pd-hex"[^>]* disabled aria-describedby="pd-note"></textarea>}

      assert html =~
               ~s(<button type="button" class="btn btn-secondary" aria-disabled="true" aria-describedby="pd-note">Verify</button>)

      # nothing can send it
      refute html =~ ~s(action="/payment-disclosure")
      refute html =~ ~s(type="submit")
      refute_received {:rpc, _, _}
    end

    test "there is nothing to POST to, and the node is asked nothing", %{conn: conn} do
      StubNode.serve([])

      assert_error_sent 404, fn ->
        post(conn, "/payment-disclosure", %{"disclosure-hex" => "00"})
      end

      refute_received {:rpc, _, _}
    end
  end

  describe "viewing key" do
    setup do
      # The form defaults to Canopy only without a cached tip, which another
      # test or the metrics warmer may have left.
      Cachex.del(:app_cache, "metrics")
      dir = Path.join(System.tmp_dir!(), "fake-docker-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)

      File.write!(Path.join(dir, "docker"), """
      #!/bin/sh
      d=$(dirname "$0")
      echo "$*" >> "$d/calls"
      case "$1" in
        ps) cat "$d/ps" 2>/dev/null ;;
        create) [ -f "$d/create_fails" ] && exit 1; echo #{String.duplicate("0123456789abcdef", 4)} ;;
        logs) [ -f "$d/gone" ] && { echo "Error: No such container: $2" >&2; exit 1; }; printf 'Syncing 1/2\\r\\n<b>done</b>\\n' ;;
      esac
      exit 0
      """)

      File.chmod!(Path.join(dir, "docker"), 0o755)
      path = System.get_env("PATH")
      System.put_env("PATH", dir <> ":" <> path)

      on_exit(fn ->
        System.put_env("PATH", path)
        File.rm_rf!(dir)
      end)

      %{dir: dir}
    end

    defp calls(dir) do
      case File.read(Path.join(dir, "calls")) do
        {:ok, text} -> String.split(text, "\n", trim: true)
        _ -> []
      end
    end

    test "says where the key goes before it is sent", %{conn: conn, dir: dir} do
      html = html_response(get(conn, "/vk"), 200)
      v2_page(html, "Viewing key")
      assert html =~ "<h1>Viewing key</h1>"

      assert html =~
               ~s(<p class="standfirst">The key is sent to this server, which scans the chain with it.</p>)

      # the limits are config/test.exs's
      assert text(html) =~
               "It scans in a container for this key alone, and the transactions it finds appear on the page that opens next. The container is deleted, and the key with it, when the scan ends or when you close that page."

      # the limits, under the form
      assert html =~
               ~r{The height where the scan starts.</p>\s*<p class="small">Each scan gets at most 0.2 CPU and 512 MB of memory.</p>\s*</form>}

      assert html =~ "Search is different: it never takes keys."
      assert html =~ ~s(<form class="vk-form" action="/vk" method="post">)
      assert html =~ ~r{<input type="hidden" name="_csrf_token" value="[^"]+">}

      assert html =~
               ~s(<input class="in mono" id="vk-key" name="vkey" type="text" autocomplete="off" spellcheck="false">)

      # a cold cache starts the scan at Canopy
      assert html =~
               ~s(name="scan-height" type="text" inputmode="numeric" autocomplete="off" aria-describedby="vk-height-note" value="1046400">)

      assert html =~
               ~s(<p class="small" id="vk-height-note">The height where the scan starts.</p>)

      assert html =~ ~s(<p class="note vk-nojs">The scan needs JavaScript)
      assert calls(dir) == []
    end

    test "a scan: one container with --rm and the limits, then the scan page", %{
      conn: conn,
      dir: dir
    } do
      html =
        html_response(
          post(conn, "/vk", %{"vkey" => " #{@vk}\n", "scan-height" => "1046400"}),
          200
        )

      assert [
               "ps -q --filter ancestor=none",
               "create -t -i --rm --ulimit nofile=90000:90000 --cpus 0.2 -m 512M none zecwallet-cli import #{@vk} 1046400"
               | _
             ] = calls(dir)

      # Up to 5 s: with the suite split in parallel runs, 1 s was not always enough.
      Enum.find_value(1..250, fn _ ->
        "start -a -i 0123456789ab" in calls(dir) || Process.sleep(20)
      end)

      assert "start -a -i 0123456789ab" in calls(dir)

      v2_page(html, "Viewing key")

      assert html =~
               "What the scan finds appears on this page. Closing it stops the scan and deletes its container, with the key."

      # the LiveView's first render, before it connects
      assert html =~ "data-phx-session"
      assert text(html) =~ "From #1,046,400Scanning Scan log Starting the scan"

      assert html =~
               ~r{</figure>\s*<p class="prov">zecwallet-cli · in a container on this server</p>}

      assert html =~ ~s(<span class="c">Starting the scan</span>)
      refute html =~ @vk
    end

    test "refusals keep the key out of the page and start nothing", %{conn: conn, dir: dir} do
      post = &post(conn, "/vk", %{"vkey" => &1, "scan-height" => &2})

      html = html_response(post.("zs1notakey", "1046400"), 422)
      assert html =~ "This is not a Sapling viewing key: one starts with zxviews."
      refute html =~ "zs1notakey"

      spending = "secret-extended-key-main1q" <> String.duplicate("qpzry9x8", 40)
      html = html_response(post.(spending, "1046400"), 422)
      assert html =~ ~s(<div class="nf-alert" role="alert">)

      assert text(html) =~
               "secret-extended-key- is a Sapling spending key, matched by its prefix. This tool takes only a viewing key, so it was not used. Do not share it."

      refute html =~ spending

      html = html_response(post.(@vk, "-5"), 422)
      assert html =~ "The birthday height is a block height: a whole number, like 2000000."
      refute html =~ @vk

      html = html_response(post(conn, "/vk", %{"vkey" => ["x"], "scan-height" => %{}}), 422)
      assert html =~ "This is not a Sapling viewing key"

      # a key pasted into the height field: named, and not put back
      for vkey <- ["", @vk] do
        conn = post.(vkey, spending)
        html = html_response(conn, 422)
        assert html =~ ~s(<div class="nf-alert" role="alert">)
        assert text(html) =~ "secret-extended-key- is a Sapling spending key"
        refute html =~ spending
        assert html =~ ~s(aria-describedby="vk-height-note" value="1046400">)
        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end

      html = html_response(post.(@vk, "zxviews1qqqq"), 422)
      assert html =~ "The birthday height is a block height"
      refute html =~ "zxviews1qqqq"
      refute html =~ @vk

      assert calls(dir) == []
    end

    test "ten running scans are the most", %{conn: conn, dir: dir} do
      File.write!(Path.join(dir, "ps"), Enum.map_join(1..10, &"c#{&1}\n"))
      html = html_response(post(conn, "/vk", %{"vkey" => @vk, "scan-height" => "1"}), 503)
      assert html =~ "Ten scans are running already. Try again in a few minutes."
      assert calls(dir) == ["ps -q --filter ancestor=none"]
    end

    test "a container docker could not create", %{conn: conn, dir: dir} do
      File.write!(Path.join(dir, "create_fails"), "")
      html = html_response(post(conn, "/vk", %{"vkey" => @vk, "scan-height" => "1"}), 503)
      assert html =~ "The scan could not start. Try again in a few minutes."
      refute Enum.any?(calls(dir), &String.starts_with?(&1, "start"))
    end

    test "a request log never prints the key, in either field" do
      assert "vkey" in Application.get_env(:phoenix, :filter_parameters)
      assert "scan-height" in Application.get_env(:phoenix, :filter_parameters)
    end

    test "a POST without the token starts nothing", %{conn: conn, dir: dir} do
      assert_error_sent 403, fn ->
        post(checked(conn), "/vk", %{"vkey" => @vk, "scan-height" => "1"})
      end

      assert calls(dir) == []
    end

    test "the scan page's states", %{dir: dir} do
      html = fn socket ->
        socket.assigns
        |> VkLive.render()
        |> Phoenix.HTML.Safe.to_iodata()
        |> IO.iodata_to_binary()
      end

      {:ok, socket} =
        VkLive.mount(%{}, %{"container_id" => "0123456789ab", "height" => 2_000_000}, %Socket{})

      assert text(html.(socket)) =~ "From #2,000,000Scanning"

      # running: the container's log, escaped, line ends made plain
      {:noreply, running} = VkLive.handle_info(:update, socket)

      assert html.(running) =~
               ~s(<pre id="vk-log" tabindex="0" phx-hook="VkContainerLog"><code>Syncing 1/2\n&lt;b&gt;done&lt;/b&gt;\n</code></pre>)

      assert "logs 0123456789ab" in calls(dir)

      # gone without posting a list
      File.write!(Path.join(dir, "gone"), "")
      {:noreply, ended} = VkLive.handle_info(:update, running)
      assert text(html.(ended)) =~ "The scan stopped without a result"
      refute html.(ended) =~ "vk-log"
      assert html.(ended) =~ ~s(<a class="btn btn-secondary" href="/vk">New scan</a>)

      # the list it posted, each field only in its type
      tx = %{
        "txid" => @txid,
        "datetime" => 1_797_215_869,
        "amount" => 150_000_000,
        "address" => "zs1" <> String.duplicate("q", 75),
        "memo" => "<i>thanks</i>"
      }

      {:noreply, found} =
        VkLive.handle_info(
          {:received_txs,
           [tx, %{"txid" => "../x", "amount" => "1", "datetime" => 253_402_300_800}, "junk"]},
          running
        )

      out = html.(found)
      assert text(out) =~ "2 transactions found"
      assert out =~ ~s(<a class="mono" href="/transactions/#{@txid}">dfed 0591 … 1973</a>)
      assert out =~ ~s(<time datetime="2026-12-14T02:37:49Z">Dec 14, 2026, 02:37:49</time>)
      assert out =~ ~s(<td class="r num">1.5<span class="z">0000000</span></td>)
      assert out =~ ~s(<td class="mono">zs1qqqq…qqqqq</td>)
      assert out =~ ~s(<td class="vk-memo">&lt;i&gt;thanks&lt;/i&gt;</td>)
      refute out =~ "../x"
      refute out =~ "vk-log"

      {:noreply, none} = VkLive.handle_info({:received_txs, nil}, running)
      assert text(html.(none)) =~ "No transactions found"

      # leaving the page stops its container
      VkLive.terminate({:shutdown, :closed}, found)
      assert "stop 0123456789ab" in calls(dir)
    end
  end
end
