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
    with :hash <- SearchController.classify(txid),
         {:ok, %{"txid" => _} = tx} <- Zcashex.getrawtransaction(txid, 1) do
      tx = Prevouts.enrich(tx)
      fee = Fee.zat(tx)
      reward = reward(tx)
      unit = TransactionView.unit(conn.assigns[:zcash_network])

      conn
      |> cache(tx, fee)
      |> render("tx.html",
        v21: true,
        page_title: "Transaction #{tx["txid"]} · Zcash Explorer",
        description: Summary.text(tx, reward, unit: unit),
        tx: tx,
        fee: fee,
        reward: reward
      )
    else
      # A node that is down or restarting is not a transaction that doesn't exist.
      {:error, reason} ->
        if missing?(reason),
          do: not_found(conn, txid),
          else: unavailable(conn, String.downcase(txid))

      _not_a_txid ->
        not_found(conn, txid)
    end
  end

  # Bots poll this for transactions they have just broadcast, before this node
  # has seen them, so a miss is a routine 404 and not a 500.
  def get_raw_transaction(conn, %{"txid" => txid}) do
    {conn, status, body} =
      case Zcashex.getrawtransaction(txid, 1) do
        {:ok, tx} ->
          {CacheControl.for_confirmations(conn, tx["confirmations"]), 200, tx}

        {:error, reason} ->
          {CacheControl.no_store(conn), if(missing?(reason), do: 404, else: 503),
           %{error: reason, txid: txid}}
      end

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body, pretty: true))
  end

  # zebra's answer for a txid it has neither in the best chain nor in the
  # mempool (RPC error -5). Anything else (a refused connection, a timeout, a
  # node still starting) says nothing about the transaction.
  defp missing?(reason), do: is_binary(reason) and String.starts_with?(reason, "No such mempool")

  # A final page is cached for a day, so it must be whole: an input the node
  # could not resolve leaves the fee and the sender unknown, and the next
  # request may resolve it.
  defp cache(conn, tx, fee) do
    n = tx["confirmations"]

    if CacheControl.final?(n) and Kind.of(tx) != :coinbase and is_nil(fee),
      do: CacheControl.recent(conn),
      else: CacheControl.for_confirmations(conn, n)
  end

  defp not_found(conn, txid) do
    conn
    |> CacheControl.no_store()
    |> put_status(:not_found)
    |> render("not_found.html",
      v21: true,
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
      v21: true,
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
