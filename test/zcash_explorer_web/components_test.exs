defmodule ZcashExplorerWeb.ComponentsTest do
  use ExUnit.Case, async: true

  alias ZcashExplorerWeb.Components

  defp html(rendered), do: rendered |> Phoenix.HTML.Safe.to_iodata() |> IO.iodata_to_binary()

  defp render(fun, assigns),
    do: html(apply(Components, fun, [Map.put(assigns, :__changed__, nil)]))

  test "the confirmed stamp fills ceil(n/10) of its 10 meter cells" do
    for {n, on} <- [{1, 1}, {9, 1}, {10, 1}, {11, 2}, {66, 7}, {99, 10}] do
      stamp = render(:status_stamp, %{status: {:confirmed, n}})
      assert length(Regex.scan(~r/<i class="on">/, stamp)) == on, "#{n}"
      assert length(Regex.scan(~r/<i>/, stamp)) == 10 - on
      assert stamp =~ "Confirmed #{n} of 100"
    end
  end

  test "the other stamps: Pending (dashed, with its expiry), Final, Replaced by reorg" do
    assert render(:status_stamp, %{status: :pending, expiry: 3_674_574}) =~
             ~r{class="stamp stamp-pending">.*Pending<span class="aux">· expires #3,674,574</span>}

    assert render(:status_stamp, %{status: :final}) =~ ~s(<span class="stamp stamp-final">)
    assert render(:status_stamp, %{status: :replaced}) =~ "Replaced by reorg"
  end

  test "each mark's Key tooltip: its text, once, as the focusable mark's description" do
    tip = fn key ->
      html =
        render(:key_tip, %{
          id: "t",
          key: key,
          inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "MARK" end}]
        })

      assert html =~ ~s(<span class="tt mt" tabindex="0" aria-describedby="t">MARK)
      assert html =~ ~s(<span class="tt-box" id="t" role="tooltip" aria-hidden="true">)
      [_, box] = String.split(html, ~s(aria-hidden="true">))
      box |> String.replace(~r/<[^>]+>/, "") |> String.replace("&#39;", "'")
    end

    kinds = [
      coinbase: "Reveals the new coins: who gets them and how much.",
      fully: "Reveals only the fee and the pools touched.",
      migration: "Reveals the amount crossing between pools; not the owner.",
      shielding: "Reveals the public senders and the amount; not the recipient.",
      deshielding: "Reveals the amount and the public recipient; not the sender.",
      mixed: "Reveals its public parts; the shielded parts stay hidden.",
      transparent: "Reveals everything: addresses and amounts."
    ]

    for {kind, text} <- kinds, do: assert(tip.(Components.kind_key(kind)) == text)

    pools = [
      {"ironwood", "Active since NU6.3"},
      {"sapling", "Deposits close in NU8"},
      {"orchard", "Spend-only since NU6.3"},
      {"sprout", "Frozen since NU7"},
      {"transparent", "Public"},
      {"lockbox", "Not circulating: set aside by the protocol to fund future development."}
    ]

    for {id, text} <- pools, do: assert(tip.(Components.pool_key(id)) == text)

    statuses = [
      {:pending, "Not in a block yet: it waits in this node's mempool to be mined."},
      {{:confirmed, 19},
       "In a block, but the network can still replace recent blocks. " <>
         "After 100 confirmations it can't."},
      {:final, "Final: it can no longer be undone."},
      {:replaced, "Not confirmed: the block that held it was replaced by another one."}
    ]

    for {status, text} <- statuses, do: assert(tip.(Components.status_key(status)) == text)

    assert tip.(Components.derived_key()) == "Worked out by this explorer from the node's data."

    assert tip.(Components.estimate_key()) ==
             "Estimated from the 25-second target time between blocks."
  end

  test "the kind glyph draws each kind's input and output cells" do
    cells = fn kind ->
      glyph = render(:kind_glyph, %{kind: kind})
      for [_, class] <- Regex.scan(~r/<(?:rect|path) class="([^"]+)"/, glyph), do: class
    end

    assert cells.(:deshielding) == ["k-deshielding", "o"]
    assert cells.(:shielding) == ["o", "k-shielding"]
    assert cells.(:migration) == ["p-orchard", "p-ironwood"]
    assert cells.(:coinbase) == ["k-coinbase", "o"]
    assert cells.(:mixed) == ["o", "k-mixed hf", "o", "k-mixed hf"]
    assert render(:kind_glyph, %{kind: :fully, size: 2}) =~ ~s(width="36" height="24")
  end
end
