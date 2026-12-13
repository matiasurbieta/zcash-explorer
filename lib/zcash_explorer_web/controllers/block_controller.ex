defmodule ZcashExplorerWeb.BlockController do
  use ZcashExplorerWeb, :controller

  @default_limit 20
  # Each listed block costs two RPC calls on a cache miss, and `limit` comes
  # straight from the query string.
  @max_limit 50
  # zebra finalizes blocks deeper than this; a listing entirely below it can't
  # change, so it is kept for the cache-wide hour instead of 15s.
  @reorg_window 100

  # `hash` may also be a height, which a reorg can point at another block;
  # CacheControl keys off confirmations, so both are cached only once final.
  def get_block(conn, %{"hash" => hash}) do
    case Zcashex.getblock(hash, 1) do
      {:ok, basic_block_data} ->
        conn
        |> ZcashExplorerWeb.CacheControl.for_confirmations(basic_block_data["confirmations"])
        |> render_block(hash, basic_block_data)

      {:error, _reason} ->
        conn |> ZcashExplorerWeb.CacheControl.no_store() |> not_found(hash)
    end
  end

  def index(conn, params) do
    limit = min(parse_int(params["limit"]) || @default_limit, @max_limit)

    case parse_int(params["block"]) || tip_height() do
      nil ->
        not_found(conn, "blocks")

      from_block ->
        render_index(conn, from_block, limit, is_nil(params["block"]))
    end
  end

  # Full verbosity (2) is only needed to render a single block's transactions.
  # Anything over 250 txs is rendered from the light listing instead.
  defp render_block(conn, hash, basic_block_data) do
    txs = basic_block_data["tx"] || []

    with true <- length(txs) in 1..250,
         {:ok, block_data} <- Zcashex.getblock(hash, 2) do
      block_data = Zcashex.Block.from_map(block_data)

      render(conn, "index.html",
        block_data: block_data,
        block_subsidy: nil,
        page_title: "Zcash block #{block_data.height}"
      )
    else
      _ ->
        render(conn, "basic_block.html",
          block_data: basic_block_data,
          page_title: "Zcash block #{hash}"
        )
    end
  end

  defp render_index(conn, from_block, limit, disable_previous) do
    to_block = max(from_block - limit, 0)
    blocks_data = cached_block_headers(to_block, from_block)

    render(conn, "blocks.html",
      blocks_data: blocks_data,
      disable_next: from_block == 0,
      disable_previous: disable_previous,
      date: "",
      previous: from_block + limit,
      next: to_block,
      page_title: "Zcash latest blocks"
    )
  end

  # Bots poll /blocks continuously and every miss costs 21 getblock plus 21
  # getblockheader calls through the single Zcashex process, which is what
  # pushed responses past nginx's 36s proxy_read_timeout. Cachex.fetch/3
  # collapses concurrent callers onto one computation instead of stampeding.
  defp cached_block_headers(to_block, from_block) do
    key = "block_headers:#{to_block}:#{from_block}"

    case Cachex.fetch(:app_cache, key, fn -> {:commit, block_headers(to_block, from_block)} end) do
      # Only the run that computed the value sets the TTL. Refreshing it on
      # every hit would slide the expiry forward under steady traffic and the
      # listing would never refresh. This Cachex version ignores a per-commit
      # ttl, so without it the entry would inherit the cache-wide 1h default.
      {:commit, headers} ->
        unless final?(from_block), do: Cachex.expire(:app_cache, key, :timer.seconds(15))
        headers

      {:ok, headers} ->
        headers

      _ ->
        []
    end
  end

  defp block_headers(to_block, from_block) do
    to_block..from_block
    |> Task.async_stream(&block_header/1,
      max_concurrency: System.schedulers_online() * 2,
      ordered: false,
      timeout: 20_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, {:ok, header}} -> [header]
      _ -> []
    end)
    |> Enum.reverse()
  end

  # Verbosity 1 already carries the hash; verbosity 2 pulled every transaction
  # of every listed block just to read it.
  defp block_header(height) do
    with {:ok, %{"hash" => hash}} <- Zcashex.getblock(height, 1) do
      Zcashex.getblockheader(hash)
    end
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

  defp cached_tip, do: ZcashExplorer.Cache.field("metrics", "blocks")

  defp final?(height) do
    case cached_tip() do
      tip when is_integer(tip) -> height <= tip - @reorg_window
      _ -> false
    end
  end

  defp parse_int(nil), do: nil

  defp parse_int(value) do
    case Integer.parse(value) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  defp not_found(conn, subject) do
    conn
    |> put_status(:not_found)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render(:"404", subject: subject)
  end
end
