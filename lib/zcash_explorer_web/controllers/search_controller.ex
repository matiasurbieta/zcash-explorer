defmodule ZcashExplorerWeb.SearchController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorerWeb.CacheControl

  # The input is classified by its shape before anything reaches the node.
  # This used to send every query, keys included, to getblock (verbosity 0
  # returns a whole raw block), getrawtransaction, validateaddress and
  # z_validateaddress, and wait up to 5 s for them.
  def search(conn, params) do
    q = lower_bech32(String.trim(params["q"] || params["qs"] || ""))

    case classify(q) do
      :height ->
        redirect(conn, to: "/blocks/#{q}")

      :hash ->
        redirect(conn, to: hash_path(String.downcase(q)))

      :transparent ->
        redirect(conn, to: "/address/#{q}")

      :shielded ->
        redirect(conn, to: "/address/#{q}")

      :unified ->
        redirect(conn, to: "/ua/#{q}")

      {:key, _kind} ->
        refuse_key(conn, q)

      :unknown ->
        refuse(conn, 404, "invalid_input.html",
          q: q,
          page_title: "Not recognized · Zcash Explorer"
        )
    end
  end

  # A QR code carries a bech32 address in capitals (its alphanumeric mode is
  # smaller); bech32 is one case throughout, so capitals read as lower case.
  # A base58 address or a key is never all capitals behind these prefixes.
  defp lower_bech32(q) do
    if q == String.upcase(q) and
         q =~ ~r/^(ZS|ZTESTSAPLING|U|UTEST|TU|TUTEST|ZU|ZUTEST|TEX|TEXTEST)1[0-9A-Z]+$/,
       do: String.downcase(q),
       else: q
  end

  # The search dialog reads what is typed with a copy of lower_bech32/1, key/1
  # and shape/1 in priv/static/js/app.js (between its "classify" marks):
  # change both together. search_dialog_test.exs compares the patterns and
  # test/fixtures/search_samples.json is run through both.

  @doc """
  What a search string is, from its shape alone. Keys come first: a key must
  never be mistaken for an address and looked up.
  """
  def classify(q) do
    case key(q) do
      {kind, _prefix, _name} -> {:key, kind}
      nil -> shape(q)
    end
  end

  @doc """
  The key `q` looks like, as `{kind, prefix, name}`, or nil. Each pattern
  matches only the prefix (the rest is a lookahead): the refusal names that,
  never the key. Each word of `q` is tried, so a key in quotes or after a
  label is still one; an address, a hash or a height is one word, read as
  before. Bech32 keys come in either case: a QR code carries capitals.
  """
  def key(q) do
    q
    |> String.split(~r/[^0-9A-Za-z-]+/, trim: true)
    |> Enum.find_value(fn word ->
      Enum.find_value(
        [
          {~r/^(zxviews|zxviewtestsapling)/i, :viewing, "Sapling viewing key"},
          {~r/^(zivks|zivktestsapling)/i, :viewing, "Sapling incoming viewing key"},
          {~r/^uview/i, :viewing, "unified viewing key"},
          {~r/^uivk/i, :viewing, "unified incoming viewing key"},
          # ZIP 316 Revision 2's, which replace uview and uivk.
          {~r/^(uvftest|uvf)(?=1)/i, :viewing, "unified full viewing key"},
          {~r/^(uvitest|uvi)(?=1)/i, :viewing, "unified incoming viewing key"},
          {~r/^(ZiVK|ZiVt)/, :viewing, "Sprout viewing key"},
          {~r/^secret-extended-key-/i, :spending, "Sapling spending key"},
          {~r/^S[KT](?=[1-9A-HJ-NP-Za-km-z]{50,})/, :spending, "Sprout spending key"},
          # A WIF private key: 51 or 52 base58 characters starting 5, K or L
          # (mainnet) or 9 or c (testnet). No address or hash has that shape.
          {~r/^[5KL9c](?=[1-9A-HJ-NP-Za-km-z]{50,51}$)/, :spending, "transparent private key"}
        ],
        fn {pattern, kind, name} ->
          with [prefix | _] <- Regex.run(pattern, word), do: {kind, prefix, name}
        end
      )
    end)
  end

  defp shape(q) do
    cond do
      q =~ ~r/^\d{1,10}$/ ->
        :height

      q =~ ~r/^[0-9a-fA-F]{64}$/ ->
        :hash

      q =~ ~r/^(t1|t3|tm|t2)[1-9A-HJ-NP-Za-km-z]{33}$/ or
          q =~ ~r/^(tex1|textest1)[02-9ac-hj-np-z]+$/ ->
        :transparent

      q =~ ~r/^(zs1|ztestsapling1)[02-9ac-hj-np-z]+$/ or q =~ ~r/^z[ct][1-9A-HJ-NP-Za-km-z]{93}$/ ->
        :shielded

      # Revision 2 (ZIP 316) adds tu (transparent receivers allowed, the
      # post-quantum one among them) and zu (shielded only).
      q =~ ~r/^(u1|utest1|tu1|tutest1|zu1|zutest1)[02-9ac-hj-np-z]+$/ ->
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

  @doc """
  The 422 refusal for `q`, which `key/1` matched: no node call, not cached,
  and a title that never repeats the input. Also used for a key typed into an
  /address or /ua URL.
  """
  def refuse_key(conn, q) do
    {kind, prefix, name} = key(q)

    refuse(conn, 422, "key_refused.html",
      kind: kind,
      prefix: prefix,
      name: name,
      page_title: "Search · Zcash Explorer"
    )
  end

  defp refuse(conn, status, template, assigns) do
    conn
    |> CacheControl.no_store()
    |> put_status(status)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render(template, assigns)
  end
end
