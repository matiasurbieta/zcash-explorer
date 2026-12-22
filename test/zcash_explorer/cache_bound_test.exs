defmodule ZcashExplorer.CacheBoundTest do
  use ExUnit.Case, async: true
  import Cachex.Spec

  alias ZcashExplorer.CacheBound

  test "no process is sent a copy of each value :app_cache stores or serves" do
    {:ok, cache} = Cachex.inspect(:app_cache, :cache)
    assert cache(cache, :hooks) == hooks(pre: [], post: [])
  end

  test "drops the least recently written entries until under the count and the bytes" do
    name = :"cache_bound_#{System.unique_integer([:positive])}"
    start_supervised!({Cachex, name: name})

    for n <- 1..30 do
      Cachex.put(name, n, n)
      Process.sleep(2)
    end

    CacheBound.trim(name, 20, nil)
    {:ok, keys} = Cachex.keys(name)
    assert length(keys) <= 20 and 30 in keys and 1 not in keys

    Cachex.put(name, :big, Enum.to_list(1..20_000))
    CacheBound.trim(name, 20, 100_000)
    {:ok, keys} = Cachex.keys(name)
    # The big entry is the newest, yet alone it is over the bytes: it goes last.
    assert keys == []
  end
end
