defmodule ZcashExplorerWeb.CrashRegressionTest do
  @moduledoc """
  Covers the shapes that produced 500s in production: transactions whose
  pool guards matched no clause, and a shielded coinbase with no payout
  address.
  """
  use ExUnit.Case, async: true

  alias ZcashExplorerWeb.{BlockView, TransactionView}

  describe "pool helpers fall through instead of raising" do
    # Real shape of mainnet tx
    # 6f84eb33a16020bf226fd71c85556428c84a65d480e84eac2d8a6868b6beca0a as zebrad
    # returns it: shielded spends AND outputs with valueBalance exactly 0, which
    # matched no guard of the old per-shape helpers (they required
    # valueBalance > 0 or < 0). The fee itself now comes from Transactions.Fee.
    @unhandled %{
      vjoinsplit: [],
      vin: [%{value: 3.3564e-4}],
      vout: [%{value: 8.564e-5}],
      vShieldedSpend: [%{}],
      vShieldedOutput: [%{}],
      valueBalance: 0.0,
      version: 5,
      orchard: %{actions: [], valueBalance: 0.0},
      ironwood: nil
    }

    test "get_shielded_pool_label/1" do
      assert is_binary(TransactionView.get_shielded_pool_label(@unhandled))
    end

    test "get_shielded_pool_value/1 stays formattable" do
      value = TransactionView.get_shielded_pool_value(@unhandled)
      assert is_number(value)
      assert is_binary(TransactionView.format_zec(value))
    end
  end

  describe "mined_by/1" do
    test "returns nil for a coinbase with no transparent payout" do
      coinbase = %{
        vin: [%{coinbase: "0332243300"}],
        vout: [%{scriptPubKey: %{addresses: nil}}]
      }

      assert BlockView.mined_by([coinbase]) == nil
    end

    test "returns nil rather than raising on an empty block" do
      assert BlockView.mined_by([]) == nil
      assert BlockView.mined_by(nil) == nil
    end

    test "still reads the address when there is one" do
      coinbase = %{
        vin: [%{coinbase: "0332243300"}],
        vout: [%{scriptPubKey: %{addresses: ["t1abc"]}}]
      }

      assert BlockView.mined_by([coinbase]) == "t1abc"
    end
  end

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
