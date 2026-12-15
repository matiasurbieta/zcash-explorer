defmodule ZcashExplorerWeb.SearchController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorerWeb.CacheControl

  # The input is classified by its shape before anything reaches the node.
  # This used to send every query, keys included, to getblock (verbosity 0
  # returns a whole raw block), getrawtransaction, validateaddress and
  # z_validateaddress, and wait up to 5 s for them.
  def search(conn, params) do
    q = String.trim(params["q"] || params["qs"] || "")

    case classify(q) do
      :height -> redirect(conn, to: "/blocks/#{q}")
      :hash -> redirect(conn, to: hash_path(String.downcase(q)))
      :transparent -> redirect(conn, to: "/address/#{q}")
      :shielded -> redirect(conn, to: "/address/#{q}")
      :unified -> redirect(conn, to: "/ua/#{q}")
      {:key, kind} -> refuse(conn, 422, "key_refused.html", kind: kind)
      :unknown -> refuse(conn, 404, "invalid_input.html", [])
    end
  end

  @doc """
  What a search string is, from its shape alone. Keys come first: a key must
  never be mistaken for an address and looked up.
  """
  def classify(q) do
    cond do
      q =~ ~r/^(zxviews|zxviewtestsapling|zivks|zivktestsapling|uview|uivk|ZiVK|ZiVt)/ ->
        {:key, :viewing}

      q =~ ~r/^(secret-extended-key-|SK[1-9A-HJ-NP-Za-km-z]{50,}|ST[1-9A-HJ-NP-Za-km-z]{50,})/ ->
        {:key, :spending}

      # A WIF private key: 51 or 52 base58 characters starting 5, K or L
      # (mainnet) or 9 or c (testnet). No address or hash has that shape.
      q =~ ~r/^[5KL9c][1-9A-HJ-NP-Za-km-z]{50,51}$/ ->
        {:key, :spending}

      q =~ ~r/^\d{1,10}$/ ->
        :height

      q =~ ~r/^[0-9a-fA-F]{64}$/ ->
        :hash

      q =~ ~r/^(t1|t3|tm|t2)[1-9A-HJ-NP-Za-km-z]{33}$/ or
          q =~ ~r/^(tex1|textest1)[02-9ac-hj-np-z]+$/ ->
        :transparent

      q =~ ~r/^(zs1|ztestsapling1)[02-9ac-hj-np-z]+$/ or q =~ ~r/^z[ct][1-9A-HJ-NP-Za-km-z]{93}$/ ->
        :shielded

      q =~ ~r/^(u1|utest1)[02-9ac-hj-np-z]+$/ ->
        :unified

      true ->
        :unknown
    end
  end

  # A 64-hex string is a block hash or a txid; one small header lookup tells
  # them apart. Anything else goes to the transaction page, which says so
  # when the node does not know the txid either.
  defp hash_path(hash) do
    case Zcashex.getblockheader(hash) do
      {:ok, %{"hash" => _}} -> "/blocks/#{hash}"
      _ -> "/transactions/#{hash}"
    end
  end

  defp refuse(conn, status, template, assigns) do
    conn
    |> CacheControl.no_store()
    |> put_status(status)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render(template, assigns)
  end
end
