defmodule ZcashExplorerWeb.TransactionController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Transactions.{Fee, Prevouts}
  alias ZcashExplorerWeb.CacheControl

  # The transaction itself is not cached: its block placement (blockhash,
  # height, confirmations) changes until it is past zebra's reorg window, and
  # almost every txid is looked up only once a day, so a cache would not pay.
  def get_transaction(conn, %{"txid" => txid}) do
    case Zcashex.getrawtransaction(txid, 1) do
      {:ok, tx} ->
        tx = Prevouts.enrich(tx)
        tx_data = Zcashex.Transaction.from_map(tx)

        conn
        |> CacheControl.for_confirmations(tx_data.confirmations)
        |> render("tx.html",
          tx: tx_data,
          fee: Fee.zat(tx),
          page_title: "Zcash Transaction #{txid}"
        )

      {:error, _reason} ->
        conn
        |> CacheControl.no_store()
        |> put_status(:not_found)
        |> render("not_found.html", txid: txid, page_title: "Transaction Not Found")
    end
  end

  # Bots poll this for transactions they have just broadcast, before this node
  # has seen them, so a miss is a routine 404 and not a 500.
  def get_raw_transaction(conn, %{"txid" => txid}) do
    {conn, status, body} =
      case Zcashex.getrawtransaction(txid, 1) do
        {:ok, tx} -> {CacheControl.for_confirmations(conn, tx["confirmations"]), 200, tx}
        {:error, reason} -> {CacheControl.no_store(conn), 404, %{error: reason, txid: txid}}
      end

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body, pretty: true))
  end
end
