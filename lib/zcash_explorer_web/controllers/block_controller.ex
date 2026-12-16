defmodule ZcashExplorerWeb.BlockController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Blocks.Headers

  @default_limit 20
  # Each listed block costs an RPC call on a cache miss, and `limit` comes
  # straight from the query string.
  @max_limit 50

  # `hash` may also be a height, which a reorg can point at another block;
  # CacheControl keys off confirmations, so both are cached only once final.
  def get_block(conn, %{"hash" => hash}) do
    case Zcashex.getblock(hash, 1) do
      {:ok, basic_block_data} ->
        conn
        |> ZcashExplorerWeb.CacheControl.for_confirmations(basic_block_data["confirmations"])
        |> render_block(hash, basic_block_data)

      # A node that is down or restarting is not a block that doesn't exist.
      {:error, reason} ->
        if missing?(reason),
          do: conn |> ZcashExplorerWeb.CacheControl.no_store() |> not_found(),
          else: unavailable(conn)
    end
  end

  # zebra's answers for a block it does not have ("Block not found", "block
  # height not in best chain") or for a string that is neither a hash nor a
  # height ("parse error: ..."). Anything else (a refused connection, a
  # timeout) says nothing about the block.
  defp missing?(reason),
    do: is_binary(reason) and reason =~ ~r/not found|not in best chain|parse error/i

  def index(conn, params) do
    limit = min(parse_int(params["limit"]) || @default_limit, @max_limit)

    case parse_int(params["block"]) || tip_height() do
      # no tip: the node is down and the cache cold, as the API says too
      nil ->
        unavailable(conn)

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

    case Headers.range(to_block, from_block) do
      {:ok, blocks_data} ->
        render(conn, "blocks.html",
          blocks_data: blocks_data,
          disable_next: from_block == 0,
          disable_previous: disable_previous,
          date: "",
          previous: from_block + limit,
          next: to_block,
          page_title: "Zcash latest blocks"
        )

      # A block the node did not give twice: no list with a hole in it.
      :error ->
        unavailable(conn)
    end
  end

  defp unavailable(conn) do
    conn
    |> ZcashExplorerWeb.CacheControl.no_store()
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

  defp parse_int(nil), do: nil

  defp parse_int(value) do
    case Integer.parse(value) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("404.html")
  end
end
