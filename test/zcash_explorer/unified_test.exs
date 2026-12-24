defmodule ZcashExplorer.Addresses.UnifiedTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Addresses.Unified
  alias ZcashExplorerWeb.StubNode

  # zebra 8.0.1's own vectors (zebra-chain/src/transparent/pq_address), written
  # by an encoder independent of zebra's parser.
  @vectors Path.expand("../fixtures/address/pq_ua_lookup_vectors.json", __DIR__)
           |> File.read!()
           |> Jason.decode!()
  @cases for c <- @vectors["cases"], c["network"] in ["main", "test"], do: c

  defp case!(name, network),
    do: Enum.find(@cases, &(&1["name"] == name and &1["network"] == network))["address"]

  test "BLAKE2b is RFC 7693's, at every block boundary" do
    for n <- [0, 1, 127, 128, 129, 256, 300] do
      msg = :crypto.strong_rand_bytes(n)
      assert Unified.blake2b(msg, 64, <<0::128>>) == :crypto.hash(:blake2b, msg)
    end
  end

  test "every spelling zebra looks up names its receiver's canonical string" do
    eligible = for c <- @cases, c["lookup_eligible"], do: c
    assert length(eligible) == 13

    for c <- eligible,
        do:
          assert(
            {c["name"], Unified.pq_receiver(c["address"])} == {c["name"], {:only, c["canonical"]}}
          )
  end

  test "a payment address names its post-quantum receiver beside the others" do
    for net <- ["main", "test"] do
      assert Unified.pq_receiver(case!("orchard_and_pq", net)) ==
               {:beside, case!("pq_only", net)}
    end
  end

  test "only a tu address can hold one: zu, u and anything else hold none" do
    for name <- ~w(pq_in_zu orchard_and_pq_in_zu orchard_and_pq_revision_0 pq_only_revision_0 tpq
                   orchard_and_unknown_receiver bad_checksum mixed_case) do
      assert Unified.pq_receiver(case!(name, "main")) == nil, name
    end

    assert Unified.pq_receiver(StubNode.ua()) == nil
    assert Unified.pq_receiver("t1MYuafbgYXktkNAJAPKLhh1yt5j5CZ7kvD") == nil
    assert Unified.pq_receiver("tu1") == nil
  end

  test "a pqvout's lookup string is the receiver's, on the explorer's network" do
    out = %{"scheme" => 1, "commitment" => String.duplicate("00", 32)}
    assert Unified.lookup(out, "mainnet") == @vectors["probe"]["main"]
    assert Unified.lookup(out, "testnet") == @vectors["probe"]["test"]
    assert Unified.lookup(%{"n" => 0}, "mainnet") == nil
  end
end
