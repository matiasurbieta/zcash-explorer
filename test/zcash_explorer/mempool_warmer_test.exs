defmodule ZcashExplorer.Mempool.MempoolWarmerTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Mempool.MempoolWarmer

  # The node's mempool on Dec 18, 2026 (tip #3,688,574): getrawmempool true
  # and each transaction's getrawtransaction answer.
  @fixtures Path.expand("../fixtures/mempool", __DIR__)

  defp fixture(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  # getrawtransaction as the fixtures answer it; each call is sent to the test.
  defp rpc do
    test = self()

    fn txid ->
      send(test, {:asked, txid})

      case File.read(Path.join(@fixtures, "#{txid}.json")) do
        {:ok, json} -> {:ok, Jason.decode!(json)}
        _ -> {:error, "No such mempool or main chain transaction"}
      end
    end
  end

  defp asked do
    receive do
      {:asked, txid} -> [txid | asked()]
    after
      0 -> []
    end
  end

  test "asks the node once per new transaction, and never again while it waits" do
    raw = fixture("getrawmempool_true")
    first = MempoolWarmer.entries(raw, [], rpc())
    assert Enum.sort(asked()) == Enum.sort(Map.keys(raw))

    # the same mempool on the next ticks: nothing to read
    assert MempoolWarmer.entries(raw, first, rpc()) == first
    assert asked() == []

    # one arrives that the node cannot give (mined between the two calls)
    gone = String.duplicate("ab", 32)
    more = Map.put(raw, gone, %{"size" => 300, "fee" => 0.0001, "time" => 1, "height" => 1})
    second = MempoolWarmer.entries(more, first, rpc())
    assert asked() == [gone]
    assert %{"kind" => nil, "info" => %{"size" => 300}} = Enum.find(second, &(&1["txid"] == gone))

    # asked once all the same: its row keeps what getrawmempool gave
    assert MempoolWarmer.entries(more, second, rpc()) == second
    assert asked() == []
  end

  test "keeps kind, summary and expiry, and drops what left the mempool" do
    raw = fixture("getrawmempool_true")
    by_id = fn txs -> Map.new(txs, &{String.slice(&1["txid"], 0, 8), &1}) end
    txs = by_id.(MempoolWarmer.entries(raw, [], rpc()))

    assert %{"kind" => :shielding, "expiry" => 3_688_690, "info" => %{"size" => 9_314}} =
             txs["0194b98e"]

    assert %{"kind" => :deshielding, "expiry" => 3_688_578} = txs["016f3a1d"]
    assert %{"kind" => :transparent, "expiry" => 0} = txs["2d26f913"]

    assert [{:zec, _}, " ZEC left the Ironwood pool to 1\u00A0post-quantum output." <> _] =
             txs["016f3a1d"]["summary"]

    left = Map.take(raw, [hd(Map.keys(raw))])
    assert [%{"kind" => _}] = MempoolWarmer.entries(left, Map.values(txs), rpc())
    assert asked() |> length() == 5
  end

  test "a transaction it cannot summarize keeps its row, unread" do
    # a JoinSplit without its amounts
    odd = fn _txid -> {:ok, %{"vjoinsplit" => [%{}], "vout" => [%{}]}} end

    assert [%{"txid" => "aa", "kind" => nil}] =
             ExUnit.CaptureLog.with_log(fn ->
               MempoolWarmer.entries(%{"aa" => %{"size" => 1}}, [], odd)
             end)
             |> elem(0)
  end

  test "reads at most 50 a tick" do
    raw = Map.new(1..120, &{"tx#{&1}", %{"size" => &1}})

    ticks =
      Enum.scan(1..4, [], fn _tick, seen -> MempoolWarmer.entries(raw, seen, rpc()) end)

    calls = asked()
    assert length(calls) == 120
    assert calls == Enum.uniq(calls)
    assert for(txs <- ticks, do: Enum.count(txs, &is_map_key(&1, "kind"))) == [50, 100, 120, 120]
    assert length(hd(ticks)) == 120
  end
end
