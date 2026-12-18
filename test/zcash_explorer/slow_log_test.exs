defmodule ZcashExplorer.SlowLogTest do
  # The log is captured from every process.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  alias ZcashExplorer.SlowLog

  defp native(ms), do: System.convert_time_unit(ms, :millisecond, :native)

  defp node_call(method, ms, failed \\ nil),
    do:
      :telemetry.execute([:zcashex, :call, :stop], %{duration: native(ms)}, %{
        method: method,
        transport_error: failed
      })

  defp dispatch(event, ms, conn),
    do:
      SlowLog.handle(
        [:phoenix, :router_dispatch, event],
        %{duration: native(ms)},
        %{
          conn: conn,
          route: "/address/:address"
        },
        nil
      )

  test "a slow request names its route and the node time of its Tasks and cache fills, never its path" do
    conn = %{Plug.Test.conn(:get, "/address/t1Secret") | status: 200}

    log =
      capture_log(fn ->
        Logger.metadata(request_id: "req-1")
        SlowLog.handle([:phoenix, :router_dispatch, :start], %{}, %{}, nil)

        Task.async(fn -> node_call("getaddresstxids", 1_500) end) |> Task.await()

        key = "slow-log-test:#{System.unique_integer()}"
        fill = SlowLog.carry(fn -> {:commit, node_call("getrawtransaction", 10)} end)
        Cachex.fetch(:app_cache, key, fill)

        dispatch(:stop, 2_500, conn)
      end)

    assert log =~
             "slow request GET /address/:address 200 in 2500 ms: node 2 calls averaging 755 ms"

    assert log =~ "node call getaddresstxids 1500 ms"
    assert log =~ "(request req-1)"
    refute log =~ "getrawtransaction"
    refute log =~ "t1Secret"
  end

  test "a fast request logs nothing" do
    conn = %{Plug.Test.conn(:get, "/") | status: 200}

    assert capture_log(fn ->
             SlowLog.handle([:phoenix, :router_dispatch, :start], %{}, %{}, nil)
             dispatch(:stop, 50, conn)
           end) == ""
  end

  test "a call that did not reach the node is logged however fast" do
    log = capture_log(fn -> node_call("getblock", 2, "econnrefused") end)

    assert log =~ "node call getblock failed (econnrefused) after 2 ms"
    assert log =~ "(no request)"
  end
end
