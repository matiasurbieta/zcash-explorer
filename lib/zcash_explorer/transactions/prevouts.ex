defmodule ZcashExplorer.Transactions.Prevouts do
  @moduledoc """
  Fills in each transparent input's address and value.

  Zebra's getrawtransaction never populates vin[].address/vin[].value (unlike
  zcashd's insight-indexed RPC), so each spent output is resolved by fetching
  its funding transaction. Inputs are resolved concurrently: one at a time, a
  60-input transaction made the slowest tx pages.

  Only the funding transaction's outputs are cached. They are fixed by its txid,
  so a reorg can move the transaction but never change them, and they are a
  fraction of the full transaction with its raw hex.
  """

  @concurrency 8
  @timeout 12_000

  def enrich(%Zcashex.Transaction{vin: vin} = tx) do
    enriched =
      vin
      |> Task.async_stream(&enrich_input/1,
        max_concurrency: @concurrency,
        timeout: @timeout,
        on_timeout: :kill_task
      )
      |> Enum.zip_with(vin, fn
        {:ok, input}, _original -> input
        _timeout, original -> original
      end)

    %{tx | vin: enriched}
  end

  defp enrich_input(%Zcashex.VInTX{address: address, value: value} = input)
       when not is_nil(address) and not is_nil(value) do
    input
  end

  defp enrich_input(%Zcashex.VInTX{txid: txid, vout: n} = input)
       when is_binary(txid) and is_integer(n) do
    case Enum.find(outputs(txid), &(&1["n"] == n)) do
      %{"value" => value} = output ->
        address = output |> get_in(["scriptPubKey", "addresses"]) |> List.wrap() |> List.first()
        %{input | value: value, address: address}

      _ ->
        input
    end
  end

  defp enrich_input(input), do: input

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
