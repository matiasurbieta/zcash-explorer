defmodule ZcashExplorerWeb.CacheControl do
  @moduledoc """
  Cache-Control for responses that nginx and Cloudflare may cache.

  Block and transaction data is only final past zebra's reorg window
  (MAX_BLOCK_REORG_HEIGHT = 99): until then a reorg can move a transaction to
  another block, back to the mempool, or drop it. So only data with at least
  100 confirmations is cached for a day; newer data for 15s, the mempool for 5s.
  A miss is never cached: about a quarter of the txids looked up and not found
  are mined minutes later.
  """
  import Plug.Conn

  @final_confirmations 100

  @doc "Past the reorg window: the page is cached for a day and must read the same all day."
  def final?(n), do: is_integer(n) and n >= @final_confirmations

  def for_confirmations(conn, n) when is_integer(n) and n >= @final_confirmations,
    do: put(conn, "public, max-age=86400")

  def for_confirmations(conn, n) when is_integer(n), do: put(conn, "public, max-age=15")

  # zebra leaves confirmations out for a mempool transaction.
  def for_confirmations(conn, _unconfirmed), do: put(conn, "public, max-age=5")

  @doc "Data the warmers refresh every 15s."
  def recent(conn), do: put(conn, "public, max-age=15")

  def no_store(conn), do: put(conn, "no-store")

  defp put(conn, value), do: put_resp_header(conn, "cache-control", value)
end
