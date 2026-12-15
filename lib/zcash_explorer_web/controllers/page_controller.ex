defmodule ZcashExplorerWeb.PageController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Upgrades

  # Three clients poll these ~126k times a day; they read warmer output that
  # only changes every 15s, so nginx and Cloudflare can answer for us.
  plug :cache_recent when action in [:blockchain_info_api, :supply]

  def index(conn, _params) do
    render(conn, "index.html", page_title: "Zcash Explorer - Search the Zcash Blockchain")
  end

  # The status strip alone, for app.js to put into every page's empty shell.
  # It reads only the warmers' cache, which they refresh every 15s.
  def strip(conn, _params) do
    case ZcashExplorerWeb.Strip.current() do
      nil ->
        conn |> ZcashExplorerWeb.CacheControl.no_store() |> send_resp(204, "")

      strip ->
        conn
        |> ZcashExplorerWeb.CacheControl.recent()
        |> html(Phoenix.HTML.Safe.to_iodata(ZcashExplorerWeb.Components.strip(%{strip: strip})))
    end
  end

  # Today's policy inside the shell, without a session (Phase 6 rewrites the
  # copy). 15s, so a deploy's change shows at once.
  def privacy(conn, _params) do
    conn
    |> ZcashExplorerWeb.CacheControl.recent()
    |> render("privacy.html", page_title: "Zcash Explorer - Privacy Policy")
  end

  # The router sets :to for each route that moved.
  def moved(conn, _params),
    do: conn |> put_status(:moved_permanently) |> redirect(to: conn.assigns.to)

  def broadcast(conn, _params) do
    render(conn, "broadcast.html",
      csrf_token: get_csrf_token(),
      page_title: "Broadcast raw Zcash transaction"
    )
  end

  def do_broadcast(conn, params) do
    tx_hex = params["tx-hex"]

    case Zcashex.sendrawtransaction(tx_hex) do
      {:ok, resp} ->
        conn
        |> put_flash(:info, resp)
        |> render("broadcast.html",
          csrf_token: get_csrf_token(),
          page_title: "Broadcast raw Zcash transaction"
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> render("broadcast.html",
          csrf_token: get_csrf_token(),
          page_title: "Broadcast raw Zcash Transaction"
        )
    end
  end

  def disclosure(conn, _params) do
    render(conn, "disclosure.html",
      csrf_token: get_csrf_token(),
      disclosed_data: nil,
      disclosure_hex: nil,
      page_title: "Zcash Payment Disclosure"
    )
  end

  def do_disclosure(conn, params) do
    disclosure_hex = String.trim(params["disclosure-hex"])

    case Zcashex.z_validatepaymentdisclosure(disclosure_hex) do
      {:ok, resp} ->
        conn
        |> put_flash(:info, resp)
        |> render("disclosure.html",
          csrf_token: get_csrf_token(),
          disclosed_data: resp,
          disclosure_hex: disclosure_hex,
          page_title: "Zcash Payment Disclosure"
        )

      {:error, reason} ->
        conn
        |> put_flash(:error, reason)
        |> render("disclosure.html",
          csrf_token: get_csrf_token(),
          disclosed_data: nil,
          disclosure_hex: disclosure_hex,
          page_title: "Zcash Payment Disclosure"
        )
    end
  end

  def mempool(conn, _params) do
    render(conn, "mempool.html", page_title: "Zcash Mempool")
  end

  def nodes(conn, _params) do
    render(conn, "nodes.html", page_title: "Zcash Nodes")
  end

  def vk(conn, _params) do
    height =
      case ZcashExplorer.Cache.fetch("metrics") do
        {:ok, info} ->
          info["blocks"] - 10000

        {:error, _reason} ->
          # hardcoded to canopy
          1_046_400
      end

    render(conn, "vk.html",
      csrf_token: get_csrf_token(),
      height: height,
      page_title: "Zcash Viewing Key"
    )
  end

  def do_import_vk(conn, params) do
    height = params["scan-height"]
    vkey = params["vkey"]
    cur_jobs = Cachex.get!(:app_cache, "nbjobs") || 1

    with true <- String.starts_with?(vkey, "zxview"),
         true <- is_integer(String.to_integer(height)),
         true <- String.to_integer(height) >= 0,
         true <- cur_jobs <= 10 do
      cmd =
        System.cmd("docker", [
          "create",
          "-t",
          "-i",
          "--rm",
          "--ulimit",
          "nofile=90000:90000",
          "--cpus",
          Application.get_env(:zcash_explorer, Zcashex)[:vk_cpus],
          "-m",
          Application.get_env(:zcash_explorer, Zcashex)[:vk_mem],
          Application.get_env(:zcash_explorer, Zcashex)[:vk_runnner_image],
          "zecwallet-cli",
          "import",
          vkey,
          height
        ])

      container_id = elem(cmd, 0) |> String.trim_trailing("\n") |> String.slice(0, 12)
      Task.start(fn -> System.cmd("docker", ["start", "-a", "-i", container_id]) end)

      render(conn, "vk_txs.html",
        csrf_token: get_csrf_token(),
        height: height,
        container_id: container_id,
        page_title: "Zcash Viewing Key"
      )
    else
      false ->
        conn
        |> put_flash(:error, "Invalid Input")
        |> render("vk.html",
          csrf_token: get_csrf_token(),
          height: height,
          page_title: "Zcash Viewing Key"
        )
    end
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

  # Activation dates come from block headers and the next halving from a
  # search over getblocksubsidy; both are cached, so most renders read only
  # the cache. 15s: statuses and estimates follow the tip.
  def upgrades(conn, _params) do
    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, %{"blocks" => tip, "upgrades" => %{}} = metrics} when is_integer(tip) ->
        head = head()
        halving = Upgrades.next_halving(tip)

        # ponytail: one header lookup after another, so a hung node on a cold
        # cache costs 11 x the 10 s RPC timeout; Task.async_stream if that bites.
        rows =
          for row <- Upgrades.list(metrics), do: Map.put(row, :time, row_time(row, tip, head))

        conn
        |> ZcashExplorerWeb.CacheControl.recent()
        |> render("upgrades.html",
          v21: true,
          page_title: "Zcash network upgrades",
          rows: rows,
          nu8: Enum.find(rows, &(&1.name == "NU8")),
          tip: tip,
          halving: halving,
          halving_time: halving && due(elem(halving, 0), head)
        )

      _cold ->
        conn
        |> ZcashExplorerWeb.CacheControl.no_store()
        |> put_status(503)
        |> render("upgrades.html", v21: true, page_title: "Zcash network upgrades", rows: nil)
    end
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

  # When block `height` is due, counted from the head; nil without one.
  defp due(height, {at, time}), do: Upgrades.estimate(height, at, time)
  defp due(_height, nil), do: nil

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
  - If `q=circulatingSupply`: returns circulating supply (total minus lockbox) as plain text.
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
  # lockbox pool subtracts nothing.
  defp supply_response(conn, %{"q" => "totalSupply"}, info, _pools),
    do: send_resp(conn, 200, ZcashExplorer.Format.zec_plain(zat(info["chainSupply"])))

  defp supply_response(conn, %{"q" => "circulatingSupply"}, info, pools) do
    lockbox = Enum.find_value(pools, 0, &(&1["id"] == "lockbox" && zat(&1)))
    send_resp(conn, 200, ZcashExplorer.Format.zec_plain(zat(info["chainSupply"]) - lockbox))
  end

  defp supply_response(conn, _params, _info, _pools),
    do: send_resp(conn, 404, "valid query keys are 'totalSupply' and 'circulatingSupply'")

  defp zat(%{"chainValueZat" => zat}) when is_integer(zat), do: zat
  defp zat(%{"chainValue" => zec}), do: round(zec * 100_000_000)

  defp cache_recent(conn, _opts), do: ZcashExplorerWeb.CacheControl.recent(conn)
end
