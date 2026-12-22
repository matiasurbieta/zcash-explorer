defmodule ZcashExplorer.CacheBound do
  @moduledoc """
  Keeps :app_cache under 10,000 entries and an eighth of the container's
  memory limit: every 5 s, while it is over either, the least recently
  written tenth is dropped.

  Cachex 3.4's LRW policy did this on every write and every fetch, hits
  included, each one a message carrying a copy of the value to one process.
  Under an address crawl that process fell 2,000 messages behind and held
  1.8 GB, and host B was killed at its 4 GB limit three times on Dec 22.
  """
  use Task, restart: :permanent

  alias ZcashExplorerWeb.Plugs.Shed

  @every 5_000
  @rows 10_000

  def start_link(_arg), do: Task.start_link(&loop/0)

  defp loop do
    Process.sleep(@every)
    trim(:app_cache, @rows, if(limit = Shed.limit(), do: div(limit, 8)))
    loop()
  end

  @doc "Drops `cache`'s least recently written tenth until it holds at most `rows` entries and `bytes` (nil: any)."
  def trim(cache, rows, bytes) do
    size = :ets.info(cache, :size)

    over_bytes? =
      bytes != nil and :ets.info(cache, :memory) * :erlang.system_info(:wordsize) > bytes

    if size > 0 and (size > rows or over_bytes?) do
      # Cachex's entry record: {:entry, key, touched, ttl, value}.
      cache
      |> :ets.select([{{:entry, :"$1", :"$2", :_, :_}, [], [{{:"$2", :"$1"}}]}])
      |> Enum.sort()
      |> Enum.take(div(size, 10) + 1)
      |> Enum.each(fn {_touched, key} -> :ets.delete(cache, key) end)

      trim(cache, rows, bytes)
    else
      :ok
    end
  end
end
