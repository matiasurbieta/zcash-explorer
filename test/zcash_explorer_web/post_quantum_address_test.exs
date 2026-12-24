defmodule ZcashExplorerWeb.PostQuantumAddressTest do
  @moduledoc """
  A post-quantum receiver (ZIP 273) looked up by its lookup string, which
  zebra 8.0 indexes as it does a transparent address, against the production
  node's recorded answers for NU8's first one: 5 transactions, 440,000 zats
  received, 50,000 left in one coin.
  """
  use ZcashExplorerWeb.ConnCase, async: false

  alias ZcashExplorerWeb.StubNode

  @fixture Path.expand("../fixtures/address", __DIR__)
           |> Path.join(
             "tu1nhepqlw24fdwztvsu3n8588pxx2lcq3pw7mw4ergdn8xpe7mg8um8klujuk380jm6yzmajmhydt9nnd0ayc03d53.json"
           )
           |> File.read!()
           |> Jason.decode!()
  @addr @fixture["address"]
  @vectors Path.expand("../fixtures/address/pq_ua_lookup_vectors.json", __DIR__)
           |> File.read!()
           |> Jason.decode!()

  defp vector(name),
    do: Enum.find(@vectors["cases"], &(&1["name"] == name and &1["network"] == "main"))["address"]

  setup do
    Cachex.clear(:app_cache)
    on_exit(fn -> Cachex.clear(:app_cache) end)
    Cachex.put(:app_cache, "metrics", %{"blocks" => @fixture["tip"]})

    funding = for {id, outs} <- @fixture["funding"], do: Map.put(outs, "txid", id)

    StubNode.serve(@fixture["txs"] ++ funding, [], nil, "No such transaction", nil, %{
      @addr => @fixture,
      # zebra takes any spelling of a lookup string, and refuses a bad one in words.
      vector("pq_expiry_height") => %{"balance" => %{"balance" => 0, "received" => 0}},
      vector("items_out_of_order") =>
        "invalid lookup string: Invalid Unified Address: Items are out of order."
    })

    :ok
  end

  defp text(html),
    do: html |> String.replace(~r/<[^>]+>/, " ") |> String.replace(~r/\s+/, " ")

  test "its lookup string gets the address page: balance, history and coins from zebra's index",
       %{conn: conn} do
    html = html_response(get(conn, "/address/#{@addr}"), 200)
    t = text(html)

    assert html =~ "<h1>Post-quantum address</h1>"
    assert html =~ "<title>Post-quantum address "
    assert t =~ "Balance 0.0005"
    assert t =~ "Received 0.0044"
    assert t =~ "Transactions 5"

    # Each row's net counts the receiver's pqvout and pqvin, and they add up to the balance.
    for net <- ~w(+0.0005 −0.0019 −0.0011 +0.001 +0.002), do: assert(t =~ net <> " ")
    assert t =~ "Unspent outputs"
    assert html =~ ~s(href="/address/#{@addr}/txs.csv")
  end

  test "search sends it to the unified-address route, which shows the same page", %{conn: conn} do
    assert redirected_to(get(conn, "/search?q=#{@addr}")) == "/ua/#{@addr}"
    assert html_response(get(conn, "/ua/#{@addr}"), 200) =~ "<h1>Post-quantum address</h1>"
  end

  test "another spelling zebra takes goes to the canonical string; one it refuses is the 404",
       %{conn: conn} do
    assert redirected_to(get(conn, "/search?q=#{String.upcase(@addr)}")) == "/ua/#{@addr}"
    # An expiry, which a lookup ignores: the canonical string drops it.
    assert redirected_to(get(conn, "/ua/#{vector("pq_expiry_height")}")) ==
             "/address/#{vector("pq_only")}"

    assert html_response(get(conn, "/ua/#{vector("items_out_of_order")}"), 404)
  end

  test "its CSV lists every transaction with its net", %{conn: conn} do
    csv = response(get(conn, "/address/#{@addr}/txs.csv"), 200)
    assert length(String.split(csv, "\r\n", trim: true)) == 6
    assert csv =~ ",Shielding,-0.00190000,Final"
  end

  test "the API answers for it as for a transparent address", %{conn: conn} do
    assert %{"balance_zat" => 50_000} = json_response(get(conn, "/api/v1/address/#{@addr}"), 200)
  end

  test "a payment address lists its post-quantum receiver, which zebra omits, beside the others",
       %{conn: conn} do
    html = html_response(get(conn, "/ua/#{StubNode.pq_ua()}"), 200)
    pq = vector("pq_only")

    assert html =~ StubNode.pq_ua_receivers()["orchard"]
    assert html =~ ~s(<a class="mono" href="/address/#{pq}">#{pq}</a>)
    assert html =~ "Post-quantum"
    assert html =~ "the post-quantum receiver read from the address"
  end
end
