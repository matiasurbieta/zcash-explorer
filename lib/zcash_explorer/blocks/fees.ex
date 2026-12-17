defmodule ZcashExplorer.Blocks.Fees do
  @moduledoc """
  Each transaction's fee in a block, for the tile map's hover cards and the
  table. The block's total is not their sum: `Blocks.Reward` takes it from the
  coinbase identity, which needs no input fetched (block_fees_test checks the
  two agree).
  """
  alias ZcashExplorer.Transactions.{Fee, Prevouts}

  # ponytail: a block whose transparent inputs spend outputs of more than 25
  # transactions shows those fees as "Not available" instead of making 26+
  # getrawtransaction calls for one page view. Each tx page still has its
  # exact fee; raise the cap if busy blocks need them here.
  @max_funding 25

  @doc """
  The fees of `txs` (getblock(h, 2)'s, in block order) in zats, in the same
  order: nil for the coinbase and for a fee that is not available. A
  transaction without transparent inputs needs only its own value balances.
  One with transparent inputs needs each spent output's value, fetched through
  `Prevouts` only when the whole block spends outputs of at most 25
  transactions. `enrich` is `Prevouts.enrich/1`; tests pass a stub.
  """
  def per_tx(txs, enrich \\ &Prevouts.enrich/1) do
    if capped?(txs) do
      for tx <- txs, do: if(Enum.any?(spends(tx), & &1["txid"]), do: nil, else: Fee.zat(tx))
    else
      # Every input of the block in one call, so its fetches run 8 at a time.
      vin = enrich.(%{"vin" => Enum.flat_map(txs, &spends/1)})["vin"]

      {fees, []} =
        Enum.map_reduce(txs, vin, fn tx, vin ->
          {own, rest} = Enum.split(vin, length(spends(tx)))
          {if(own == [], do: Fee.zat(tx), else: Fee.zat(Map.put(tx, "vin", own))), rest}
        end)

      fees
    end
  end

  @doc "Whether `txs` spend outputs of more than 25 transactions, so `per_tx/2` fetches none."
  def capped?(txs) do
    funding = for tx <- txs, %{"txid" => txid} <- spends(tx), uniq: true, do: txid
    length(funding) > @max_funding
  end

  # The inputs whose values the fee needs: none for a v7 transaction (NU8),
  # which states its fee.
  defp spends(tx), do: if(Fee.stated(tx), do: [], else: tx["vin"] || [])
end
