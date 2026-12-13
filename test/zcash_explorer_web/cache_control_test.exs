defmodule ZcashExplorerWeb.CacheControlTest do
  use ExUnit.Case, async: true
  import Plug.Test

  alias ZcashExplorerWeb.CacheControl

  defp header(fun), do: conn(:get, "/") |> fun.() |> Plug.Conn.get_resp_header("cache-control")

  test "data inside zebra's reorg window (99 confirmations) is cached for 15s only" do
    assert header(&CacheControl.for_confirmations(&1, 99)) == ["public, max-age=15"]
    assert header(&CacheControl.for_confirmations(&1, 1)) == ["public, max-age=15"]
  end

  test "data past the reorg window (100 confirmations) is cached for a day" do
    assert header(&CacheControl.for_confirmations(&1, 100)) == ["public, max-age=86400"]
  end

  test "a block off the best chain (confirmations -1) is not treated as final" do
    assert header(&CacheControl.for_confirmations(&1, -1)) == ["public, max-age=15"]
  end

  test "a mempool transaction (no confirmations) is cached for 5s" do
    assert header(&CacheControl.for_confirmations(&1, nil)) == ["public, max-age=5"]
  end

  test "a miss is never cached" do
    assert header(&CacheControl.no_store/1) == ["no-store"]
  end
end
