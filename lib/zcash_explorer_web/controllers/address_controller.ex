defmodule ZcashExplorerWeb.AddressController do
  use ZcashExplorerWeb, :controller
  require Logger

  alias ZcashExplorer.Addresses.{History, Unified}
  alias ZcashExplorer.{Format, Home, SlowLog}
  alias ZcashExplorerWeb.{AddressView, ApiController, CacheControl, SearchController}
  alias ZcashExplorerWeb.TransactionView

  @page 25
  # Up to this many transactions an address is counted exactly and its
  # unspent outputs are asked for. Measured on the node, Dec 18 2026: the
  # Zcash Community Grants address has 72,610 of each; getaddressutxos took
  # 3.3 s for 17 MB and getaddresstxids over the whole chain 1.2 s for 5 MB,
  # and neither call takes a limit.
  @count_cap 1_000
  @utxos_shown 500
  @csv_rows 1_000
  # A coinbase output can be spent 100 blocks after its own.
  @maturity 100

  # A key typed into the URL by hand never reaches the node: the same refusal
  # search gives, before any of the lookups below.
  plug :refuse_keys when action in [:get_address, :get_ua]

  defp refuse_keys(%{params: %{"address" => address}} = conn, _opts) do
    if SearchController.key(address),
      do: conn |> SearchController.refuse_key(address) |> halt(),
      else: conn
  end

  defp refuse_keys(conn, _opts), do: conn

  # The shape decides the page before anything reaches the node: a shielded
  # or unified address has no transparent balance or history to ask for, and
  # a string that is no address is the 404. A post-quantum receiver's lookup
  # string (a `tu` address holding only that receiver) has both: zebra 8.0
  # indexes it as it does a transparent address.
  def get_address(conn, %{"address" => address} = params) do
    case SearchController.classify(address) do
      :transparent ->
        transparent(conn, address, params)

      :shielded ->
        render_z_address(conn, address)

      :unified ->
        if lookup?(address), do: transparent(conn, address, params), else: get_ua(conn, params)

      _other ->
        invalid_address(conn)
    end
  end

  @doc "Whether `address` is a post-quantum receiver's canonical lookup string."
  def lookup?(address), do: Unified.pq_receiver(address) == {:only, address}

  @doc """
  The page's transactions as CSV, from `?before=` down: at most
  #{@csv_rows} rows. Kept for a day only when a cursor selected it and every
  row is final, as the API's pages are.
  """
  def txs_csv(conn, %{"address" => address} = params) do
    with true <- SearchController.classify(address) == :transparent or lookup?(address),
         {:ok, tip1} <- ApiController.tip_before(),
         before = cursor(params, tip1),
         {:ok, body, final?} <-
           ApiController.shared("address-csv:#{address}:#{before}", fn ->
             if busy?(), do: {:error, :busy}, else: csv(address, before, before < tip1)
           end) do
      conn
      |> cache(final?)
      |> put_resp_content_type("text/csv")
      |> put_resp_header(
        "content-disposition",
        ~s(attachment; filename="zcash-address-#{address}.csv")
      )
      |> send_resp(200, body)
    else
      error ->
        status = if node_failed?(error), do: 503, else: 404

        conn
        |> CacheControl.no_store()
        |> send_resp(status, if(status == 404, do: "Not found", else: "Not available"))
    end
  end

  defp csv(address, before, cursor?) do
    with {:ok, rows, _older} <- History.page(address, before, @csv_rows, own_inputs: true) do
      rows = Enum.take(rows, @csv_rows)
      # This route runs no pipeline, so no ConfigInjector assign.
      network = Application.get_env(:zcash_explorer, Zcashex)[:zcash_network]
      page = if cursor?, do: :cursor, else: :first_page

      {:ok, IO.iodata_to_binary(AddressView.csv(rows, TransactionView.unit(network))),
       ApiController.day_cacheable?(page, rows)}
    end
  end

  defp cache(conn, true), do: put_resp_header(conn, "cache-control", "public, max-age=86400")
  defp cache(conn, false), do: CacheControl.recent(conn)

  # z_listunifiedreceivers omits a post-quantum receiver, so it is read here:
  # beside others it is listed with them, under its lookup string; alone, the
  # address is another spelling of that string (capitals, an expiry), and zebra,
  # which takes either, says whether it is a valid one.
  def get_ua(conn, %{"address" => ua}) do
    case {SearchController.classify(ua), Unified.pq_receiver(ua)} do
      {:unified, {:only, ^ua}} ->
        transparent(conn, ua, conn.params)

      {:unified, {:only, lookup}} ->
        case Zcashex.getaddressbalance(ua) do
          {:ok, _} -> redirect(conn, to: "/address/#{lookup}")
          error -> if node_failed?(error), do: unavailable(conn), else: invalid_address(conn)
        end

      {:unified, pq} ->
        receivers(conn, ua, pq)

      _not_unified ->
        invalid_address(conn)
    end
  end

  defp receivers(conn, ua, pq) do
    case Zcashex.z_listunifiedreceivers(ua) do
      {:ok, details} when is_map(details) ->
        conn
        |> CacheControl.recent()
        |> render("u_address.html",
          address: ua,
          receivers:
            AddressView.receivers(details) ++
              for({:beside, lookup} <- [pq], do: {"post-quantum", lookup}),
          nu8: nu8(),
          page_title: "Unified address #{Format.short(ua)} · Zcash Explorer"
        )

      error ->
        if node_failed?(error), do: unavailable(conn), else: invalid_address(conn)
    end
  end

  # The balance, the count, one page of the history and the unspent
  # outputs, computed once per address and cursor every 15 s for every
  # caller. The balance and the outputs move with the tip, so the page is
  # never kept longer, whatever its rows.
  defp transparent(conn, address, params) do
    with {:ok, tip1} <- ApiController.tip_before(),
         before = cursor(params, tip1),
         {:ok, page} <-
           ApiController.shared("address:#{address}:#{before}", fn ->
             if busy?(), do: {:error, :busy}, else: load(address, before, tip1)
           end) do
      conn
      |> CacheControl.recent()
      |> render(
        "address.html",
        Map.merge(page, %{
          address: address,
          stream: stream(address),
          first_page: before == tip1,
          before: before,
          cap: @count_cap,
          per_page: @page,
          csv_rows: @csv_rows,
          pq: lookup?(address),
          page_title:
            "#{if lookup?(address), do: "Post-quantum", else: "Transparent"} address #{Format.short(address)} · Zcash Explorer"
        })
      )
    else
      error ->
        if node_failed?(error) do
          # Why, never for whom: node_failed?/1 is false for any answer that names the address.
          Logger.warning(
            "address page: 503, the node gave #{inspect(error, printable_limit: 80)}"
          )

          unavailable(conn)
        else
          invalid_address(conn)
        end
    end
  end

  # `?before=` is a height, exclusive; the old `?s=&e=` links ended at `e`.
  defp cursor(params, tip1) do
    case positive(params["before"]) || ((e = positive(params["e"])) && e + 1) do
      before when is_integer(before) and before < tip1 -> before
      _first_page -> tip1
    end
  end

  defp positive(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp positive(_missing), do: nil

  defp load(address, before, tip1) do
    balance = Task.async(fn -> Zcashex.getaddressbalance(address) end)
    # One walk from the tip counts the transactions; the first page lists
    # from the same walk.
    walk = History.walk(address, tip1, @count_cap)
    opts = if before == tip1, do: [walk: walk, own_inputs: true], else: [own_inputs: true]

    with {:ok, %{"balance" => balance, "received" => received}} <- Task.await(balance, 35_000),
         {:ok, ids, whole?} <- walk,
         {:ok, rows, older} <- History.page(address, before, @page, opts) do
      {:ok,
       %{
         balance: balance,
         received: received,
         # nil: more than the cap, not counted.
         count: if(whole?, do: length(ids)),
         rows: Enum.map(rows, &row/1),
         older: older,
         newer: before < tip1 && History.newer(address, before, @page, tip1 - 1),
         utxos: shown(unspent(address, tip1, walk)),
         tip: tip1 - 1
       }}
    end
  end

  # What the table prints, from History's trimmed row.
  defp row(tx) do
    tx
    |> Map.take(~w(txid height confirmations delta_zat kind))
    |> Map.put("time", tx["blocktime"] || tx["time"])
  end

  # The page lists the newest; a list the node did not give reads "Not available".
  defp shown({:ok, %{rows: rows} = utxos}), do: %{utxos | rows: Enum.take(rows, @utxos_shown)}
  defp shown(_none), do: nil

  @doc """
  The address's unspent outputs at the tip below `tip1`, newest first, each
  with `"spendable_at"`: `{:ok, %{count, total, rows}}`, or `{:ok, nil}` for
  an address with more than #{@count_cap} transactions, whose list zebra
  would send whole (getaddressutxos takes no limit). `walk` is a
  `History.walk/3` from `tip1` already made. The page and the API share it.
  """
  def unspent(address, tip1, walk \\ nil) do
    with {:ok, ids, whole?} <- walk || History.walk(address, tip1, @count_cap) do
      if whole? and length(ids) <= @count_cap, do: utxos(address, tip1 - 1), else: {:ok, nil}
    end
  end

  # zebra lists them oldest first, with no limit and no word on coinbases.
  defp utxos(address, tip) do
    case Zcashex.Client.call("getaddressutxos", [%{"addresses" => [address]}], 30_000) do
      {:ok, all} when is_list(all) ->
        {:ok,
         %{
           count: length(all),
           total: all |> Enum.map(& &1["satoshis"]) |> Enum.sum(),
           rows:
             all
             |> Enum.reverse()
             |> Enum.map(&Map.put(&1, "spendable_at", spendable_at(&1, tip)))
         }}

      {:error, _reason} = error ->
        error

      _other ->
        {:error, :unavailable}
    end
  end

  # The height from which a coinbase output can be spent, when the next block
  # cannot spend it yet; nil for any other output. Only an output inside the
  # last 100 blocks can be an immature coinbase.
  defp spendable_at(%{"height" => h, "txid" => txid}, tip) when h + @maturity > tip + 1,
    do: if(coinbase?(txid, h), do: h + @maturity)

  defp spendable_at(_utxo, _tip), do: nil

  # A block's first transaction is its coinbase. Whether a txid is one never
  # changes, so the answer is kept by txid, not by height, which a reorg can
  # hand to another block.
  # ponytail: one getblock per recent output, one after the other; batch them
  # by height if an address ever holds dozens of outputs under 100 blocks old.
  defp coinbase?(txid, height) do
    lookup = fn ->
      case Zcashex.getblock(height, 1) do
        {:ok, %{"tx" => [first | _]}} -> {:commit, first == txid}
        _error -> {:ignore, false}
      end
    end

    match?(
      {_, true},
      Cachex.fetch(:app_cache, "coinbase:" <> txid, ZcashExplorer.SlowLog.carry(lookup))
    )
  end

  # The funding stream that pays this address at the tip, from the
  # getblocksubsidy answer Home's warmer keeps: `%{name, zat, zip}` and the
  # height asked, or nil.
  defp stream(address) do
    with %{height: height, rows: rows} <- Home.new_coins(ZcashExplorer.Cache.get("subsidy")),
         %{} = row <- Enum.find(rows, &(&1[:address] == address)) do
      Map.put(row, :height, height)
    else
      _none -> nil
    end
  end

  # On 2026-12-19 a crawler rotating through ~200 IPs an hour asked for a
  # different address each time, past every cache: pages of sweeps piled up,
  # the node's load passed 20 and pages timed out. At most busy_max/1 histories
  # are computed at once per host; past that a page answers 503 at once. The
  # slot belongs to the process computing (Registry drops it when it ends),
  # so a visitor who leaves early does not keep it.
  @doc false
  def busy? do
    if length(Registry.lookup(ZcashExplorer.Busy, :history)) >= busy_max(SlowLog.load()) do
      true
    else
      {:ok, _} = Registry.register(ZcashExplorer.Busy, :history, nil)
      false
    end
  end

  # Four while the host (8 cores, shared with zebra) has CPU to spare, two
  # once it is busy or its load is unknown: under the crawl four still timed
  # out, and a fixed two turned visitors away from an idle host.
  @doc false
  def busy_max(load) do
    case Float.parse(load) do
      {load, _} when load < 8 -> 4
      _ -> 2
    end
  end

  # A node that is down, restarting or timing out is not an address that
  # does not exist. zebra rejects an address in words ("parse error: invalid
  # Bech32 encoding", "Address is not Bech32m encoded", "TEX addresses are
  # not supported by the address index..."); anything else, a refused
  # connection included, says nothing about the address.
  @doc false
  def node_failed?({:error, reason}) when is_binary(reason),
    do: not (reason =~ ~r/address|encod|parse error|typecode/i)

  def node_failed?({:error, _reason}), do: true
  def node_failed?(:unavailable), do: true
  def node_failed?(_not_an_address), do: false

  # The pool and network come from the prefix of an address with the shape
  # search takes for a shielded one (a checksum is not checked).
  defp render_z_address(conn, address) do
    conn
    |> CacheControl.recent()
    |> render("z_address.html",
      address: address,
      pool:
        if(String.starts_with?(address, ["zs1", "ztestsapling1"]),
          do: "sapling",
          else: "sprout"
        ),
      network: if(String.starts_with?(address, ["zs1", "zc"]), do: "Mainnet", else: "Testnet"),
      nu8: nu8(),
      page_title: "Shielded address #{Format.short(address)} · Zcash Explorer"
    )
  end

  # Sapling's tag follows NU8 (Components.pool_status/2).
  defp nu8, do: ZcashExplorer.Upgrades.nu8(ZcashExplorer.Cache.get("metrics"))

  # An address the node does not know gets the site's 404 page.
  defp invalid_address(conn) do
    conn
    |> CacheControl.no_store()
    |> put_status(:not_found)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("404.html")
  end

  defp unavailable(conn) do
    conn
    |> CacheControl.no_store()
    |> put_status(:service_unavailable)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("503.html")
  end
end
