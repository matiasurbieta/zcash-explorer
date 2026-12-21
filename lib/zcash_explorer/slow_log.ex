defmodule ZcashExplorer.SlowLog do
  @moduledoc """
  Where a slow page spent its time, without what was looked up. Production
  logs no request paths (they held addresses, txids and queries), so these
  lines name the route pattern and the node method, never their values:

      slow request GET /address/:address 200 in 7332 ms: node 140 calls averaging 254 ms; run queue 1, load 3.20
      node call getaddresstxids 4210 ms, pool 12 busy 0 waiting (request GPJ…)
      node call getblock failed (econnrefused) after 2 ms, pool 0 busy 0 waiting (no request)

  A slow request with slow calls means the node, or the pool queue the call
  lines show, held it; with many fast calls, the page asked too much; with
  few fast calls and a long run queue, the app was short of CPU; a high load
  with neither points at the host. A node
  call made in a Task counts toward the request that started it ($callers).
  """
  require Logger

  @slow_request_ms 2_000
  @slow_call_ms 1_000

  def attach do
    :telemetry.attach_many(
      __MODULE__,
      [
        [:phoenix, :router_dispatch, :start],
        [:phoenix, :router_dispatch, :stop],
        [:phoenix, :router_dispatch, :exception],
        [:zcashex, :call, :stop]
      ],
      &__MODULE__.handle/4,
      nil
    )
  end

  @doc false
  def handle([:phoenix, :router_dispatch, :start], _, _, _) do
    Process.put(
      __MODULE__,
      {:counters.new(2, [:write_concurrency]), Logger.metadata()[:request_id]}
    )
  end

  def handle([:phoenix, :router_dispatch, event], %{duration: duration}, meta, _) do
    ms = ms(duration)

    with {ref, _id} <- Process.delete(__MODULE__), true <- ms >= @slow_request_ms do
      status = if event == :exception, do: "raised", else: meta.conn.status
      calls = :counters.get(ref, 1)
      # Calls run up to 8 at a time, so their summed time can pass the request's.
      average = if calls > 0, do: div(:counters.get(ref, 2), calls * 1000), else: 0

      Logger.warning(
        "slow request #{meta.conn.method} #{meta.route} #{status} in #{ms} ms: " <>
          "node #{calls} calls averaging #{average} ms; " <>
          "run queue #{:erlang.statistics(:total_run_queue_lengths)}, load #{load()}"
      )
    end
  end

  def handle([:zcashex, :call, :stop], %{duration: duration}, meta, _) do
    request = request()
    us = System.convert_time_unit(duration, :native, :microsecond)

    with {ref, _id} <- request do
      :counters.add(ref, 1, 1)
      :counters.add(ref, 2, us)
    end

    failed = meta[:transport_error]

    if failed || us >= @slow_call_ms * 1000 do
      what = if failed, do: " failed (#{failed}) after", else: ""

      id =
        with {_ref, id} when is_binary(id) <- request,
             do: "request #{id}",
             else: (_ -> "no request")

      Logger.warning("node call #{meta.method}#{what} #{div(us, 1000)} ms, #{pool()} (#{id})")
    end
  end

  @doc """
  `fallback` for a `Cachex.fetch/3`: Cachex runs it in a process of its own,
  and its node calls still count toward the caller's request.
  """
  def carry(fallback) do
    callers = [self() | Process.get(:"$callers", [])]

    fn ->
      Process.put(:"$callers", callers)
      fallback.()
    end
  end

  # The request this process works for: its own, or the nearest caller's.
  defp request do
    Process.get(__MODULE__) ||
      Enum.find_value(Process.get(:"$callers", []), fn pid ->
        case :erlang.process_info(pid, {:dictionary, __MODULE__}) do
          {_, {_ref, _id} = request} -> request
          _gone_or_none -> nil
        end
      end)
  end

  defp ms(native), do: System.convert_time_unit(native, :native, :millisecond)

  defp pool do
    stats = :hackney_pool.get_stats(:default)
    "pool #{stats[:in_use_count]} busy #{stats[:queue_count]} waiting"
  catch
    _, _ -> "pool unknown"
  end

  # The host's 1-minute load average (a container sees the host's).
  @doc false
  def load do
    case File.read("/proc/loadavg") do
      {:ok, text} -> text |> String.split() |> hd()
      _ -> "unknown"
    end
  end
end
