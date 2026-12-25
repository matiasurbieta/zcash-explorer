defmodule ZcashExplorer.Addresses.HistoryTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Addresses.History

  @addr "t1A"

  # The address's transactions: {txid, height, received zats, spends}. A spend
  # points at an earlier output of the address ({txid, vout}).
  @history [
    {"t100", 100, 50_000, []},
    {"t3660000", 3_660_000, 20_000, []},
    {"t3674000", 3_674_000, 0, [{"t100", 0}]},
    {"t3674500a", 3_674_500, 7_000, []},
    {"t3674500b", 3_674_500, 3_000, [{"t3660000", 0}]}
  ]

  defp node_stub do
    parent = self()

    txids = fn @addr, start, stop ->
      send(parent, {:txids, start, stop})
      {:ok, for({txid, h, _, _} <- @history, h in start..stop, do: txid)}
    end

    tx = fn txid ->
      {^txid, h, received, spends} = List.keyfind(@history, txid, 0)
      vin = for {funding, n} <- spends, do: %{"txid" => funding, "vout" => n}

      vout = [
        %{
          "n" => 0,
          "valueZat" => received,
          "value" => received / 1.0e8,
          "scriptPubKey" => %{"addresses" => [@addr]}
        }
      ]

      {:ok, %{"txid" => txid, "height" => h, "vin" => vin, "vout" => vout}}
    end

    outputs = fn funding ->
      {:ok, %{"vout" => vout}} = tx.(funding)
      vout
    end

    [txids: txids, tx: tx, outputs: outputs]
  end

  defp calls do
    receive do
      {:txids, start, stop} -> [{start, stop} | calls()]
    after
      0 -> []
    end
  end

  defp ids(rows), do: Enum.map(rows, & &1["txid"])

  test "the first page stops at the first window that fills it" do
    {:ok, rows, next} = History.page(@addr, 3_674_521, 2, node_stub())

    assert ids(rows) == ["t3674500b", "t3674500a"]
    assert next == 3_674_500
    # One window, plus the boundary block's own lookup.
    assert calls() == [{3_673_521, 3_674_520}, {3_674_500, 3_674_500}]
  end

  test "windows double until the page fills, so old history is found" do
    {:ok, rows, next} = History.page(@addr, 3_674_500, 2, node_stub())

    assert ids(rows) == ["t3674000", "t3660000"]
    assert next == 3_660_000
    sizes = for {start, stop} <- calls(), start != stop, do: stop - start + 1
    assert Enum.take(sizes, 4) == [1_000, 2_000, 4_000, 8_000]
  end

  test "the last page reaches genesis and has no next page" do
    assert {:ok, rows, nil} = History.page(@addr, 3_660_000, 2, node_stub())
    assert ids(rows) == ["t100"]
    assert length(calls()) <= 12
  end

  test "a page never splits a block" do
    {:ok, rows, next} = History.page(@addr, 3_674_521, 1, node_stub())
    assert ids(rows) == ["t3674500b", "t3674500a"]
    assert next == 3_674_500
  end

  test "net amounts over every page add up to the balance" do
    pages =
      Stream.unfold(3_674_521, fn
        nil ->
          nil

        before ->
          {:ok, rows, next} = History.page(@addr, before, 2, node_stub())
          {rows, next}
      end)
      |> Enum.flat_map(& &1)

    assert ids(pages) == ["t3674500b", "t3674500a", "t3674000", "t3660000", "t100"]

    # Received 80,000; spent t100:0 (50,000) and t3660000:0 (20,000).
    assert pages |> Enum.map(& &1["delta_zat"]) |> Enum.sum() == 10_000
  end

  test "an input that cannot be resolved leaves the net amount unknown" do
    stub = Keyword.put(node_stub(), :outputs, fn _ -> [] end)
    {:ok, rows, _} = History.page(@addr, 3_674_521, 2, stub)
    assert Enum.find(rows, &(&1["txid"] == "t3674500b"))["delta_zat"] == nil
    assert Enum.find(rows, &(&1["txid"] == "t3674500a"))["delta_zat"] == 7_000
  end

  test "txids/4 lists the newest ids without fetching any transaction" do
    stub = Keyword.put(node_stub(), :tx, fn _ -> flunk("fetched a transaction") end)

    assert History.txids(@addr, 3_674_521, 3, stub) ==
             {:ok, ["t3674500b", "t3674500a", "t3674000"]}
  end

  test "a sweep of many inputs resolves only the address's own, and its net is still exact" do
    parent = self()

    # One sweep at #200: 40 strangers' outputs plus this address's 50,000 from "mine", paying it 1,000 back.
    strangers = for i <- 1..40, do: %{"txid" => "s#{i}", "vout" => 0}

    sweep = %{
      "txid" => "sweep",
      "height" => 200,
      "vin" => strangers ++ [%{"txid" => "mine", "vout" => 0}],
      "vout" => [%{"n" => 0, "valueZat" => 1_000, "scriptPubKey" => %{"addresses" => [@addr]}}]
    }

    opts = [
      txids: fn @addr, _start, _stop -> {:ok, ["mine", "sweep"]} end,
      tx: fn "sweep" -> {:ok, sweep} end,
      outputs: fn txid ->
        send(parent, {:outputs, txid})

        [
          %{
            "n" => 0,
            "valueZat" => 50_000,
            "value" => 0.0005,
            "scriptPubKey" => %{"addresses" => [@addr]}
          }
        ]
      end,
      walk: {:ok, ["sweep"], true}
    ]

    assert {:ok, [row], nil} = History.page(@addr, 300, 50, opts)
    assert row["delta_zat"] == 1_000 - 50_000
    assert row["fee_zat"] == nil
    assert_received {:outputs, "mine"}
    refute_received {:outputs, "s" <> _}
  end

  test "a window zebra refuses for too many matches is halved, not a failed page" do
    # 300 ids a block from #2,000 to the tip at #3,000; zebra refuses windows over 100,000 matches.
    txids = fn @addr, start, stop ->
      if (stop - start + 1) * 300 > 100_000,
        do: {:error, "more than 100000 transactions match; narrow the height range"},
        else: {:ok, for(h <- max(start, 2_000)..stop//1, i <- 1..300, do: "#{h}-#{i}")}
    end

    assert {:ok, ids, false} = History.walk(@addr, 3_001, 50, txids: txids)
    assert hd(ids) == "3000-300"
  end

  test "own_inputs resolves only the inputs the address could have owned, and the net stays exact" do
    parent = self()

    # #200 spends this address's 50,000 from "mine" plus two strangers' outputs, paying it 1,000 back.
    spend = %{
      "txid" => "spend",
      "height" => 200,
      "vin" => [
        %{"txid" => "s1", "vout" => 0},
        %{"txid" => "mine", "vout" => 0},
        %{"txid" => "s2", "vout" => 0}
      ],
      "vout" => [%{"n" => 0, "valueZat" => 1_000, "scriptPubKey" => %{"addresses" => [@addr]}}]
    }

    opts = [
      txids: fn @addr, _start, _stop -> {:ok, ["mine", "spend"]} end,
      tx: fn "spend" -> {:ok, spend} end,
      outputs: fn txid ->
        send(parent, {:outputs, txid})

        [
          %{
            "n" => 0,
            "valueZat" => 50_000,
            "value" => 0.0005,
            "scriptPubKey" => %{"addresses" => [@addr]}
          }
        ]
      end,
      walk: {:ok, ["spend"], true},
      own_inputs: true
    ]

    assert {:ok, [row], nil} = History.page(@addr, 300, 50, opts)
    assert row["delta_zat"] == 1_000 - 50_000
    assert_received {:outputs, "mine"}
    refute_received {:outputs, "s" <> _}

    # The page keeps only what it prints: whole wide transactions filled 2 GB.
    assert row == %{
             "txid" => "spend",
             "height" => 200,
             "delta_zat" => -49_000,
             "kind" => :transparent
           }

    # The API asks without own_inputs and still gets the whole transaction.
    assert {:ok, [whole], nil} = History.page(@addr, 300, 50, Keyword.delete(opts, :own_inputs))
    assert [_, _, _] = whole["vin"]
  end

  test "past the page's deadline no input is looked up and the net reads unknown" do
    parent = self()

    spend = %{
      "txid" => "spend",
      "height" => 200,
      "vin" => [%{"txid" => "mine", "vout" => 0}],
      "vout" => []
    }

    opts = [
      txids: fn @addr, _start, _stop -> {:ok, ["mine", "spend"]} end,
      tx: fn "spend" -> {:ok, spend} end,
      outputs: fn txid ->
        send(parent, {:outputs, txid})
        []
      end,
      walk: {:ok, ["spend"], true},
      own_inputs: true,
      # The page's own limit, already passed (fetching its rows took it all).
      page_end: System.monotonic_time(:millisecond) - 1
    ]

    assert {:ok, [row], nil} = History.page(@addr, 300, 50, opts)
    assert row["delta_zat"] == nil
    refute_received {:outputs, _}
  end

  # NU8's first post-quantum coins on mainnet, as the node answered: 83f6 and
  # 2b0b pay the receiver c53a... 200,000 and 100,000 zats, 8c28 spends the
  # first and pays it 90,000 back, 309b spends the other two into Ironwood.
  test "a post-quantum receiver's history counts its pqvin and pqvout, and adds up to its balance" do
    fixtures = Path.expand("../fixtures/tx", __DIR__)

    txs =
      for name <- ~w(83f66776 8c28b3a8 309b61c5 2b0b16f3), into: %{} do
        [file] = Path.wildcard(Path.join(fixtures, "v7_#{name}*.json"))
        tx = file |> File.read!() |> Jason.decode!()
        {tx["txid"], tx}
      end

    first = Enum.find_value(txs, fn {id, tx} -> String.starts_with?(id, "83f6") && tx end)
    receiver = ZcashExplorer.Addresses.Unified.lookup(hd(first["pqvout"]), "mainnet")
    own = for {id, tx} <- txs, do: {tx["height"], id}

    opts = [
      txids: fn ^receiver, start, stop ->
        {:ok, for({h, id} <- Enum.sort(own), h in start..stop, do: id)}
      end,
      tx: fn id -> {:ok, txs[id]} end,
      outputs: fn id -> ZcashExplorer.Transactions.Kind.outputs(txs[id]) end
    ]

    {:ok, rows, nil} = History.page(receiver, 3_685_006, 25, opts)

    deltas = Map.new(rows, &{binary_part(&1["txid"], 0, 4), &1["delta_zat"]})

    assert deltas == %{
             "83f6" => 200_000,
             "2b0b" => 100_000,
             "8c28" => -110_000,
             "309b" => -190_000
           }

    assert Enum.sum(Map.values(deltas)) == 0
  end

  # Shaped as a mainnet payout address whose CSV the explorer refused (Dec 24):
  # its 1,000 newest transactions had 397,772 inputs and 767,346 outputs, all
  # but a few of them strangers'. The request runs under a cap as Shed.cap
  # sets one; held at once, those rows passed it and the CSV answered 503.
  test "a CSV's 1,000 wide rows fit under the request's memory cap" do
    hex = &Base.encode16(:crypto.hash(:sha256, &1), case: :lower)
    ids = for i <- 1..1_000, do: hex.("tx#{i}")

    tx = fn id ->
      vin =
        for i <- 1..400,
            do: %{"txid" => hex.("#{id}in#{i}"), "vout" => 0, "sequence" => 4_294_967_295}

      stranger =
        for i <- 1..770,
            do: %{
              "n" => i,
              "valueZat" => 1_000,
              "value" => 1.0e-5,
              "scriptPubKey" => %{"addresses" => ["t1S#{i}"]}
            }

      ours = %{
        "n" => 0,
        "valueZat" => 5_000,
        "value" => 5.0e-5,
        "scriptPubKey" => %{"addresses" => [@addr]}
      }

      {:ok, %{"txid" => id, "height" => 3_000_000, "vin" => vin, "vout" => [ours | stranger]}}
    end

    opts = [
      txids: fn @addr, _start, _stop -> {:ok, ids} end,
      tx: tx,
      outputs: fn _ -> [] end,
      walk: {:ok, ids, true},
      own_inputs: true
    ]

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{
          size: div(64 * 1_048_576, 8),
          kill: true,
          error_logger: false,
          include_shared_binaries: true
        })

        exit({:done, History.page(@addr, 3_000_001, 1_000, opts)})
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 60_000
    assert {:done, {:ok, rows, nil}} = reason
    assert length(rows) == 1_000
    assert Enum.all?(rows, &(&1["delta_zat"] == 5_000 and &1["kind"] == :transparent))
  end

  # Shaped as the mainnet addresses whose CSVs the cap still killed (Dec 25):
  # consolidations of ~10,000 inputs and one output to a stranger, 1 input in
  # 100 funded by the address. Lean, each held 2.3 MB.
  test "a CSV of sweeps that spend a few of the address's coins among thousands fits under the cap" do
    pad = &String.pad_leading(&1, 64, "0")
    ids = for i <- 1..200, do: pad.("sweep#{i}")
    funding = Map.new(1..200, &{pad.("sweep#{&1}"), pad.("fund#{&1}")})

    # 64-character txids, as zebra's.
    tx = fn id ->
      strangers =
        for i <- 1..4_000,
            do: %{"txid" => pad.("#{:erlang.phash2(id)}-#{i}"), "vout" => 0, "sequence" => 0}

      own = %{"txid" => funding[id], "vout" => 0, "sequence" => 0}
      out = %{"n" => 0, "valueZat" => 1, "scriptPubKey" => %{"addresses" => ["t1Stranger"]}}
      {:ok, %{"txid" => id, "height" => 3_000_000, "vin" => [own | strangers], "vout" => [out]}}
    end

    opts = [
      txids: fn @addr, _start, _stop -> {:ok, Map.values(funding) ++ ids} end,
      tx: tx,
      outputs: fn _funding ->
        [
          %{
            "n" => 0,
            "valueZat" => 6_000,
            "value" => 6.0e-5,
            "scriptPubKey" => %{"addresses" => [@addr]}
          }
        ]
      end,
      walk: {:ok, ids, true},
      own_inputs: true
    ]

    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:max_heap_size, %{
          size: div(64 * 1_048_576, 8),
          kill: true,
          error_logger: false,
          include_shared_binaries: true
        })

        exit({:done, History.page(@addr, 3_000_001, 1_000, opts)})
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, reason}, 60_000
    assert {:done, {:ok, rows, nil}} = reason
    assert length(rows) == 200
    assert Enum.all?(rows, &(&1["delta_zat"] == -6_000 and &1["kind"] == :transparent))
  end
end
