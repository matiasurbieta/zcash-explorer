defmodule ZcashExplorerWeb.BlockViewTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Blocks.Facts
  alias ZcashExplorer.Format
  alias ZcashExplorerWeb.{BlockView, TransactionView}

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

  test "a tile's name carries the pools the filters match" do
    t = %{
      n: 8,
      kind: :migration,
      tx: %{
        "size" => 3000,
        "orchard" => %{"actions" => [%{}]},
        "ironwood" => %{"actions" => [%{}]}
      }
    }

    assert BlockView.tile_label(t, 10, 15_000, "ZEC") ==
             "Tx 8 of 10, pool migration, 3,000 B, fee 0.00015 ZEC, touched Ironwood and Orchard"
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

  test "What's inside names the commonest kind and its share" do
    assert BlockView.inside_title([@coinbase]) == "Only the coinbase"

    assert BlockView.inside_title([@coinbase, @fully]) ==
             "Every transaction but the coinbase was fully shielded"

    assert BlockView.inside_title([@coinbase, @fully, @transparent, @transparent]) ==
             "Half the transactions were fully transparent"

    assert BlockView.inside_title([@coinbase, @fully, @transparent, @transparent, @transparent]) ==
             "Most transactions were fully transparent"

    assert BlockView.inside_title([@coinbase, @fully, @transparent, @coinbase]) ==
             "1 of 4 transactions was fully shielded"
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
end
