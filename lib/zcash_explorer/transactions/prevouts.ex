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

  Only the funding transaction's outputs are cached. They are fixed by its txid,
  so a reorg can move the transaction but never change them, and they are a
  fraction of the full transaction with its raw hex.
  """

  @concurrency 8
  @timeout 12_000

  @doc "`outputs` maps a funding txid to its vout list; tests pass a stub."
  def enrich(%{} = tx, outputs \\ &outputs/1) do
    vin = tx["vin"] || []

    enriched =
      vin
      |> Task.async_stream(&enrich_input(&1, outputs),
        max_concurrency: @concurrency,
        timeout: @timeout,
        on_timeout: :kill_task
      )
      |> Enum.zip_with(vin, fn
        {:ok, input}, _original -> input
        _timeout, original -> original
      end)

    Map.put(tx, "vin", enriched)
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

  defp outputs(txid) do
    fallback = fn ->
      case Zcashex.getrawtransaction(txid, 1) do
        {:ok, tx} -> {:commit, Map.get(tx, "vout", [])}
        {:error, _reason} -> {:ignore, []}
      end
    end

    case Cachex.fetch(:app_cache, "vouts:" <> txid, fallback) do
      {status, outputs} when status in [:ok, :commit] and is_list(outputs) -> outputs
      _ -> []
    end
  end
end
