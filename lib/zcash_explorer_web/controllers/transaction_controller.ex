defmodule ZcashExplorerWeb.TransactionController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Transactions.{Fee, Kind, Prevouts, Summary}
  alias ZcashExplorerWeb.{CacheControl, SearchController, TransactionView}

  # The transaction itself is not cached: its block placement (blockhash,
  # height, confirmations) changes until it is past zebra's reorg window, and
  # almost every txid is looked up only once a day, so a cache would not pay.
  # Only a txid's shape reaches the node.
  def get_transaction(conn, %{"txid" => txid}) do
    case load(txid) do
      {:ok, tx, fee, reward} ->
        unit = TransactionView.unit(conn.assigns[:zcash_network])

        conn
        |> cache(tx, fee)
        |> render("tx.html",
          page_title: "Transaction #{tx["txid"]} · Zcash Explorer",
          description: Summary.text(tx, reward, unit: unit),
          tx: tx,
          fee: fee,
          reward: reward
        )

      :unavailable ->
        unavailable(conn, String.downcase(txid))

      _missing_or_not_a_txid ->
        not_found(conn, txid)
    end
  end

  @doc """
  What the page and `/api/v1/tx/:txid` show: `{:ok, tx, fee, reward}` (the
  transaction with its inputs resolved, `Fee.zat/1` and, for a coinbase, its
  block's `Reward.at/1`), or `:invalid_txid`, `:not_found` or `:unavailable`.
  """
  def load(txid) do
    with :hash <- SearchController.classify(txid),
         {:ok, %{"txid" => _} = tx} <- Zcashex.getrawtransaction(txid, 1) do
      tx = Prevouts.enrich(tx)
      {:ok, tx, Fee.zat(tx), reward(tx)}
    else
      # A node that is down or restarting is not a transaction that doesn't exist.
      {:error, reason} -> if missing?(reason), do: :not_found, else: :unavailable
      {:ok, _not_a_transaction} -> :not_found
      _not_a_txid -> :invalid_txid
    end
  end

  # Bots poll this for transactions they have just broadcast, before this node
  # has seen them, so a miss is a routine 404 and not a 500.
  # As on the page, only a txid's shape reaches the node, and nothing else is
  # echoed back.
  def get_raw_transaction(conn, %{"txid" => txid}) do
    {conn, status, body} =
      with :hash <- SearchController.classify(txid),
           {:ok, tx} <- Zcashex.getrawtransaction(txid, 1) do
        {CacheControl.for_confirmations(conn, tx["confirmations"]), 200, tx}
      else
        {:error, reason} ->
          {CacheControl.no_store(conn), if(missing?(reason), do: 404, else: 503),
           %{error: reason, txid: txid}}

        _not_a_txid ->
          {CacheControl.no_store(conn), 404, %{error: "Not a transaction id"}}
      end

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body, pretty: true))
  end

  # zebra's answers for a txid it has neither in the best chain nor in the
  # mempool (RPC error -5, whose code Zcashex drops): "No such mempool or main
  # chain transaction", and since 8.0 "Transaction not found in mempool or best
  # chain". Anything else (a refused connection, a timeout, a node still
  # starting) says nothing about the transaction.
  defp missing?(reason),
    do: is_binary(reason) and reason =~ ~r/^No such mempool|not found in mempool/i

  # A final page is cached for a day, so it must be whole: an input the node
  # could not resolve leaves its sender and amount unknown (and, before v7,
  # the fee), and the next request may resolve it.
  @doc false
  def cache(conn, tx, fee) do
    n = tx["confirmations"]
    whole = fee && Enum.all?(Kind.inputs(tx), &is_integer(&1["valueSat"]))

    if CacheControl.final?(n) and Kind.of(tx) != :coinbase and !whole,
      do: CacheControl.recent(conn),
      else: CacheControl.for_confirmations(conn, n)
  end

  defp not_found(conn, txid) do
    conn
    |> CacheControl.no_store()
    |> put_status(:not_found)
    |> render("not_found.html",
      page_title: "Transaction not found · Zcash Explorer",
      # Only an id with a txid's shape is printed back: never a pasted key.
      searched: if(SearchController.classify(txid) == :hash, do: String.downcase(txid))
    )
  end

  defp unavailable(conn, txid) do
    conn
    |> CacheControl.no_store()
    |> put_status(:service_unavailable)
    |> render("unavailable.html",
      page_title: "Transaction not available · Zcash Explorer",
      searched: txid
    )
  end

  # A coinbase's lead names who got the reward. A block off the best chain
  # (height -1) has none to look up.
  defp reward(%{"height" => height} = tx) when is_integer(height) and height > 0,
    do: if(Kind.of(tx) == :coinbase, do: Reward.at(height))

  defp reward(_tx), do: nil
end
