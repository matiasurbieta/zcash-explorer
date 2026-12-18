defmodule ZcashExplorer.Transactions.Prevouts do
  @moduledoc """
  Fills in each transparent input's address and value.

  Zebra's getrawtransaction never populates vin[].address/vin[].value (unlike
  zcashd's insight-indexed RPC), so each spent output is resolved by fetching
  its funding transaction. Inputs are resolved concurrently: one at a time, a
  60-input transaction made the slowest tx pages.

  Works on the raw RPC map and sets `address`, `value` and the integer
  `valueSat` that `Fee` needs. An input that cannot be resolved (a timeout, a
  failed fetch) is left as it was, and the fee then reads as unknown.

  Lookups stop starting after 15 seconds: a sweep of 888 inputs took 25 s
  and others passed nginx's 36 s, which then answered 504. The inputs not
  reached read "Not available" and the page is not kept for a day, so a
  reload, with the outputs already resolved cached for an hour, finishes it.

  Only the funding transaction's outputs are cached. They are fixed by its txid,
  so a reorg can move the transaction but never change them, and they are a
  fraction of the full transaction with its raw hex.
  """

  alias ZcashExplorer.Transactions.Kind

  @concurrency 8
  @timeout 12_000
  @budget 15_000

  @doc """
  `outputs` maps a funding txid to its outputs (vout, then pqvout); tests
  pass a stub, and a shorter `budget` in ms.
  """
  def enrich(%{} = tx, outputs \\ &outputs/1, budget \\ @budget) do
    deadline = System.monotonic_time(:millisecond) + budget
    tx = Map.put(tx, "vin", resolve(tx["vin"] || [], outputs, deadline))
    # Post-quantum inputs (v7, ZIP 273) spend a pqvout, whose n follows the vout numbering.
    if pqvin = tx["pqvin"], do: Map.put(tx, "pqvin", resolve(pqvin, outputs, deadline)), else: tx
  end

  defp resolve(inputs, outputs, deadline) do
    inputs
    |> Task.async_stream(
      fn input ->
        if System.monotonic_time(:millisecond) < deadline,
          do: enrich_input(input, outputs),
          else: input
      end,
      max_concurrency: @concurrency,
      timeout: @timeout,
      on_timeout: :kill_task
    )
    |> Enum.zip_with(inputs, fn
      {:ok, input}, _original -> input
      _timeout, original -> original
    end)
  end

  defp enrich_input(%{"txid" => txid, "vout" => n} = input, outputs)
       when is_binary(txid) and is_integer(n) do
    case Enum.find(outputs.(txid), &(&1["n"] == n)) do
      %{"value" => value} = output ->
        address = output |> get_in(["scriptPubKey", "addresses"]) |> List.wrap() |> List.first()
        zat = output["valueZat"] || round(value * 100_000_000)
        Map.merge(input, %{"address" => address, "value" => value, "valueSat" => zat})

      _ ->
        input
    end
  end

  defp enrich_input(input, _outputs), do: input

  @doc """
  The outputs of funding transaction `txid`, kept for an hour: only what an
  input needs from each (n, value, address). Whole outputs, with their
  scripts, filled the cache with a gigabyte in two hours.
  """
  def outputs(txid) do
    fallback = fn ->
      case Zcashex.getrawtransaction(txid, 1) do
        {:ok, tx} -> {:commit, Enum.map(Kind.outputs(tx), &slim/1)}
        {:error, _reason} -> {:ignore, []}
      end
    end

    case Cachex.fetch(:app_cache, "vouts:" <> txid, ZcashExplorer.SlowLog.carry(fallback)) do
      {status, outputs} when status in [:ok, :commit] and is_list(outputs) -> outputs
      _ -> []
    end
  end

  defp slim(output) do
    output
    |> Map.take(["n", "value", "valueZat"])
    |> Map.put("scriptPubKey", %{"addresses" => get_in(output, ["scriptPubKey", "addresses"])})
  end
end
