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
