defmodule ZcashExplorerWeb.BlockController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Blocks.{Fees, Headers, Reward, Stats}
  alias ZcashExplorerWeb.{BlockView, CacheControl}

  @default_limit 20
  # Each listed block costs an RPC call on a cache miss, and `limit` comes
  # straight from the query string.
  @max_limit 50
  # Up to this many transactions the page draws the tile map from
  # getblock(h, 2); a bigger block lists its txids from getblock(h, 1).
  @max_txs 250

  # zebra reads a negative height from the tip (-1 is the tip), so such a URL
  # names another block each time one is mined: send it, uncached, to the
  # height it names now.
  plug :absolute when action in [:get_block, :transactions_csv, :map_svg]

  defp absolute(%{params: %{"hash" => "-" <> _ = rel}} = conn, _opts) do
    case Integer.parse(rel) do
      {n, ""} when n < 0 -> conn |> pin(rel) |> halt()
      # Not a whole number: getblock answers it as any other string.
      _other -> conn
    end
  end

  defp absolute(conn, _opts), do: conn

  defp pin(conn, rel) do
    case Zcashex.getblockheader(rel) do
      {:ok, %{"height" => h}} when is_integer(h) ->
        # From the decoded segments: the raw path may spell "-" as "%2D".
        path = "/" <> Enum.join(List.replace_at(conn.path_info, 1, Integer.to_string(h)), "/")
        conn |> CacheControl.no_store() |> redirect(to: path)

      {:error, reason} ->
        fail(conn, missing?(reason))

      _other ->
        fail(conn, false)
    end
  end

  defp fail(%{private: %{phoenix_action: :get_block}} = conn, true),
    do: conn |> CacheControl.no_store() |> not_found()

  defp fail(%{private: %{phoenix_action: :get_block}} = conn, false), do: unavailable(conn)
  defp fail(conn, missing), do: download_error(conn, if(missing, do: 404, else: 503))

  # `hash` may also be a height, which a reorg can point at another block;
  # CacheControl keys off confirmations, so both are cached only once final.
  def get_block(conn, %{"hash" => hash}) do
    with {:ok, %{"tx" => [coinbase_id | _]} = block} <- Zcashex.getblock(hash, 1),
         {:ok, txs} <- transactions(block),
         {:ok, coinbase} <- coinbase(txs, coinbase_id) do
      render_block(conn, block, txs, coinbase)
    else
      # A node that is down or restarting is not a block that doesn't exist.
      {:error, reason} ->
        if missing?(reason),
          do: conn |> CacheControl.no_store() |> not_found(),
          else: unavailable(conn)

      _no_block ->
        unavailable(conn)
    end
  end

  # By hash: a height could name another block by now.
  defp transactions(%{"tx" => ids, "hash" => hash}) when length(ids) <= @max_txs do
    with {:ok, %{"tx" => [%{} | _] = txs}} <- Zcashex.getblock(hash, 2), do: {:ok, txs}
  end

  defp transactions(_block), do: {:ok, nil}

  defp coinbase([coinbase | _], _id), do: {:ok, coinbase}
  defp coinbase(nil, id), do: Zcashex.getrawtransaction(id, 1)

  defp render_block(conn, block, txs, coinbase) do
    h = block["height"]
    # The previous block gives the interval; either neighbour its tx count.
    prev = neighbour(block["previousblockhash"]) || header(block["previousblockhash"])
    next = neighbour(block["nextblockhash"])
    # Reward.at asks for the block and its coinbase, which are here already.
    reward = Reward.at(h, &rpc(&1, &2, block, coinbase))
    fees = if txs, do: Fees.per_tx(txs)
    # The upgrades (an activation line, Sapling's tag) come from the cached
    # chain info, cold only at boot.
    metrics = ZcashExplorer.Cache.get("metrics")

    # A final page is cached for a day, so it must be whole: anything the
    # node failed to give may come on the next request, and the next block,
    # at 99 confirmations when this one reaches 100, must be final too.
    whole =
      (reward != nil or h < Reward.first_halving()) and
        (prev["tx_count"] != nil or is_nil(block["previousblockhash"])) and
        (CacheControl.final?(next["confirmations"]) or is_nil(block["nextblockhash"])) and
        fees_whole?(txs, fees) and metrics != nil

    conn
    |> cache(block["confirmations"], whole)
    |> render("block.html",
      page_title: "Block #{h} · Zcash Explorer",
      description: BlockView.lead_text(block, txs, prev),
      block: block,
      txs: txs,
      coinbase: coinbase,
      fees: fees,
      reward: reward,
      prev: prev,
      next: next,
      # The 3,456 blocks before this one, when the store holds them all (a
      # block of the last day): read from memory, no node call. A page
      # without them is still whole.
      before: Stats.before(h),
      # Sapling's tag in "This block moved" (Components.pool_status/2).
      nu8: ZcashExplorer.Upgrades.nu8(metrics),
      upgrade: activated(metrics, h)
    )
  end

  # The upgrade that activated at height `h`, if one did.
  defp activated(%{"upgrades" => %{}} = metrics, h),
    do:
      Enum.find(ZcashExplorer.Upgrades.list(metrics), &(&1.height == h and &1.status == :active))

  defp activated(_metrics, _h), do: nil

  # Every fee but the coinbase's, unless the block is past the lookup cap
  # (then they never come) or too big for the map (then none are shown).
  defp fees_whole?(nil, _fees), do: true
  defp fees_whole?(txs, fees), do: Fees.capped?(txs) or Enum.all?(tl(fees), &is_integer/1)

  @doc """
  The map's downloads (the chart recipe's CSV and SVG buttons): the table's
  rows, or the tiles, from the page's own getblock(h, 2), cached as the page.
  """
  def transactions_csv(conn, %{"hash" => hash}), do: download(conn, hash, "csv")
  def map_svg(conn, %{"hash" => hash}), do: download(conn, hash, "svg")

  defp download(conn, hash, format) do
    with {:ok, %{"tx" => [_ | _]} = block} <- Zcashex.getblock(hash, 1),
         {:ok, [_ | _] = txs} <- transactions(block) do
      h = block["height"]

      {body, type, whole} =
        case format do
          "csv" ->
            fees = Fees.per_tx(txs)
            # These routes run no pipeline, so no ConfigInjector assign.
            network = Application.get_env(:zcash_explorer, Zcashex)[:zcash_network]
            unit = ZcashExplorerWeb.TransactionView.unit(network)
            {BlockView.csv(txs, fees, unit), "text/csv", fees_whole?(txs, fees)}

          "svg" ->
            {BlockView.map_svg(txs, h), "image/svg+xml", true}
        end

      conn
      |> cache(block["confirmations"], whole)
      |> put_resp_content_type(type)
      |> put_resp_header(
        "content-disposition",
        ~s(attachment; filename="zcash-block-#{h}.#{format}")
      )
      |> send_resp(200, body)
    else
      # No map above 250 transactions: nothing to download.
      {:ok, nil} -> download_error(conn, 404)
      {:error, reason} -> download_error(conn, if(missing?(reason), do: 404, else: 503))
      _no_block -> download_error(conn, 503)
    end
  end

  defp download_error(conn, status) do
    conn
    |> CacheControl.no_store()
    |> send_resp(status, if(status == 404, do: "Not found", else: "Not available"))
  end

  defp rpc(:getblock, [_h, 1], block, _coinbase), do: {:ok, block}
  defp rpc(:getrawtransaction, [id, 1], _block, %{"txid" => id} = tx), do: {:ok, tx}
  defp rpc(method, args, _block, _coinbase), do: apply(Zcashex, method, args)

  defp neighbour(nil), do: nil

  defp neighbour(hash) do
    case Zcashex.getblock(hash, 1) do
      {:ok, %{"tx" => txs} = block} -> Map.put(block, "tx_count", length(txs))
      _error -> nil
    end
  end

  # The header alone still dates the previous block, for the interval.
  defp header(nil), do: nil

  defp header(hash) do
    case Zcashex.getblockheader(hash) do
      {:ok, %{"time" => _} = header} -> header
      _error -> nil
    end
  end

  defp cache(conn, n, whole) do
    if CacheControl.final?(n) and not whole,
      do: CacheControl.recent(conn),
      else: CacheControl.for_confirmations(conn, n)
  end

  # zebra's answers for a block it does not have ("Block not found", "block
  # height not in best chain", "underflow when adding negative height to tip")
  # or for a string that is neither a hash nor a height ("parse error: ...").
  # Anything else (a refused connection, a timeout) says nothing about the block.
  @doc false
  def missing?(reason),
    do:
      is_binary(reason) and
        reason =~ ~r/not found|not in best chain|negative height|parse error/i

  # `block` is the newest height listed; without it the list starts at the tip.
  def index(conn, params) do
    limit = (parse_int(params["limit"]) || @default_limit) |> max(1) |> min(@max_limit)

    block = parse_int(params["block"])

    case block || tip_height() do
      # no tip: the node is down and the cache cold, as the API says too
      nil ->
        unavailable(conn)

      from ->
        render_index(conn, from, limit, block != nil)
    end
  end

  defp render_index(conn, from, limit, older?) do
    to = max(from - limit + 1, 0)

    case Headers.range(to, from) do
      {:ok, [newest | _] = blocks} ->
        # The first page follows the tip. An older page whose newest block is
        # final reads the same all day, as /api/v1/blocks; Headers.range never
        # gives a list with a hole in it.
        conn =
          if older?,
            do: CacheControl.for_confirmations(conn, newest["confirmations"]),
            else: CacheControl.recent(conn)

        render(conn, "blocks.html",
          page_title: "Blocks · Zcash Explorer",
          blocks: blocks,
          first_page: not older?,
          limit: limit,
          newer: older? && newer_path(from + @default_limit),
          older: if(to > 0, do: "/blocks?block=#{to - 1}")
        )

      # Only heights above the tip: no block there yet.
      {:ok, []} ->
        conn |> CacheControl.no_store() |> not_found()

      # A block the node did not give twice: no list with a hole in it.
      :error ->
        unavailable(conn)
    end
  end

  # A page that would reach the tip is the first page, which follows it.
  defp newer_path(from) do
    tip = Headers.tip()
    if is_integer(tip) and from >= tip, do: "/blocks", else: "/blocks?block=#{from}"
  end

  defp unavailable(conn) do
    conn
    |> CacheControl.no_store()
    |> put_status(:service_unavailable)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("503.html")
  end

  # A Zcashex call that exceeds its GenServer timeout exits rather than
  # returning {:error, _}, so the case alone never saw it. The metrics warmer
  # refreshes this every 15s, which beats 404ing the block list over a blip.
  defp tip_height do
    case Zcashex.getblockcount() do
      {:ok, n} -> n
      _ -> cached_tip()
    end
  catch
    :exit, _ -> cached_tip()
  end

  defp cached_tip, do: Headers.tip()

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  # nil, or a list or map (?block[]=1)
  defp parse_int(_not_text), do: nil

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("404.html")
  end
end
