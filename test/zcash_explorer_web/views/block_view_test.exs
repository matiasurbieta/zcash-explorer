defmodule ZcashExplorerWeb.BlockViewTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Blocks.Facts
  alias ZcashExplorer.Format
  alias ZcashExplorerWeb.{BlockView, TransactionView}
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  @coinbase %{"vin" => [%{"coinbase" => "03861138"}], "vout" => [%{}]}
  @transparent %{"vin" => [%{"txid" => "a"}], "vout" => [%{}]}
  @fully %{"vin" => [], "vout" => [], "ironwood" => %{"actions" => [%{}]}}

  defp block(time, txs), do: %{"height" => 3_674_502, "time" => time, "tx" => txs}

  test "the lead says the interval against the target, then what the transactions touched" do
    prev = %{"time" => 1000}

    assert BlockView.lead_text(block(1058, [1, 2]), [@coinbase, @transparent], prev) ==
             "Mined 58 s after #3,674,501, more than twice the target. " <>
               "Neither of its 2 transactions touched a shielded pool."

    assert BlockView.lead_text(block(1012, [1]), [@coinbase], prev) ==
             "Mined 12 s after #3,674,501, under the 25 s target. Its one transaction is the coinbase."

    assert BlockView.lead_text(block(997, [1, 2, 3]), [@coinbase, @fully, @fully], prev) ==
             "Timestamped 3 s before #3,674,501. 2 of its 3 transactions touched a shielded pool: 2 fully shielded."

    assert BlockView.lead_text(block(1000, List.duplicate(1, 300)), nil, nil) ==
             "It holds 300 transactions."

    # While confirming it ends on the reorg window, as the Block board does.
    confirming = Map.put(block(997, [1, 2, 3]), "confirmations", 19)

    assert BlockView.lead_text(confirming, [@coinbase, @fully, @fully], prev) ==
             "Timestamped 3 s before #3,674,501. 2 of its 3 transactions touched a shielded pool, " <>
               "and the block is still inside zebra's 99-block reorg window."
  end

  test "the block page reads the coinbase text as the transaction page does: by its pushes" do
    coinbase = &%{"vin" => [%{"coinbase" => Base.encode16(&1)}]}

    # A 39-byte push opens with 0x27, a printable "'" that is not text.
    assert TransactionView.coinbase_text(
             coinbase.(
               <<3, 0x86, 0x11, 0x38, 39>> <>
                 "Foundry USA Pool #PrivacyMatters #zcash" <> <<0xC1, 0x81, 0x28, 0x54>>
             )
           ) == "Foundry USA Pool #PrivacyMatters #zcash"

    # The height push is skipped even when its bytes print.
    assert TransactionView.coinbase_text(coinbase.(<<4>> <> "abcd" <> <<4>> <> "Pool")) == "Pool"
    assert TransactionView.coinbase_text(coinbase.(<<3>> <> "abc")) == nil
  end

  test "the coinbase check names its parts, not the amounts the figures give" do
    row = &%{to: &1, name: &2, zat: 1}
    miner = row.(:miner, "Miner")

    assert BlockView.coinbase_parts(%{rows: [miner]}) == "the miner's subsidy and share of fees"

    assert BlockView.coinbase_parts(%{
             rows: [miner, row.(:stream, "Zcash Community Grants"), row.(:lockbox, "Lockbox")]
           }) == "the miner's subsidy and share of fees, plus the share of ZCG"

    streams =
      for name <- ["Electric Coin Company", "Zcash Foundation", "Major Grants"],
          do: row.(:stream, name)

    assert BlockView.coinbase_parts(%{rows: [miner | streams]}) ==
             "the miner's subsidy and share of fees, plus the shares of " <>
               "Electric Coin Company, Zcash Foundation and Major Grants"
  end

  test "the map's CSV: the table's rows, in block order" do
    coinbase = %{
      "txid" => "c0",
      "size" => 174,
      "vin" => [%{"coinbase" => "03"}],
      "vout" => [%{"valueZat" => 45_882_094}]
    }

    fully = Map.merge(@fully, %{"txid" => "f8", "size" => 9166})

    open =
      Map.merge(@transparent, %{
        "txid" => "t2",
        "size" => 207,
        "vout" => [%{"valueZat" => 3_034_541}]
      })

    rows =
      BlockView.csv([coinbase, fully, open], [nil, 10_000, nil], "ZEC") |> IO.iodata_to_binary()

    # Hidden, no fee and not available are empty cells.
    assert rows ==
             "Tx,Txid,Kind,Amount (ZEC),Size (B),Fee (ZEC)\r\n" <>
               "1,c0,Coinbase,0.45882094,174,\r\n" <>
               "2,f8,Fully shielded,,9166,0.00010000\r\n" <>
               "3,t2,Transparent,0.03034541,207,\r\n"
  end

  test "This block moved leaves out the lockboxes, and names an unknown pool by its id in mono" do
    pool = fn id, delta, extra ->
      Map.merge(%{"id" => id, "valueDeltaZat" => delta, "chainValueZat" => 0}, extra)
    end

    # getblock 3682900 1 on zebra 8.0.0, Lockbox and the unchanged pools aside
    block = %{
      "valuePools" => [
        pool.("transparent", 16_045_841_334, %{"monitored" => true}),
        pool.("sapling", 0, %{"monitored" => true}),
        pool.("lockbox", 6_249_999, %{"monitored" => true}),
        pool.("ironwood", -16_000_020_000, %{"monitored" => true}),
        pool.("fdldf", 0, %{"monitored" => false})
      ]
    }

    assert {[{"ironwood", _}, {"transparent", _}], 16_045_841_334} = BlockView.moved(block)

    # From NU8 the fdldf pool takes in ZIP 1018's share each block, which
    # Reward shows, as it shows the Lockbox's.
    nu8 = update_in(block["valuePools"], &List.replace_at(&1, 4, pool.("fdldf", 4_166_666, %{})))
    assert {[{"ironwood", _}, {"transparent", _}], _} = BlockView.moved(nu8)

    block = update_in(block["valuePools"], &(&1 ++ [pool.("newpool", 5, %{})]))
    assert {[_, _, {"newpool", 5}], _} = BlockView.moved(block)

    html = &rendered_to_string(ZcashExplorerWeb.Components.pool(%{id: &1, __changed__: nil}))

    assert html.("newpool") =~ ~s(<span class="mono">newpool</span>)
    assert html.("ironwood") =~ ~s(aria-hidden="true"></span>Ironwood</span>)
    assert ZcashExplorerWeb.Components.pool_name("lockbox") == "Lockbox"

    # NU8's lockbox: its name, dotted like the Lockbox
    assert html.("fdldf") ==
             ~s(<span class="pool"><span class="sw p-fdldf dots" aria-hidden="true"></span>Future Dev and Legal Defense Fund</span>)

    assert ZcashExplorerWeb.Components.pool_status("fdldf") == {"Not circulating", nil}
  end

  test "a reward row's mark is its pool's, and the ZIPs that fix the shares are getblocksubsidy's" do
    row = &%{to: :lockbox, name: &1, zat: 1, pool: &2, zip: &3}
    lockbox = row.("Lockbox", "lockbox", 1015)
    fdldf = row.("Future Dev and Legal Defense Fund", "fdldf", 1018)
    miner = %{to: :miner, name: "Miner", zat: 1}

    assert BlockView.row_mark(miner) == "coin"
    assert BlockView.row_mark(lockbox) == "p-lockbox dots"
    assert BlockView.row_mark(fdldf) == "p-fdldf dots"
    assert BlockView.row_mark(%{to: :stream, name: "Zcash Community Grants", zat: 1}) == "hollow"

    assert BlockView.split_zips(%{rows: [miner, lockbox, fdldf]}) == "1015 and 1018"
    assert BlockView.split_zips(%{rows: [miner, lockbox]}) == "1015"
    assert BlockView.split_zips(%{rows: [miner]}) == nil
  end

  test "the pools that moved share one scale: both, or all of them" do
    assert Enum.map([2, 3, 4], &BlockView.count_word/1) == ["both", "all three", "all four"]
  end

  test "spans, target spacings and short hashes" do
    assert Enum.map([58, 60, 125, -3], &BlockView.span/1) == [
             "58 s",
             "1 min",
             "2 min 5 s",
             "−3 s"
           ]

    assert Enum.map([653_599, 653_600, 3_543_405], &Facts.target/1) == [150, 75, 25]
    assert Format.short_hash(String.duplicate("dfed", 16)) == "dfed dfed … dfed"
  end

  test "share of nothing is 0, as on the genesis block's empty subsidy" do
    assert ZcashExplorerWeb.BlockView.share(0, 0) == 0
    assert ZcashExplorerWeb.BlockView.share(41_666_668, 52_083_333) == 80
  end
end
