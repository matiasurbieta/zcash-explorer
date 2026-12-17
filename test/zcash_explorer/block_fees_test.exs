defmodule ZcashExplorer.Blocks.FeesTest do
  # Reward.at/2 caches in :app_cache, which other test modules fill too.
  use ExUnit.Case, async: false

  alias ZcashExplorer.Blocks.{Fees, Reward}
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Prevouts

  @fixtures Path.expand("../fixtures", __DIR__)

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
  end

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()
  defp block, do: fixture("block/getblock_3674502.json")
  # getblock 3674502 2's transactions, in block order.
  defp txs, do: for(txid <- block()["tx"], do: fixture("tx/#{txid}.json"))

  # Prevouts with the funding transactions' outputs from the fixtures.
  defp enrich(tx) do
    Prevouts.enrich(tx, fn txid ->
      path = Path.join(@fixtures, "tx/funding_#{txid}.json")
      if File.exists?(path), do: (path |> File.read!() |> Jason.decode!())["vout"], else: []
    end)
  end

  test "#3,674,502: each fee, in block order (fee_test's goldens)" do
    assert Fees.per_tx(txs(), &enrich/1) == [
             # coinbase: no fee
             nil,
             20_700,
             15_000,
             14_550,
             14_550,
             14_550,
             14_550,
             10_000,
             15_000,
             3_000
           ]
  end

  test "#3,674,502: the coinbase identity's total is the sum of the fees, split 40/60" do
    sum = Fees.per_tx(txs(), &enrich/1) |> Enum.reject(&is_nil/1) |> Enum.sum()

    coinbase = hd(txs())
    txid = coinbase["txid"]

    rpc = fn
      :getblocksubsidy, [3_674_502] -> {:ok, fixture("block/getblocksubsidy_3674502.json")}
      :getblock, [3_674_502, 1] -> {:ok, block()}
      :getrawtransaction, [^txid, 1] -> {:ok, coinbase}
    end

    reward = Reward.at(3_674_502, rpc)

    assert sum == reward.fees
    assert Format.zec_plain(reward.fees) == "0.00121900"
    assert Format.zec_plain(reward.miner_fees) == "0.00048760"
    assert Format.zec_plain(reward.removed) == "0.00073140"
  end

  test "the block's inputs are fetched in one call" do
    test = self()

    Fees.per_tx(txs(), fn tx ->
      send(test, {:enrich, length(tx["vin"])})
      enrich(tx)
    end)

    # The coinbase's input, five transparent spends and the shielding one.
    assert_received {:enrich, 7}
    refute_received {:enrich, _}
  end

  test "past 25 funding transactions, transparent spends are not available and nothing is fetched" do
    spend = fixture("tx/709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d.json")
    spends = for i <- 1..26, do: put_in(spend, ["vin", Access.at(0), "txid"], "f#{i}")
    shielded = fixture("tx/b8e9e1f1782e899db49b4c284b88de8d6298adfd1de82ee40f2f046f76f3703e.json")
    txs = [hd(txs()) | spends] ++ [shielded]

    fees = Fees.per_tx(txs, fn _tx -> flunk("fetched past the cap") end)
    assert fees == [nil] ++ List.duplicate(nil, 26) ++ [10_000]
  end

  test "at 25 funding transactions the spends are fetched" do
    spend = fixture("tx/709cdd3a36924a7f0639682329c17c5dc467f6ce3baa5cb1447e89335702a95d.json")
    # 24 funding txids the fixtures can't resolve, plus the real one (ed1a7cb9…).
    spends = for i <- 1..24, do: put_in(spend, ["vin", Access.at(0), "txid"], "f#{i}")

    assert Fees.per_tx(spends ++ [spend], &enrich/1) == List.duplicate(nil, 24) ++ [20_700]
  end

  test "NU8: a v7 transaction's fee is the one it states, and none of its inputs is fetched" do
    # 5ac45d17… (#3,685,001) spends a transparent output and states 5,000 zats;
    # a v7 coinbase (#3,685,000's) ahead of it, as in a block
    txs = [
      fixture("tx/v7_0b9e90950dcef00659a365ea95b701641a66062aa69b82f508fbd63d553756df.json"),
      fixture("tx/v7_5ac45d17ec2b68b8ec9f362bb053cce8593bcac37a219d961e9b864026eb2d29.json")
    ]

    no_fetch = fn
      %{"vin" => []} = tx -> tx
      tx -> flunk("fetched #{inspect(tx["vin"])}")
    end

    assert Fees.per_tx(txs, no_fetch) == [nil, 5_000]
  end

  test "an NU8 v7 coinbase (empty vin, a top-level coinbase object) has no fee" do
    v7 = %{"vin" => [], "coinbase" => %{"coinbaseData" => "00"}, "vout" => [%{"valueZat" => 100}]}
    assert Fees.per_tx([v7], & &1) == [nil]
  end
end
