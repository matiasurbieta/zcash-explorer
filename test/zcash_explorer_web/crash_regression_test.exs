defmodule ZcashExplorerWeb.CrashRegressionTest do
  @moduledoc """
  Covers the shapes that produced 500s in production: a cold cache. The
  transactions whose pool guards matched no clause, and a block whose
  coinbase has no payout address, are rendered in PagesTest, now that the
  pages have no per-shape labels.
  """
  use ExUnit.Case, async: true

  describe "ZcashExplorer.Cache with a cold cache" do
    # The mempool warmer refuses to run until zebrad reaches the tip, so during
    # a resync these keys stay unset and every {:ok, v} match used to succeed
    # with nil: length(nil) took down the home page.
    setup do
      {:ok, _} = Application.ensure_all_started(:cachex)
      name = :"cache_test_#{System.unique_integer([:positive])}"
      {:ok, _pid} = Cachex.start_link(name)
      %{cache: name}
    end

    test "a missing key reports an error instead of {:ok, nil}", %{cache: c} do
      assert ZcashExplorer.Cache.fetch("raw_mempool", c) == {:error, :missing}
    end

    test "get/3 falls back to the default", %{cache: c} do
      assert ZcashExplorer.Cache.get("raw_mempool", [], c) == []
      assert length(ZcashExplorer.Cache.get("raw_mempool", [], c)) == 0
      assert ZcashExplorer.Cache.get("metrics", %{}, c)["blocks"] == nil
    end

    test "field/3 is nil rather than a MatchError", %{cache: c} do
      assert ZcashExplorer.Cache.field("info", "build", c) == nil
    end

    test "a warmed key still comes back", %{cache: c} do
      Cachex.put(c, "metrics", %{"blocks" => 42})
      assert ZcashExplorer.Cache.fetch("metrics", c) == {:ok, %{"blocks" => 42}}
      assert ZcashExplorer.Cache.get("metrics", %{}, c)["blocks"] == 42
      assert ZcashExplorer.Cache.field("metrics", "blocks", c) == 42
    end
  end

  describe "Cachex.fetch stampede protection for /blocks" do
    setup do
      {:ok, _} = Application.ensure_all_started(:cachex)
      name = :"blocks_cache_#{System.unique_integer([:positive])}"
      {:ok, _pid} = Cachex.start_link(name)
      %{cache: name}
    end

    test "concurrent callers compute the value once", %{cache: c} do
      me = self()

      run = fn ->
        Cachex.fetch(c, "k", fn ->
          send(me, :computed)
          Process.sleep(50)
          {:commit, [:header]}
        end)
      end

      results = 1..10 |> Enum.map(fn _ -> Task.async(run) end) |> Enum.map(&Task.await/1)

      assert Enum.all?(results, fn {tag, v} -> tag in [:ok, :commit] and v == [:header] end)
      # One :computed message: the courier collapses the other nine.
      assert_received :computed
      refute_received :computed
    end

    test "the ttl is set on commit and does not slide on later hits", %{cache: c} do
      {:commit, _} = Cachex.fetch(c, "k", fn -> {:commit, [:header]} end)
      Cachex.expire(c, "k", :timer.seconds(15))
      {:ok, first} = Cachex.ttl(c, "k")

      Process.sleep(30)
      # A hit returns {:ok, _}, which is the branch that must NOT re-arm the ttl.
      assert {:ok, [:header]} = Cachex.fetch(c, "k", fn -> {:commit, [:other]} end)
      {:ok, second} = Cachex.ttl(c, "k")

      assert second < first, "el ttl se deslizo: #{second} >= #{first}"
    end
  end
end
