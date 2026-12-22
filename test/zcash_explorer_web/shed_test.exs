defmodule ZcashExplorerWeb.ShedTest do
  # Not async: the limit is VM-wide and would shed other tests' requests.
  use ExUnit.Case, async: false
  import Plug.Test

  alias ZcashExplorerWeb.ApiController
  alias ZcashExplorerWeb.Plugs.Shed

  setup do
    on_exit(fn ->
      :persistent_term.erase(Shed)
      :persistent_term.erase({Shed, :collected})
    end)
  end

  test "a request that grows past a quarter of the limit is killed, alone" do
    # A quarter of this limit is 40 MB.
    :persistent_term.put(Shed, 160_000_000)

    request = fn elements ->
      spawn_monitor(fn ->
        Shed.call(conn(:get, "/address/t1"), [])
        1 |> :lists.seq(elements) |> length()
      end)
    end

    ExUnit.CaptureLog.capture_log(fn ->
      {_, ref} = request.(10_000_000)
      assert_receive {:DOWN, ^ref, :process, _, :killed}, 10_000
    end)

    {_, ref} = request.(100_000)
    assert_receive {:DOWN, ^ref, :process, _, :normal}, 10_000
  end

  test "work shared through the cache is capped too, and its kill is an error" do
    :persistent_term.put(Shed, 160_000_000)
    big = fn -> {:ok, 1 |> :lists.seq(10_000_000) |> length()} end

    ExUnit.CaptureLog.capture_log(fn ->
      assert ApiController.shared("shed-test-big", big) == {:error, :too_big}
    end)

    assert ApiController.shared("shed-test-small", fn -> {:ok, 1} end) == {:ok, 1}
  end

  test "an idle process's leftover heap is collected, not counted as load" do
    test = self()

    idle =
      spawn(fn ->
        # Grow the heap to well over 100 MB, drop it, then sit idle.
        1 |> :lists.seq(10_000_000) |> length()
        send(test, :grown)

        receive do
          :stop -> :ok
        end
      end)

    assert_receive :grown, 10_000
    held = :erlang.memory(:total)
    # Half the limit sits 50 MB under what the VM holds before collecting.
    :persistent_term.put(Shed, 2 * (held - 50_000_000))

    refute Shed.call(conn(:get, "/blocks"), []).halted
    assert {:memory, bytes} = Process.info(idle, :memory)
    assert bytes < 1_000_000
    send(idle, :stop)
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
