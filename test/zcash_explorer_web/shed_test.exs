defmodule ZcashExplorerWeb.ShedTest do
  # Not async: the limit is VM-wide and would shed other tests' requests.
  use ExUnit.Case, async: false
  import Plug.Test

  alias ZcashExplorerWeb.Plugs.Shed

  setup do
    on_exit(fn -> :persistent_term.erase(Shed) end)
  end

  test "the container's limit is read from either cgroup file, and no limit is none" do
    assert Shed.parse({:ok, "2147483648\n"}) == 2_147_483_648
    assert Shed.parse({:ok, "max\n"}) == nil
    assert Shed.parse({:ok, "9223372036854771712\n"}) == nil
    assert Shed.parse({:error, :enoent}) == nil
  end

  test "past half the limit a request is answered 503 at once; under it, it goes on" do
    :persistent_term.put(Shed, 1)
    conn = Shed.call(conn(:get, "/blocks"), [])
    assert conn.halted and conn.status == 503
    assert Plug.Conn.get_resp_header(conn, "retry-after") == ["30"]

    :persistent_term.put(Shed, 1_000_000_000_000)
    refute Shed.call(conn(:get, "/blocks"), []).halted

    :persistent_term.put(Shed, nil)
    refute Shed.call(conn(:get, "/blocks"), []).halted
  end
end
