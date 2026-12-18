defmodule ZcashExplorerWeb.ApiController do
  @moduledoc """
  JSON for clients that were already calling these paths and getting 404s
  (in 1.5 days: 21,186 on the Esplora address route from 38 IPs, 506 on the
  Insight one, 362 on /api/v1/blocks).

  Esplora and Insight are served best effort: core fields only, transparent
  addresses only, amounts in zats (Insight's ZEC fields aside). Objects carry
  a height and a status, never a confirmation count, because responses get
  cached. A response is cached for a day only when a cursor selected it and
  every row in it is final; a first page can gain a newer row at any block.
  """
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Addresses.History
  alias ZcashExplorer.Blocks.Headers
  alias ZcashExplorer.Transactions.Kind
  alias ZcashExplorerWeb.{CacheControl, SearchController}

  @esplora_page 25
  @insight_txids 1_000
  @blocks_default 20
  @blocks_max 50

  # GET /api/address/:addr/txs
  def esplora_txs(conn, %{"addr" => addr}) do
    with :ok <- transparent(addr), {:ok, before} <- tip_before() do
      esplora_page(conn, addr, before, :first_page)
    else
      error -> error(conn, error)
    end
  end

  # GET /api/address/:addr/txs/chain/:last_seen_txid. Pages end on block
  # boundaries, so the next page starts below the cursor's block.
  def esplora_txs_chain(conn, %{"addr" => addr, "last_seen_txid" => last_seen}) do
    with :ok <- transparent(addr),
         :hash <- SearchController.classify(last_seen),
         {:ok, %{"height" => height}} when is_integer(height) <-
           Zcashex.getrawtransaction(String.downcase(last_seen), 1) do
      esplora_page(conn, addr, height, :cursor)
    else
      {:error, _} -> error(conn, :not_found)
      error -> error(conn, error)
    end
  end

  # GET /api/addr/:addr
  def insight_addr(conn, %{"addr" => addr}) do
    with :ok <- transparent(addr),
         {:ok, before} <- tip_before(),
         {:ok, {balance, received, txids}} <-
           shared("insight:#{addr}", fn -> insight(addr, before) end) do
      conn
      |> CacheControl.recent()
      |> json(%{
        addrStr: addr,
        balanceSat: balance,
        totalReceivedSat: received,
        totalSentSat: received - balance,
        balance: balance / 100_000_000,
        totalReceived: received / 100_000_000,
        totalSent: (received - balance) / 100_000_000,
        transactions: txids
      })
    else
      # The address is well formed, so a failed lookup is the node's.
      {:error, _} -> error(conn, :unavailable)
      error -> error(conn, error)
    end
  end

  # GET /api/v1/blocks?before=&limit=
  def blocks(conn, params) do
    limit = min(positive(params["limit"]) || @blocks_default, @blocks_max)

    case positive(params["before"]) || tip_plus_one() do
      before when is_integer(before) and before > 0 ->
        from = before - 1
        to = max(from - limit + 1, 0)

        case Headers.range(to, from) do
          {:ok, [_ | _] = headers} ->
            conn
            |> cache(params["before"] != nil and Headers.final?(from))
            |> json(%{blocks: Enum.map(headers, &block_json/1), next_before: if(to > 0, do: to)})

          # A block the node did not give twice, or none at all: never a
          # listing with a hole in it.
          _ ->
            error(conn, :unavailable)
        end

      _ ->
        error(conn, :unavailable)
    end
  end

  defp esplora_page(conn, addr, before, page) do
    case shared("esplora:#{addr}:#{before}", fn -> History.page(addr, before, @esplora_page) end) do
      {:ok, rows, _next_before} ->
        conn
        |> cache(day_cacheable?(page, rows))
        |> json(Enum.map(rows, &esplora_tx/1))

      {:error, _} ->
        error(conn, :unavailable)
    end
  end

  @doc false
  # A first page can gain a newer row at any block, and an empty page or one
  # with a row still inside the reorg window can change too.
  def day_cacheable?(page, rows),
    do:
      page == :cursor and rows != [] and
        Enum.all?(rows, &CacheControl.final?(&1["confirmations"]))

  @doc false
  def esplora_tx(tx) do
    %{
      txid: tx["txid"],
      status: %{
        confirmed: true,
        block_height: tx["height"],
        block_hash: tx["blockhash"],
        block_time: tx["blocktime"] || tx["time"],
        final: CacheControl.final?(tx["confirmations"])
      },
      vin: esplora_vins(tx),
      vout:
        Enum.map(Kind.outputs(tx), fn out ->
          %{scriptpubkey_address: address(out), value: out["valueZat"]}
        end),
      fee: tx["fee_zat"],
      size: tx["size"]
    }
  end

  # NU8 (ZIP 248): a v7 coinbase has an empty vin and a top-level `coinbase`
  # object; clients still find the coinbase marker on the first input. Its
  # post-quantum inputs (ZIP 273) follow the others, as its outputs do.
  defp esplora_vins(%{"coinbase" => %{}}), do: [%{is_coinbase: true, prevout: nil}]
  defp esplora_vins(tx), do: Enum.map(Kind.inputs(tx), &esplora_vin/1)

  defp esplora_vin(%{"coinbase" => _}), do: %{is_coinbase: true, prevout: nil}

  defp esplora_vin(vin) do
    %{
      txid: vin["txid"],
      vout: vin["vout"],
      is_coinbase: false,
      prevout: %{scriptpubkey_address: vin["address"], value: vin["valueSat"]}
    }
  end

  defp insight(addr, before) do
    with {:ok, %{"balance" => balance, "received" => received}} <- Zcashex.getaddressbalance(addr),
         {:ok, txids} <- History.txids(addr, before, @insight_txids) do
      {:ok, {balance, received, txids}}
    end
  end

  # Clients poll the same address every few seconds, and an answer costs up to
  # ~30 node calls. One computation per address per 15 s is shared by every
  # caller (Cachex.fetch also collapses concurrent ones); errors are not kept.
  @doc false
  def shared(key, fun) do
    case Cachex.fetch(:app_cache, key, fn ->
           case fun.() do
             result when elem(result, 0) == :ok -> {:commit, result}
             error -> {:ignore, error}
           end
         end) do
      {:commit, result} ->
        Cachex.expire(:app_cache, key, :timer.seconds(15))
        result

      {_hit_or_ignored, result} ->
        result
    end
  end

  defp block_json(header) do
    %{
      height: header["height"],
      hash: header["hash"],
      time: header["time"],
      size: header["size"],
      tx_count: header["tx_count"],
      difficulty: header["difficulty"],
      status: if(Headers.final?(header["height"]), do: "final", else: "confirmed")
    }
  end

  defp address(out),
    do: out |> get_in(["scriptPubKey", "addresses"]) |> List.wrap() |> List.first()

  defp transparent(addr) do
    case SearchController.classify(addr) do
      :transparent -> :ok
      kind when kind in [:shielded, :unified] -> :shielded_address
      _ -> :invalid_address
    end
  end

  @doc false
  # The height just above the tip: the cursor of a first page.
  def tip_before do
    case tip_plus_one() do
      before when is_integer(before) -> {:ok, before}
      _ -> :unavailable
    end
  end

  defp tip_plus_one do
    case Headers.tip() do
      tip when is_integer(tip) -> tip + 1
      _ -> with {:ok, tip} <- Zcashex.getblockcount(), do: tip + 1
    end
  end

  defp positive(nil), do: nil

  defp positive(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp cache(conn, true), do: put_resp_header(conn, "cache-control", "public, max-age=86400")
  defp cache(conn, false), do: CacheControl.recent(conn)

  @errors %{
    shielded_address: {400, "Shielded and unified addresses have no public history, by design."},
    invalid_address: {400, "Not a transparent address."},
    not_found: {404, "No transaction with that id."},
    unavailable: {503, "The node is not answering; try again shortly."}
  }

  defp error(conn, reason) do
    reason = if Map.has_key?(@errors, reason), do: reason, else: :not_found
    {status, message} = @errors[reason]

    conn
    |> CacheControl.no_store()
    |> put_status(status)
    |> json(%{error: reason, message: message})
  end
end
