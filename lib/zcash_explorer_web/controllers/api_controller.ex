defmodule ZcashExplorerWeb.ApiController do
  @moduledoc """
  The JSON API: v1, and the Esplora and Insight paths clients were already
  calling and getting 404s on (in 1.5 days: 21,186 on the Esplora address
  route from 38 IPs, 506 on the Insight one, 362 on /api/v1/blocks).

  Every v1 endpoint is a JSON view of what a page shows, from the same
  modules: amounts are integer zats, and an object carries a height and a
  status (pending, confirmed, final, replaced), never a confirmation count,
  because responses get cached. A response is kept for a day only when
  nothing in it can change: a final transaction or block, or a page a
  cursor selected whose rows are all final; a first page can gain a newer
  row at any block. Errors are `{error, message}` and are never kept.

  Esplora and Insight are served best effort: core fields only, transparent
  addresses only, amounts in zats (Insight's ZEC fields aside).

  priv/static/openapi.json, llms.txt and the /api page describe every route
  here; a test holds the first two to the router.
  """
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Addresses.History
  alias ZcashExplorer.Blocks.{Headers, Reward}
  alias ZcashExplorer.{Cache, Home, Upgrades}
  alias ZcashExplorer.Transactions.{Kind, Summary}

  alias ZcashExplorerWeb.{
    AddressController,
    BlockController,
    BlockView,
    CacheControl,
    Components,
    MempoolLive,
    PageController,
    SearchController,
    TransactionController,
    TransactionView
  }

  @esplora_page 25
  @insight_txids 1_000
  @blocks_default 20
  @blocks_max 50
  @txs_default 25
  @txs_max 50

  # GET /api/v1/address/:addr
  def address(conn, %{"addr" => addr}) do
    with :ok <- transparent(addr),
         {:ok, %{"balance" => balance, "received" => received}} <-
           shared("v1-balance:#{addr}", fn -> Zcashex.getaddressbalance(addr) end) do
      conn
      |> CacheControl.recent()
      |> json(%{
        address: addr,
        balance_zat: balance,
        received_zat: received,
        sent_zat: received - balance
      })
    else
      error -> error(conn, address_error(error))
    end
  end

  # GET /api/v1/address/:addr/txs?before=&limit=. `before` is a height,
  # exclusive; at or above the tip it selects the first page. A page ends on
  # a block boundary, so it may hold a few rows more than `limit`.
  def address_txs(conn, %{"addr" => addr} = params) do
    with :ok <- transparent(addr),
         {:ok, limit} <- whole_number(params, "limit", @txs_default),
         {:ok, cursor} <- whole_number(params, "before", nil),
         {:ok, tip1} <- tip_before(),
         before = if(cursor && cursor < tip1, do: cursor, else: tip1),
         limit = min(limit, @txs_max),
         {:ok, rows, next_before} <-
           shared("v1-txs:#{addr}:#{before}:#{limit}", fn -> history(addr, before, limit) end) do
      # Final rows are not enough: while a block under the cursor can still
      # be replaced, its replacement can bring this address a transaction.
      settled =
        before < tip1 and Headers.final?(before - 1) and day_cacheable?(:cursor, rows)

      conn
      |> cache(settled)
      |> json(%{address: addr, txs: Enum.map(rows, &history_row/1), next_before: next_before})
    else
      error -> error(conn, address_error(error))
    end
  end

  # GET /api/v1/address/:addr/utxos. As on the page, an address with more
  # than 1,000 transactions gets no list: zebra would send all of it.
  def address_utxos(conn, %{"addr" => addr}) do
    with :ok <- transparent(addr),
         {:ok, tip1} <- tip_before(),
         {:ok, utxos} <-
           shared("v1-utxos:#{addr}", fn -> AddressController.unspent(addr, tip1) end) do
      conn
      |> CacheControl.recent()
      |> json(Map.put(utxos_json(utxos, tip1 - 1), :address, addr))
    else
      error -> error(conn, address_error(error))
    end
  end

  # GET /api/v1/tx/:txid: the transaction page's data, cached as the page is.
  def tx(conn, %{"txid" => txid}) do
    case TransactionController.load(String.downcase(txid)) do
      {:ok, tx, fee, reward} ->
        unit = TransactionView.unit(conn.assigns[:zcash_network])

        conn
        |> TransactionController.cache(tx, fee)
        |> json(tx_json(tx, fee, reward, unit))

      reason ->
        error(conn, reason)
    end
  end

  # GET /api/v1/block/:hash_or_height. Only a hash or a height reaches the
  # node: zebra reads a negative height from the tip, which would name
  # another block at every block.
  def block(conn, %{"hash_or_height" => id}) do
    with true <- SearchController.classify(id) in [:height, :hash] || :invalid_block,
         {:ok, %{"tx" => [_ | _], "height" => height} = block} <-
           Zcashex.getblock(String.downcase(id), 1) do
      # Reward.at asks for the block, which is here already.
      reward =
        Reward.at(height, fn
          :getblock, [_height, 1] -> {:ok, block}
          method, args -> apply(Zcashex, method, args)
        end)

      # Kept for a day only when whole: a reward the node failed to give
      # may come on the next request.
      whole = reward != nil or height < Reward.first_halving()

      conn
      |> cache(CacheControl.final?(block["confirmations"]) and whole)
      |> json(block_detail(block, reward))
    else
      :invalid_block ->
        error(conn, :invalid_block)

      {:error, reason} ->
        if BlockController.missing?(reason),
          do: error(conn, :not_found, "No block with that hash or height."),
          else: error(conn, :unavailable)

      _no_block ->
        error(conn, :unavailable)
    end
  end

  # GET /api/v1/mempool: the mempool warmer's entries, as the Mempool page
  # lists them. No node call.
  def mempool(conn, _params) do
    case Cache.fetch("raw_mempool") do
      {:ok, txs} when is_list(txs) ->
        rows = MempoolLive.rows(txs)

        conn
        |> put_resp_header("cache-control", "public, max-age=5")
        |> json(%{
          count: length(rows),
          bytes: rows |> Enum.map(& &1["size"]) |> Enum.sum(),
          txs: Enum.map(rows, &mempool_row/1)
        })

      _cold ->
        error(conn, :unavailable)
    end
  end

  # GET /api/v1/pools: the Pools page's supply table, from the cached
  # getblockchaininfo. The node's own list: `Home.privacy/1` leaves out a
  # pool that is empty and unmonitored and keeps one zebra adds. No node call.
  def pools(conn, _params) do
    with %{"blocks" => tip} = metrics when is_integer(tip) <- Cache.get("metrics"),
         %{} = privacy <- Home.privacy(metrics) do
      nu8 = Upgrades.nu8(metrics)

      conn
      |> CacheControl.recent()
      |> json(%{
        height: tip,
        supply_zat: privacy.supply,
        shielded_zat: privacy.shielded,
        removed_zat: privacy.removed,
        pools:
          for {id, zat} <- privacy.pools do
            note =
              case Components.pool_status(id, nu8) do
                {tag, _class} -> tag
                nil -> nil
              end

            %{id: id, name: Components.pool_name(id), value_zat: zat, note: note}
          end
      })
    else
      _cold -> error(conn, :unavailable)
    end
  end

  # GET /api/v1/upgrades: the Upgrades page's rows. The activation times are
  # kept once read, so a warm cache asks the node nothing.
  def upgrades(conn, _params) do
    case PageController.upgrade_rows() do
      {rows, {tip, _tip_time}} ->
        conn
        |> CacheControl.recent()
        |> json(%{
          height: tip,
          upgrades:
            for row <- rows do
              %{
                name: row.name,
                height: row.height,
                status: row.status,
                # the activation block's time; for a scheduled upgrade, when
                # its block is due at 25 s per block
                time: if(row.status == :active, do: row.time),
                estimated_time: if(row.status == :scheduled, do: row.time)
              }
            end
        })

      nil ->
        error(conn, :unavailable)
    end
  end

  # Any other GET under /api/v1.
  def not_found(conn, _params), do: error(conn, :not_found, "No such endpoint.")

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

  # The API's histories take the address page's slots: uncounted, any number
  # could run at once, each allowed the memory a request may hold.
  defp history(addr, before, limit) do
    if AddressController.busy?(), do: {:error, :busy}, else: History.page(addr, before, limit)
  end

  defp esplora_page(conn, addr, before, page) do
    case shared("esplora:#{addr}:#{before}", fn -> history(addr, before, @esplora_page) end) do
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
        Enum.all?(
          rows,
          &(CacheControl.final?(&1["confirmations"]) and is_integer(&1["delta_zat"]))
        )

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
    fun = ZcashExplorer.SlowLog.carry(fun)

    case Cachex.fetch(:app_cache, key, fn ->
           case capped(fun) do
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

  # Cachex runs a fallback in a process no request's heap cap reaches: on
  # Dec 22 a testnet address CSV grew there to 4 GB. The work runs in a
  # capped child instead; killed, it is an error like a node failure. Not the
  # fallback's own process: Cachex 3.4 would never answer its callers.
  defp capped(fun) do
    {parent, tag} = {self(), make_ref()}

    {_pid, ref} =
      spawn_monitor(fn ->
        ZcashExplorerWeb.Plugs.Shed.cap()

        result =
          try do
            fun.()
          rescue
            error -> {:error, Exception.message(error)}
          end

        send(parent, {tag, result})
      end)

    receive do
      {^tag, result} ->
        Process.demonitor(ref, [:flush])
        result

      {:DOWN, ^ref, :process, _pid, _killed} ->
        {:error, :too_big}
    end
  end

  defp history_row(tx) do
    %{
      txid: tx["txid"],
      height: TransactionView.mined_height(tx),
      time: tx["blocktime"] || tx["time"],
      status: status(TransactionView.status(tx)),
      kind: kind(Kind.of(tx)),
      delta_zat: tx["delta_zat"],
      fee_zat: tx["fee_zat"]
    }
  end

  defp utxos_json(nil, _tip) do
    %{
      utxos: nil,
      count: nil,
      total_zat: nil,
      reason: "over_1000_transactions",
      message:
        "This address has more than 1,000 transactions; its unspent outputs are not listed."
    }
  end

  defp utxos_json(%{count: count, total: total, rows: rows}, tip) do
    %{
      count: count,
      total_zat: total,
      utxos:
        for %{"height" => height} = utxo <- rows do
          %{
            txid: utxo["txid"],
            vout: utxo["outputIndex"],
            value_zat: utxo["satoshis"],
            height: height,
            status: if(CacheControl.final?(tip - height + 1), do: "final", else: "confirmed"),
            # a coinbase output younger than 100 blocks: the height it can be spent from
            spendable_at: utxo["spendable_at"]
          }
        end
    }
  end

  defp tx_json(tx, fee, reward, unit) do
    kind = Kind.of(tx)
    height = TransactionView.mined_height(tx)

    %{
      txid: tx["txid"],
      summary: Summary.text(tx, reward, unit: unit),
      kind: kind(kind),
      pools: Kind.pools(tx),
      height: height,
      block_hash: height && tx["blockhash"],
      time: height && (tx["blocktime"] || tx["time"]),
      status: status(TransactionView.status(tx)),
      fee_zat: fee,
      size: tx["size"],
      transparent_in:
        for %{"txid" => txid} = vin <- Kind.inputs(tx) do
          %{txid: txid, vout: vin["vout"], address: vin["address"], value_zat: vin["valueSat"]}
        end,
      transparent_out:
        for out <- Kind.outputs(tx) do
          %{n: out["n"], address: address(out), value_zat: out["valueZat"]}
        end,
      hidden_by_design: hidden(kind)
    }
  end

  # The page marks a hidden sender or recipient on its pool's row and names
  # the rest in its Hidden by design panel (`TransactionView.hidden/1`).
  defp hidden(kind) do
    who =
      case kind do
        kind when kind in [:fully, :migration] -> ~w(sender recipient)
        :shielding -> ~w(recipient)
        :deshielding -> ~w(sender)
        _coinbase_mixed_or_transparent -> []
      end

    who ++
      for label <- TransactionView.hidden(kind),
          do: label |> String.downcase() |> String.replace(" ", "_")
  end

  defp block_detail(block, reward) do
    %{
      height: TransactionView.mined_height(block),
      hash: block["hash"],
      status: status(BlockView.status(block)),
      time: block["time"],
      size: block["size"],
      tx_count: length(block["tx"]),
      version: block["version"],
      merkle_root: block["merkleroot"],
      bits: block["bits"],
      nonce: block["nonce"],
      difficulty: block["difficulty"],
      previous_block_hash: block["previousblockhash"],
      reward: reward && reward_json(reward),
      txids: block["tx"]
    }
  end

  defp reward_json(reward) do
    %{
      subsidy_zat: reward.subsidy,
      fees_zat: reward.fees,
      miner_fees_zat: reward.miner_fees,
      removed_zat: reward.removed,
      recipients:
        for row <- reward.rows do
          %{to: row.to, name: row.name, value_zat: row.zat, address: row[:address]}
        end
    }
  end

  defp mempool_row(tx) do
    %{
      txid: tx["txid"],
      kind: kind(tx["kind"]),
      summary: if(is_list(tx["summary"]), do: Summary.plain(tx["summary"])),
      size: tx["size"],
      fee_zat: MempoolLive.fee_zat(tx),
      time: get_in(tx, ["info", "time"]),
      expiry_height: tx["expiry"]
    }
  end

  defp status({:confirmed, _n, _final_at, _wait}), do: "confirmed"
  defp status(word), do: Atom.to_string(word)

  # The seven kinds by the names the docs give them.
  defp kind(nil), do: nil
  defp kind(:fully), do: "fully_shielded"
  defp kind(:migration), do: "pool_migration"
  defp kind(kind), do: Atom.to_string(kind)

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
      :unified -> if AddressController.lookup?(addr), do: :ok, else: :shielded_address
      :shielded -> :shielded_address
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

  # zebra's words for an address it rejects (a bad checksum) are the
  # caller's mistake; any other failure is the node's.
  defp address_error({:error, _reason} = error),
    do: if(AddressController.node_failed?(error), do: :unavailable, else: :invalid_address)

  defp address_error(reason), do: reason

  # A query parameter that must be a whole number above 0, when given.
  defp whole_number(params, name, default) do
    case params[name] do
      nil -> {:ok, default}
      value -> if(n = positive(value), do: {:ok, n}, else: :invalid_parameter)
    end
  end

  defp positive(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  # nil, or a list or map (?before[]=1)
  defp positive(_not_text), do: nil

  defp cache(conn, true), do: put_resp_header(conn, "cache-control", "public, max-age=86400")
  defp cache(conn, false), do: CacheControl.recent(conn)

  @errors %{
    shielded_address: {400, "Shielded and unified addresses have no public history, by design."},
    invalid_address: {400, "Not a transparent address."},
    invalid_txid: {400, "Not a transaction id: 64 hexadecimal characters."},
    invalid_block: {400, "Not a block hash or a height."},
    invalid_parameter: {400, "before and limit are whole numbers above 0."},
    not_found: {404, "No transaction with that id."},
    unavailable: {503, "The node is not answering; try again shortly."}
  }

  defp error(conn, reason, message \\ nil) do
    reason = if Map.has_key?(@errors, reason), do: reason, else: :not_found
    {status, default} = @errors[reason]

    conn
    |> CacheControl.no_store()
    |> put_status(status)
    |> json(%{error: reason, message: message || default})
  end
end
