defmodule ZcashExplorer.Blocks.Reward do
  @moduledoc """
  Who received a block's reward: zebra's getblocksubsidy split (miner, funding
  streams, lockboxes) and the block's fees.

  The fees come from the coinbase identity, so no input is fetched. The
  coinbase pays out the subsidy (Lockbox aside) and the miner's share of the
  fees; the block's circulating pools (getblock's valuePools, Lockbox aside)
  grew by that subsidy minus the fees ZIP 235 burned. What the coinbase paid
  out minus that growth is the fees: 121,900 zats on #3,674,502.
  """
  alias ZcashExplorer.Transactions.{Fee, Kind}

  # zebra can reorg the last 99 blocks (MAX_BLOCK_REORG_HEIGHT): a block with
  # 100 confirmations is final, and so is its reward.
  @final 100
  # Mainnet NU7. From here ZIP 235 pays the miner 40% of the fees and removes
  # the other 60% from supply. Other networks activate NU7 at heights of their
  # own, which this module doesn't know, so there it reports no split.
  @nu7 3_543_405
  # Below it zebra's getblocksubsidy errors (the founders' reward).
  @first_halving 1_046_400

  def nu7, do: @nu7
  def first_halving, do: @first_halving

  @doc """
  The reward of block `height`, or nil when the node can't answer. zebra's
  getblocksubsidy errors below the first halving (#1,046,400, the founders'
  reward), so those blocks have none.

      %{rows: [%{to: :miner | :stream | :lockbox | :founders, name, zat}],
        subsidy: zat, coinbase: zat, fees: zat | nil, miner_fees: zat,
        removed: zat | nil, adds_up: boolean | nil}

  `rows` are `split/1`'s.
  `coinbase` is what the coinbase paid out; `fees` is nil when getblock lists
  no valuePools; `removed` (ZIP 235) is nil below NU7 and off mainnet.
  `adds_up` says whether the coinbase paid exactly the miner's subsidy, the
  streams, the founders' reward and the miner's due share of the fees (the
  Lockbox is never an output); nil when the fees or that share are unknown
  (off mainnet). Kept with no expiry
  once the block is final. `rpc` is called as `rpc.(:getblock, [height, 1])`;
  tests pass a fake.
  """
  def at(height, rpc \\ &apply(Zcashex, &1, &2)) do
    key = "reward:#{height}"

    case Cachex.fetch(:app_cache, key, ZcashExplorer.SlowLog.carry(fn -> fetch(height, rpc) end)) do
      # Without this the entry would take the cache-wide one-hour expiry.
      {:commit, reward} ->
        Cachex.persist(:app_cache, key)
        reward

      # :app_cache not started yet (or gone): no reward rather than a crash.
      {:error, _reason} ->
        nil

      {_ok_or_ignore, reward} ->
        reward
    end
  end

  @doc """
  Whether ZIP 235 splits the fees at `height` (nil: a transaction not mined
  yet). Only on mainnet, whose NU7 height is known; elsewhere false.
  """
  def zip235?(height), do: mainnet?() and (is_nil(height) or height >= @nu7)

  defp mainnet?, do: Application.get_env(:zcash_explorer, Zcashex)[:zcash_network] == "mainnet"

  @doc "What coinbase transaction `tx` paid out: its outputs plus any shielded ones."
  def coinbase(tx) do
    Enum.sum(for out <- Kind.outputs(tx), do: out["valueZat"]) +
      Enum.sum(for pool <- Kind.pools(tx), do: max(Kind.change(tx, pool), 0))
  end

  defp fetch(height, rpc) do
    with {:ok, %{} = subsidy} <- rpc.(:getblocksubsidy, [height]),
         {:ok, %{"tx" => [txid | _]} = block} <- rpc.(:getblock, [height, 1]),
         {:ok, %{} = tx} <- rpc.(:getrawtransaction, [txid, 1]) do
      final = is_integer(block["confirmations"]) and block["confirmations"] >= @final
      {if(final, do: :commit, else: :ignore), build(height, subsidy, block, tx)}
    else
      _error -> {:ignore, nil}
    end
  end

  @doc """
  getblocksubsidy's answer as `{total, rows}` in zats: the miner, each
  funding stream (with its `address`), the founders' reward when there is one,
  then each lockbox (with its valuePools id, `pool`). A stream or lockbox
  row also has the `zip` that fixes its share, when zebra names it. Home's
  "New coins per block" reads it at the tip.
  """
  def split(subsidy) do
    streams =
      for s <- subsidy["fundingstreams"] || [],
          do: %{
            to: :stream,
            name: name(s),
            zat: s["valueZat"],
            address: s["address"],
            zip: zip(s)
          }

    # From NU8 (#3,685,000) the ZCG stream ends and a second lockbox, ZIP
    # 1018's, takes its share; zebra 8.0 lists its pool as "fdldf".
    lockbox =
      for s <- subsidy["lockboxstreams"] || [] do
        name = name(s)
        pool = if name == "Future Dev and Legal Defense Fund", do: "fdldf", else: "lockbox"
        %{to: :lockbox, name: name, zat: s["valueZat"], pool: pool, zip: zip(s)}
      end

    # zebra answers 0 here (it errors on founders' reward heights instead).
    founders =
      if zat(subsidy["founders"]) > 0,
        do: [%{to: :founders, name: "Founders' reward", zat: zat(subsidy["founders"])}],
        else: []

    miner = %{to: :miner, name: "Miner", zat: zat(subsidy["miner"])}
    {zat(subsidy["totalblocksubsidy"]), [miner | streams] ++ founders ++ lockbox}
  end

  defp build(height, subsidy, block, tx) do
    {total, rows} = split(subsidy)
    paid = coinbase(tx)

    # Fees to the miner: what the coinbase paid out beyond the subsidy it owed
    # (the Lockbox is never an output).
    miner_fees = paid - Enum.sum(for row <- rows, row.to != :lockbox, do: row.zat)
    # A v7 coinbase (NU8) states the block's fees, so a ZIP 233 burn, which
    # shrinks the pools too, is never read as fees; older blocks use the identity.
    fees = Fee.stated(tx) || fees(block, paid)

    %{
      rows: rows,
      subsidy: total,
      coinbase: paid,
      fees: fees,
      miner_fees: miner_fees,
      removed: if(zip235?(height) and is_integer(fees), do: fees - miner_fees),
      adds_up: if(mainnet?() and is_integer(fees), do: miner_fees == due(fees, height))
    }
  end

  # The miner's share of the fees: all of them before NU7; from it what is
  # left once ZIP 235 removes 60% (rounded down).
  defp due(fees, height), do: if(zip235?(height), do: fees - div(fees * 6, 10), else: fees)

  # Lockbox value is paid into its own pool, never out by the coinbase; so is
  # the NU8 lockbox's, which zebra 8.0 lists as the pool "fdldf".
  defp fees(%{"valuePools" => [_ | _] = pools}, paid) do
    deltas =
      for %{"id" => id} = pool <- pools, id not in ~w(lockbox fdldf), do: pool["valueDeltaZat"]

    if Enum.all?(deltas, &is_integer/1), do: paid - Enum.sum(deltas)
  end

  defp fees(_block, _paid), do: nil

  # zebra's recipients by the names the site gives them; any other keeps zebra's.
  @names %{
    "Zcash Community Grants NU6" => "Zcash Community Grants",
    "Lockbox NU6" => "Lockbox",
    "Future Dev and Legal Defense Fund Lockbox" => "Future Dev and Legal Defense Fund"
  }
  defp name(%{"recipient" => r}), do: Map.get(@names, r, r)

  # "https://zips.z.cash/zip-1015" is 1015.
  defp zip(%{"specification" => "https://zips.z.cash/zip-" <> n}) do
    case Integer.parse(n) do
      {zip, ""} -> zip
      _other -> nil
    end
  end

  defp zip(_stream), do: nil

  # getblocksubsidy gives the miner's share and the totals in ZEC only.
  defp zat(zec) when is_number(zec), do: round(zec * 100_000_000)
  defp zat(_missing), do: 0
end
