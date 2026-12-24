defmodule ZcashExplorerWeb.FlowTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Transactions.{Fee, Prevouts}
  alias ZcashExplorerWeb.Flow

  @fixtures Path.expand("../fixtures/tx", __DIR__)

  defp tx(name), do: Path.join(@fixtures, "#{name}.json") |> File.read!() |> Jason.decode!()

  defp outputs(txid) do
    path = Path.join(@fixtures, "funding_#{txid}.json")
    if File.exists?(path), do: (path |> File.read!() |> Jason.decode!())["vout"], else: []
  end

  defp sides(name) do
    tx = name |> tx() |> Prevouts.enrich(&outputs/1)
    Flow.sides(tx, Fee.zat(tx))
  end

  defp rows(n, prefix),
    do:
      for(
        i <- 1..n//1,
        do: %{kind: :address, label: "#{prefix}#{i}", value: i * 1_000, class: "p-transparent"}
      )

  defp fee(zat), do: %{kind: :fee, label: "Fee", value: zat, class: "fl-fee", derived: true}

  # A strand's y at each end, from its path "M<x0> <y0>C… <x1> <y1>V…".
  defp ends(%{d: d}) do
    [y0, y1] = Regex.run(~r/^M\d+ (\d+)C.* \d+ (\d+)V/U, d, capture: :all_but_first)
    {String.to_integer(y0), String.to_integer(y1)}
  end

  test "0 to 30 strands a side: widths by value within 2..48, at most 24 then one more row" do
    for n <- 0..30 do
      g = Flow.layout({rows(n, "t1in"), rows(n, "t1out") ++ [fee(10)]})
      shown = min(n, 24) + if(n > 24, do: 1, else: 0)

      for side <- [:from, :to] do
        nodes = Map.fetch!(g, side) |> Enum.reject(&(&1.kind == :fee))
        assert length(nodes) == shown

        if n > 24 do
          assert %{kind: :more, label: label, value: value} = List.last(nodes)
          assert label == "+#{n - 24} more"
          assert value == Enum.sum(for i <- 25..n, do: i * 1_000)
        end
      end

      assert length(g.strands) == 2 * shown + 1
      assert Enum.all?(g.strands, &(&1.t in 2..48))
      # The "+N more" row carries the most value once there is one.
      if n > 0, do: assert(Enum.max(for s <- g.strands, do: s.t) == 48)
    end
  end

  test "every strand ends at the transaction: none joins an input to an output" do
    for n <- [0, 1, 3, 24, 30] do
      g = Flow.layout({rows(n, "a"), rows(div(n, 2) + 1, "b") ++ [fee(500)]})

      for s <- g.strands do
        # Every x in the drawn path, read from its "x y" pairs.
        xs =
          for [x, _y] <- Regex.scan(~r/(\d+) (\d+)/, s.d, capture: :all_but_first),
              do: String.to_integer(x)

        # Inputs reach the middle column's left edge, outputs leave its right.
        assert {Enum.min(xs), Enum.max(xs)} ==
                 if(s.side == :from, do: {288, 432}, else: {752, 944})

        # The fee is a dotted line, every other strand a filled ribbon.
        assert String.ends_with?(s.d, "Z") == (s.class != "fl-fee")
      end
    end
  end

  test "strand width follows value: half the largest value is half as wide; the fee is a 2 px line" do
    g =
      Flow.layout(
        {[%{kind: :address, label: "a", value: 1_000, class: "p-transparent"}],
         [%{kind: :address, label: "b", value: 500, class: "p-transparent"}, fee(500)]}
      )

    assert Enum.map(g.strands, & &1.t) == [48, 24, 2]
  end

  test "the board's transaction, drawn where the board draws it" do
    {from, to} = sides("dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973")

    assert from == [
             %{
               kind: :pool,
               id: "ironwood",
               label: "Ironwood pool",
               value: 7_000_170_000,
               class: "p-ironwood"
             }
           ]

    assert to == [
             %{
               kind: :address,
               label: "t1SWupgUkHFbnM26qD55eix1XH7F11tyvG9",
               value: 7_000_000_000,
               class: "p-transparent",
               n: 0
             },
             %{kind: :fee, label: "Fee", value: 170_000, class: "fl-fee", derived: true}
           ]

    %{width: 1280, height: 300, c: 150, from: [], mid: [pool], to: [output, fee]} =
      g = Flow.layout({from, to})

    # The Transaction board's numbers: the hatched pool box, the output box
    # level with it, the fee box under the output, the empty inputs box.
    assert {pool.x, pool.y, pool.w, pool.h, pool.dir} == {432, 60, 320, 180, :out}
    assert {output.x, output.y, output.w, output.h} == {944, 114, 336, 72}
    assert {fee.y, fee.h} == {206, 64}
    assert g.empty == [{:from, 115}]

    # The output's strand keeps the pool's colour, straight across at full
    # width; the fee's dotted line runs from under it to the fee box.
    [out, fee_line] = g.strands
    assert {out.class, out.t, ends(out)} == {"p-ironwood", 48, {126, 126}}
    assert {fee_line.class, fee_line.d} == {"fl-fee", "M752 222C848 222 848 238 944 238"}
  end

  test "the phone's drawing: the pool box first, one strand down to the output, the fee at the side" do
    g =
      "dfed0591caedec1e2b190555b0d1781eb386bbcd058449165cbd48c8c49f1973"
      |> sides()
      |> Flow.tall()

    assert %{width: 358, from: [], mid: [pool], to: [output], fee: fee} = g
    assert {pool.y, pool.h, output.y, output.w} == {0, 132, 188, 266}
    # 48 px wide, centred under the output box, from the pool to the output.
    assert g.strands == [%{x: 109, y: 132, w: 48, h: 56, class: "p-ironwood"}]
    assert g.line == %{x: 314, y0: 132, y1: fee.y}
    assert g.peak == 7_000_170_000
  end

  test "the phone's drawing caps each side at 24 boxes, its strand carrying the side's total" do
    {from, to} = {rows(3, "in"), rows(30, "out") ++ [fee(500)]}
    g = Flow.tall({from, to})

    assert length(g.from) == 3 and length(g.to) == 25
    assert %{kind: :more, label: "+6 more"} = List.last(g.to)
    # The outputs' total is the largest value, so its strand is 48 wide; the
    # inputs' 6,000 of 465,000 zats would be 0.6 px, floored at 2.
    assert g.peak == Enum.sum(for i <- 1..30, do: i * 1_000)
    assert [%{w: 2}, %{w: 48}] = g.strands
  end

  test "shielding: the transparent input on the left, the pool it entered on the right" do
    {from, to} = sides("0a8aee4d7c13761a21cb00675869454614d30a559b58984ccdcb8e3342d4b99e")

    assert [%{kind: :address, label: "t1KoXqhMLmm19hxF4jB2cadnCN8nCChzi9v", value: 3_278_879_050}] =
             from

    assert [
             %{kind: :pool, label: "Ironwood pool", value: 3_278_876_050},
             %{kind: :fee, value: 3_000}
           ] = to
  end

  test "pool migration: the pool value left, then the pool it entered" do
    {from, to} = sides("82a6aa979379c37a3ea9a898bce000027863b2570c395772b82f494e303e19fc")
    assert [%{label: "Orchard pool", value: 2_015_000, class: "p-orchard"}] = from

    assert [
             %{label: "Ironwood pool", value: 2_000_000, class: "p-ironwood"},
             %{kind: :fee, value: 15_000}
           ] = to
  end

  test "a coinbase comes from the coinbase and pays no fee" do
    {from, to} = sides("2ec6a6f33cca024fb19b3aee16a093ce4f06e33843097058acc1abb59cdf8789")
    assert [%{kind: :coinbase, label: "Coinbase", value: 45_882_094}] = from
    assert Enum.map(to, &{&1.kind, &1.value}) == [{:address, 41_715_428}, {:address, 4_166_666}]
  end

  test "a pool touched with no net change, and an input not resolved, show no amount" do
    tx = %{
      "vin" => [%{"txid" => "f", "vout" => 0}],
      "vout" => [%{"valueZat" => 90, "scriptPubKey" => %{"addresses" => ["t1out"]}}],
      "vShieldedSpend" => [%{}],
      "vShieldedOutput" => [%{}],
      "valueBalanceZat" => 0
    }

    {from, to} = Flow.sides(tx, nil)

    assert [
             %{kind: :pool, label: "Sapling pool", value: nil},
             %{kind: :address, label: nil, value: nil}
           ] = from

    assert [%{kind: :address, value: 90}, %{kind: :fee, value: nil}] = to

    # The pool is the middle box, not a strand.
    g = Flow.layout({from, to})
    assert Enum.map(g.strands, & &1.t) == [2, 48, 2]
    assert [%{kind: :pool, dir: :out, value: nil}] = g.mid
  end

  # No ZIP 233 removal had been mined by Dec 24 2026: 8c28 (NU8's first
  # post-quantum spend, 10,000 zats of fee) given one, shaped as zebra 8.0.1's
  # valuePoolDeltas: bundle type 6 takes the amount from the transaction.
  test "value removed from circulation is a row of its own after the outputs, before the fee" do
    tx = tx("v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1")

    deltas = [
      %{"bundleType" => 6, "bundleVariant" => 0, "valueZat" => -5_000} | tx["valuePoolDeltas"]
    ]

    tx = %{tx | "valuePoolDeltas" => deltas}

    assert Fee.removed(tx) == 5_000
    {_from, to} = Flow.sides(tx, Fee.zat(tx))

    assert [:pq, :pq, :removed, :fee] == Enum.map(to, & &1.kind)
    assert %{label: "Removed from circulation", value: 5_000} = Enum.at(to, 2)

    assert Fee.removed(tx("v7_8c28b3a8ca399e1d0a1943fe6710663a7e0c55e5704fc12d5cef29b11769efb1")) ==
             nil
  end
end
