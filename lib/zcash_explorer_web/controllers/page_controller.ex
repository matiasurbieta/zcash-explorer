defmodule ZcashExplorerWeb.PageController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Upgrades

  # Three clients poll these ~126k times a day; they read warmer output that
  # only changes every 15s, so nginx and Cloudflare can answer for us.
  plug :cache_recent when action in [:blockchain_info_api, :supply]

  # The status strip alone, for app.js to put into every page's empty shell.
  # It reads only the warmers' cache, which they refresh every 15s.
  def strip(conn, _params) do
    case ZcashExplorerWeb.Strip.current() do
      nil ->
        conn |> ZcashExplorerWeb.CacheControl.no_store() |> send_resp(204, "")

      strip ->
        conn
        |> ZcashExplorerWeb.CacheControl.recent()
        |> html(
          Phoenix.HTML.Safe.to_iodata(
            ZcashExplorerWeb.Components.strip(%{strip: strip, live: false})
          )
        )
    end
  end

  # Without a session, so reading it sets no cookie. 15s, so a deploy's
  # change shows at once.
  def privacy(conn, _params) do
    conn
    |> ZcashExplorerWeb.CacheControl.recent()
    |> render("privacy.html", page_title: "Privacy · Zcash Explorer")
  end

  # The router sets :to for each route that moved.
  def moved(conn, _params),
    do: conn |> put_status(:moved_permanently) |> redirect(to: conn.assigns.to)

  def broadcast(conn, _params), do: render_broadcast(conn, nil, "")

  # The node's answer, {:ok, txid} or {:error, message}, goes to the page,
  # and the hex back into the textarea, as Pages2 draws it.
  def do_broadcast(conn, params) do
    # A paste often brings a newline or spaces, which the node rejects.
    tx_hex = if is_binary(params["tx-hex"]), do: String.trim(params["tx-hex"]), else: ""
    render_broadcast(conn, Zcashex.sendrawtransaction(tx_hex), tx_hex)
  end

  defp render_broadcast(conn, result, tx_hex) do
    render(conn, "broadcast.html",
      csrf_token: get_csrf_token(),
      result: result,
      tx_hex: tx_hex,
      page_title: "Broadcast transaction · Zcash Explorer"
    )
  end

  # zebra has no z_validatepaymentdisclosure (a zcashd method), so the page
  # says so and draws its form disabled: no form, so no session or cookie.
  def disclosure(conn, _params) do
    conn
    |> ZcashExplorerWeb.CacheControl.recent()
    |> render("disclosure.html", page_title: "Payment disclosure · Zcash Explorer")
  end

  # Counts from the warmers' getpeerinfo, never the peers' addresses, and
  # the node's own getinfo and getblockchaininfo. The warmers refresh them
  # every 15 to 60 s.
  def nodes(conn, _params) do
    conn
    |> ZcashExplorerWeb.CacheControl.recent()
    |> render("nodes.html",
      page_title: "Node status · Zcash Explorer",
      peers: ZcashExplorerWeb.PageView.peers(ZcashExplorer.Cache.get("zcash_nodes")),
      info: ZcashExplorer.Cache.get("info", %{}),
      metrics: ZcashExplorer.Cache.get("metrics", %{})
    )
  end

  def vk(conn, _params), do: render_vk(conn, 200, default_height(), nil)

  defp default_height do
    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, info} ->
        info["blocks"] - 10000

      {:error, _reason} ->
        # hardcoded to canopy
        1_046_400
    end
  end

  # One container per key: --rm deletes it, and the key on its command line,
  # when it stops, and VkLive stops it when the scan page goes. At most 10
  # run at once, counted by docker itself, so a scan whose page never
  # connected (no JavaScript, curl) counts too. What a POST answers names
  # a key's scan or refusal, so nothing keeps it.
  def do_import_vk(conn, params) do
    conn = ZcashExplorerWeb.CacheControl.no_store(conn)
    vkey = if is_binary(params["vkey"]), do: String.trim(params["vkey"]), else: ""
    height = if is_binary(params["scan-height"]), do: String.trim(params["scan-height"]), else: ""
    conf = Application.get_env(:zcash_explorer, Zcashex)

    with :ok <- check(vkey, height),
         true <- scans(conf[:vk_runnner_image]) < 10 || {:error, 503, :busy},
         {out, 0} <-
           System.cmd("docker", [
             "create",
             "-t",
             "-i",
             "--rm",
             "--ulimit",
             "nofile=90000:90000",
             "--cpus",
             conf[:vk_cpus],
             "-m",
             conf[:vk_mem],
             conf[:vk_runnner_image],
             "zecwallet-cli",
             "import",
             vkey,
             height
           ]) do
      container_id = out |> String.trim() |> String.slice(0, 12)
      Task.start(fn -> System.cmd("docker", ["start", "-a", "-i", container_id]) end)

      render(conn, "vk_txs.html",
        height: String.to_integer(height),
        container_id: container_id,
        page_title: "Viewing key · Zcash Explorer"
      )
    else
      {:error, status, error} -> render_vk(conn, status, echo(height), error)
      {_out, _status} -> render_vk(conn, 503, echo(height), :not_started)
    end
  end

  # A spending key, pasted into either field, is named by its prefix so the
  # page can say not to share it.
  defp check(vkey, height) do
    cond do
      spending = spending_key(vkey) || spending_key(height) -> {:error, 422, spending}
      not (vkey =~ ~r/^zxview[0-9a-z]+$/) -> {:error, 422, :not_vk}
      not (height =~ ~r/^\d{1,10}$/) -> {:error, 422, :height}
      true -> :ok
    end
  end

  # Only a height goes back into the field: whatever else was typed there
  # (a key, by mistake) does not.
  defp echo(height), do: if(height =~ ~r/^\d{1,10}$/, do: height, else: default_height())

  defp spending_key(text) do
    case ZcashExplorerWeb.SearchController.key(text) do
      {:spending, _prefix, _name} = key -> key
      _ -> nil
    end
  end

  # The scans running now: this image's running containers.
  defp scans(image) do
    {out, _status} = System.cmd("docker", ["ps", "-q", "--filter", "ancestor=" <> image])
    out |> String.split("\n", trim: true) |> length()
  end

  # The key never goes back into the page; a valid height does.
  defp render_vk(conn, status, height, error) do
    conn
    |> put_status(status)
    |> render("vk.html",
      csrf_token: get_csrf_token(),
      height: height,
      error: error,
      page_title: "Viewing key · Zcash Explorer"
    )
  end

  # Anyone could post a tx list into any viewing-key session. Now only a
  # container this host started, and whose page is still open, is accepted.
  def vk_from_zecwalletcli(conn, %{"hostname" => container_id} = params) do
    if Registry.lookup(ZcashExplorer.VkRegistry, container_id) != [] do
      Phoenix.PubSub.broadcast(
        ZcashExplorer.PubSub,
        "VK:" <> container_id,
        {:received_txs, Map.get(params, "_json")}
      )

      json(conn, %{status: "received"})
    else
      conn |> put_status(:not_found) |> json(%{error: "unknown container"})
    end
  end

  # The API's docs: fixed text, with the host that was asked as the base
  # URL (mainnet and testnet serve the same page). 15s, so a deploy's change
  # shows at once.
  def api(conn, _params) do
    conn
    |> ZcashExplorerWeb.CacheControl.recent()
    |> render("api.html", page_title: "Zcash Explorer API", base: base_url(conn))
  end

  # The scheme is the configured one (the web server in front ends TLS, so
  # the request arrives as http); the host and any port are the request's.
  defp base_url(conn) do
    scheme = ZcashExplorerWeb.Endpoint.config(:url)[:scheme] || Atom.to_string(conn.scheme)
    port = if conn.port in [80, 443], do: "", else: ":#{conn.port}"
    "#{scheme}://#{conn.host}#{port}"
  end

  # Read from the cache alone, as Home reads it: getblockchaininfo's pools
  # (MetricsWarmer), NU6.3's activation block and the 31 history samples
  # (Home's warmer), and the last day's transactions by kind from
  # Blocks.Stats' memory, so a visit asks the node nothing. 15s: the pools
  # are the tip's.
  def pools(conn, _params) do
    metrics = ZcashExplorer.Cache.get("metrics") || %{}
    privacy = ZcashExplorer.Home.privacy(metrics)
    title = "Zcash value pools"

    if privacy && is_integer(metrics["blocks"]) do
      conn
      |> ZcashExplorerWeb.CacheControl.recent()
      |> render("pools.html",
        page_title: title,
        privacy: privacy,
        tip: metrics["blocks"],
        upgrades: if(metrics["upgrades"], do: Upgrades.list(metrics), else: []),
        nu8: Upgrades.nu8(metrics),
        then: ZcashExplorer.Cache.get("nu63_pools"),
        history: ZcashExplorer.Home.history(),
        day: ZcashExplorer.Blocks.Stats.day(),
        removals:
          ZcashExplorer.Blocks.PostQuantum.removals(ZcashExplorer.Cache.get("post_quantum")),
        as_of: System.os_time(:second)
      )
    else
      conn
      |> ZcashExplorerWeb.CacheControl.no_store()
      |> put_status(503)
      |> render("pools.html", page_title: title, privacy: nil, day: nil)
    end
  end

  # Activation dates come from block headers and the next halving from a
  # search over getblocksubsidy; both are cached, so most renders read only
  # the cache. 15s: statuses, estimates and the tip follow the chain.
  def upgrades(conn, _params) do
    case upgrade_rows() do
      {rows, {tip, tip_time} = head} ->
        halving = Upgrades.next_halving(tip)

        conn
        |> ZcashExplorerWeb.CacheControl.recent()
        |> render("upgrades.html",
          page_title: "Zcash network upgrades",
          rows: rows,
          # the first upgrade not active yet: NU8, scheduled or not
          next: Enum.find(rows, &(&1.status != :active)),
          tip: tip,
          tip_time: tip_time,
          halving: halving,
          halving_time: halving && due(elem(halving, 0), head),
          # the spacing measured over the last 3,456 blocks, for NU7's table
          day: ZcashExplorer.Blocks.Stats.day(),
          as_of: System.os_time(:second)
        )

      nil ->
        conn
        |> ZcashExplorerWeb.CacheControl.no_store()
        |> put_status(503)
        |> render("upgrades.html", page_title: "Zcash network upgrades", rows: nil)
    end
  end

  # The table's rows as CSV: the activation block's time for an active
  # upgrade, the estimate at 25 s per block for a scheduled one.
  def upgrades_csv(conn, _params) do
    case upgrade_rows() do
      {rows, _head} ->
        conn
        |> ZcashExplorerWeb.CacheControl.recent()
        |> put_resp_content_type("text/csv")
        |> put_resp_header(
          "content-disposition",
          ~s(attachment; filename="zcash-network-upgrades.csv")
        )
        |> send_resp(200, csv(rows))

      nil ->
        conn |> ZcashExplorerWeb.CacheControl.no_store() |> send_resp(503, "Not available")
    end
  end

  # zebra's upgrades with their times, and the {height, time} estimates count
  # from: the newest block the warmers hold, else the metrics' height with no
  # time. nil on a cold cache.
  @doc false
  def upgrade_rows do
    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, %{"blocks" => blocks, "upgrades" => %{}} = metrics} when is_integer(blocks) ->
        {tip, _time} = head = head() || {blocks, nil}

        # ponytail: one header lookup after another, so a hung node on a cold
        # cache costs 11 x the 10 s RPC timeout; Task.async_stream if that bites.
        rows =
          for row <- Upgrades.list(metrics), do: Map.put(row, :time, row_time(row, tip, head))

        {rows, head}

      _cold ->
        nil
    end
  end

  defp csv(rows) do
    iso = &(&1 |> DateTime.from_unix!() |> DateTime.to_iso8601())

    lines =
      for row <- rows do
        {activated, estimated} =
          case row do
            %{status: :active, time: t} when is_integer(t) -> {iso.(t), ""}
            %{status: :scheduled, time: t} when is_integer(t) -> {"", iso.(t)}
            _ -> {"", ""}
          end

        status = row.status |> Atom.to_string() |> String.replace("_", " ")
        height = if row.height, do: Integer.to_string(row.height), else: ""
        Enum.map_join([row.name, height, status, activated, estimated], ",", &csv_field/1)
      end

    Enum.map_join(
      ["upgrade,height,status,activation_time_utc,estimated_time_utc" | lines],
      &(&1 <> "\r\n")
    )
  end

  # RFC 4180: a field with a comma, quote or line break is quoted, its quotes doubled.
  defp csv_field(text) do
    if text =~ ~r/[",\r\n]/, do: ~s(") <> String.replace(text, ~s("), ~s("")) <> ~s("), else: text
  end

  # The first scheduled upgrade as a calendar event at its estimated time.
  def upgrades_ics(conn, _params) do
    with {:ok, %{"upgrades" => %{}} = metrics} <- ZcashExplorer.Cache.fetch("metrics"),
         {tip, tip_time} <- head() do
      case Enum.find(Upgrades.list(metrics), &(&1.status == :scheduled)) do
        %{name: name, height: height} ->
          conn
          |> ZcashExplorerWeb.CacheControl.recent()
          |> put_resp_content_type("text/calendar")
          |> put_resp_header("content-disposition", ~s(attachment; filename="#{name}.ics"))
          |> send_resp(200, ics(name, height, tip, tip_time))

        nil ->
          conn
          |> ZcashExplorerWeb.CacheControl.no_store()
          |> send_resp(404, "No upgrade is scheduled.")
      end
    else
      _cold -> conn |> ZcashExplorerWeb.CacheControl.no_store() |> send_resp(503, "Not available")
    end
  end

  # The newest block the recent-blocks warmer holds, as {height, time}: what
  # estimates count from. nil on a cold cache.
  defp head do
    case ZcashExplorer.Cache.get("recent_blocks") do
      [%{"height" => height, "time" => time} | _] when is_integer(height) and is_integer(time) ->
        {height, time}

      _ ->
        nil
    end
  end

  defp row_time(%{status: :active, height: height}, tip, _head),
    do: Upgrades.activation_time(height, tip)

  defp row_time(%{status: :scheduled, height: height}, _tip, head), do: due(height, head)
  defp row_time(_not_scheduled, _tip, _head), do: nil

  # When block `height` is due, counted from the head; nil without its time.
  defp due(height, {at, time}) when is_integer(time), do: Upgrades.estimate(height, at, time)
  defp due(_height, _no_time), do: nil

  defp ics(name, height, tip, tip_time) do
    start = Upgrades.estimate(height, tip, tip_time)
    utc = &(&1 |> DateTime.from_unix!() |> Calendar.strftime("%Y%m%dT%H%M%SZ"))

    Enum.map_join(
      [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Zcash Explorer//Network upgrades//EN",
        "BEGIN:VEVENT",
        "UID:#{name}-#{height}@#{ZcashExplorerWeb.Endpoint.host()}",
        "DTSTAMP:" <> utc.(tip_time),
        "DTSTART:" <> utc.(start),
        "DTEND:" <> utc.(start + 3600),
        "SUMMARY:" <> ics_text("#{name} activates at ##{ZcashExplorer.Format.int(height)}"),
        "DESCRIPTION:" <>
          ics_text("Estimated at 25 s per block from block ##{ZcashExplorer.Format.int(tip)}."),
        "END:VEVENT",
        "END:VCALENDAR"
      ],
      &(&1 <> "\r\n")
    )
  end

  # RFC 5545 TEXT values escape backslashes, semicolons and commas.
  defp ics_text(text), do: String.replace(text, ["\\", ";", ","], &("\\" <> &1))

  def blockchain_info_api(conn, _params) do
    info = ZcashExplorer.Cache.get("metrics", %{})
    build = ZcashExplorer.Cache.field("info", "build")
    info = Map.put(info, "build", build)
    json(conn, info)
  end

  @doc """
  GET /api/supply

  - If no query params: returns valuePools array as JSON.
  - If `q=totalSupply`: returns the total chain supply as plain text.
  - If `q=circulatingSupply`: returns circulating supply (total minus the lockboxes) as plain text.
  - If invalid query, returns 404.

  ### Example Usage

  - `/api/supply` → `[ %{...}, ... ]`
  - `/api/supply?q=totalSupply` → `"123456.78"`
  - `/api/supply?q=circulatingSupply` → `"654321.09"`
  """
  def supply(conn, params) do
    with {:ok, info} <- ZcashExplorer.Cache.fetch("metrics"),
         pools when is_list(pools) <- info["valuePools"] do
      supply_response(conn, params, info, pools)
    else
      _cold_cache ->
        conn
        |> ZcashExplorerWeb.CacheControl.no_store()
        |> send_resp(503, "supply not available yet")
    end
  end

  defp supply_response(conn, params, _info, pools) when map_size(params) == 0,
    do: json(conn, pools)

  # Integer zats, so the text never carries float noise; a chain with no
  # lockbox pool subtracts nothing. NU8's lockbox (fdldf, ZIP 1018) is not
  # circulating either.
  defp supply_response(conn, %{"q" => "totalSupply"}, info, _pools),
    do: send_resp(conn, 200, ZcashExplorer.Format.zec_plain(zat(info["chainSupply"])))

  defp supply_response(conn, %{"q" => "circulatingSupply"}, info, pools) do
    lockboxes =
      Enum.sum(for %{"id" => id} = pool <- pools, id in ~w(lockbox fdldf), do: zat(pool))

    send_resp(conn, 200, ZcashExplorer.Format.zec_plain(zat(info["chainSupply"]) - lockboxes))
  end

  defp supply_response(conn, _params, _info, _pools),
    do: send_resp(conn, 404, "valid query keys are 'totalSupply' and 'circulatingSupply'")

  defp zat(%{"chainValueZat" => zat}) when is_integer(zat), do: zat
  defp zat(%{"chainValue" => zec}), do: round(zec * 100_000_000)

  defp cache_recent(conn, _opts), do: ZcashExplorerWeb.CacheControl.recent(conn)
end
