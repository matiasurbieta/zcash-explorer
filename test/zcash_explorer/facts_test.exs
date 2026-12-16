defmodule ZcashExplorer.Blocks.FactsTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Blocks.Facts
  alias ZcashExplorer.Format

  @fixtures Path.expand("../fixtures", __DIR__)

  defp fixture(path), do: Path.join(@fixtures, path) |> File.read!() |> Jason.decode!()
  defp block, do: fixture("block/getblock_3674502.json")
  defp txs, do: for(txid <- block()["tx"], do: fixture("tx/#{txid}.json"))

  test "#3,674,502 was mined 58 s after #3,674,501" do
    # getblockheader 000000000058850f… (#3,674,501), as the replay node answers it.
    assert Facts.interval(block(), %{"height" => 3_674_501, "time" => 1_797_215_370}) == 58
    assert Facts.interval(block(), nil) == nil
  end

  test "#3,674,502's 39,215 B are 1.96% of 2,000,000 B; its difficulty" do
    assert Facts.full(block()) == "1.96%"
    assert Format.difficulty(block()["difficulty"]) == "113,717,857.08"
  end

  test "#3,674,502's kinds, in spec 4.3's order, and the pools they touched" do
    assert Facts.kinds(txs()) == [
             coinbase: 1,
             fully: 1,
             migration: 1,
             shielding: 1,
             deshielding: 1,
             transparent: 5
           ]

    assert Facts.pools(txs()) == [{"ironwood", 3}, {"sapling", 1}, {"orchard", 1}]
  end

  test "#3,674,502's net change for every pool, in spec 4.2's order" do
    changes = Facts.pool_changes(block())

    assert changes == [
             {"ironwood", 3_280_866_050},
             {"sapling", -333_371_344},
             {"orchard", -2_015_000},
             {"sprout", 0},
             {"transparent", -2_899_719_512},
             {"lockbox", 6_249_999}
           ]

    assert for({id, zat} <- changes, do: {id, Format.zec_plain(zat)}) == [
             {"ironwood", "32.80866050"},
             {"sapling", "-3.33371344"},
             {"orchard", "-0.02015000"},
             {"sprout", "0.00000000"},
             {"transparent", "-28.99719512"},
             {"lockbox", "0.06249999"}
           ]
  end

  test "a pool id zebra adds goes last" do
    block = %{
      "valuePools" => [
        %{"id" => "fdldf", "valueDeltaZat" => 1},
        %{"id" => "lockbox", "valueDeltaZat" => 2},
        %{"id" => "sapling", "valueDeltaZat" => 3}
      ]
    }

    assert Facts.pool_changes(block) == [{"sapling", 3}, {"lockbox", 2}, {"fdldf", 1}]
  end
end
