defmodule ZcashExplorerWeb.ShedTest do
  # Not async: the limit is VM-wide and would shed other tests' requests.
  use ExUnit.Case, async: false
  import Plug.Conn
  import Plug.Test

  alias ZcashExplorerWeb.ApiController
  alias ZcashExplorerWeb.Plugs.Shed

  setup do
    # Another module's test may have filled the history slots a moment ago.
    :persistent_term.erase({Shed, :pressed})

    on_exit(fn ->
      :persistent_term.erase(Shed)
      :persistent_term.erase({Shed, :collected})
      :persistent_term.erase({Shed, :pressed})
      Application.delete_env(:zcash_explorer, :pow_requests)
    end)
  end

  # Through nginx, which sets x-real-ip on every request it forwards.
  defp browser(method \\ :get, path \\ "/blocks"),
    do: method |> conn(path) |> put_req_header("x-real-ip", "203.0.113.9")

  test "hammered, a browser solves a proof of work once and then goes through" do
    Application.put_env(:zcash_explorer, :pow_requests, 0)

    conn = Shed.call(browser(), [])
    assert conn.halted and conn.status == 503
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert conn.resp_body =~ ~s(<script src="/js/pow.js" data-c=")
    [_, token] = Regex.run(~r/data-c="([^"]+)"/, conn.resp_body)

    nonce =
      Enum.find(0..10_000_000, fn n ->
        match?(<<0::14, _::bitstring>>, :crypto.hash(:sha256, "#{token}:#{n}"))
      end)

    refute Shed.call(put_req_cookie(browser(), "zx_pow", "#{token}:#{nonce}"), []).halted
    # A pass this explorer did not sign is no pass.
    assert Shed.call(put_req_cookie(browser(), "zx_pow", "x#{token}:#{nonce}"), []).halted
  end

  test "hammered, the API, form posts and Tor are never asked for one" do
    Application.put_env(:zcash_explorer, :pow_requests, 0)

    refute Shed.call(browser(:get, "/api/v1/blocks"), []).halted
    refute Shed.call(browser(:get, "/transactions/ab/raw"), []).halted
    # The page's script fetches the status strip without cookies, so with no pass.
    refute Shed.call(browser(:get, "/strip"), []).halted
    refute Shed.call(browser(:post, "/broadcast"), []).halted
    # No x-real-ip: it came straight to the app, as Tor does.
    refute Shed.call(conn(:get, "/blocks"), []).halted
  end

  test "hammered, the hosts' own monitors are never asked for one; the internet is" do
    Application.put_env(:zcash_explorer, :pow_requests, 0)
    from = &(conn(:get, "/") |> put_req_header("x-real-ip", &1) |> Shed.call([]))

    # Uptime Kuma, from a Docker network on host A; loopback; private v6.
    for ip <- ~w(172.18.0.2 10.0.0.5 192.168.1.4 127.0.0.1 ::1 fd00::7),
        do: refute(from.(ip).halted, ip)

    for ip <- ~w(203.0.113.9 172.32.0.1 2001:db8::1), do: assert(from.(ip).halted, ip)
  end

  test "not hammered, nobody is asked" do
    Application.put_env(:zcash_explorer, :pow_requests, 1_000_000_000)
    refute Shed.call(browser(), []).halted
  end

  test "once a history is turned away for want of a slot, every page asks for a minute" do
    Application.put_env(:zcash_explorer, :pow_requests, 1_000_000_000)
    parent = self()

    holders =
      for _ <- 1..4 do
        spawn(fn ->
          {:ok, _} = Registry.register(ZcashExplorer.Busy, :history, nil)
          send(parent, :holding)
          receive do: (:go -> :ok)
        end)
      end

    for _ <- holders, do: assert_receive(:holding)
    refute Shed.call(browser(:get, "/"), []).halted
    assert ZcashExplorerWeb.AddressController.busy?()
    for pid <- holders, do: send(pid, :go)

    for path <- ~w(/ /blocks /address/t1x), do: assert(Shed.call(browser(:get, path), []).halted)
    refute Shed.call(browser(:get, "/api/v1/blocks"), []).halted
  end

  test "a request that holds over an eighth of the limit is killed, alone, binaries counted" do
    # An eighth of this limit is 20 MB.
    :persistent_term.put(Shed, 160_000_000)

    request = fn work ->
      spawn_monitor(fn ->
        Shed.call(conn(:get, "/address/t1"), [])
        work.()
      end)
    end

    ExUnit.CaptureLog.capture_log(fn ->
      {_, ref} = request.(fn -> 1 |> :lists.seq(10_000_000) |> length() end)
      assert_receive {:DOWN, ^ref, :process, _, :killed}, 10_000

      # A node's answer is an off-heap binary: 30 MB of them, held.
      {_, ref} =
        request.(fn ->
          answer = :binary.copy("x", 30_000_000)
          :erlang.garbage_collect()
          byte_size(answer)
        end)

      assert_receive {:DOWN, ^ref, :process, _, :killed}, 10_000
      # The VM reports the kill through logger_proxy: wait for it inside the capture.
      :sys.get_state(:logger_proxy)
    end)

    {_, ref} = request.(fn -> 1 |> :lists.seq(100_000) |> length() end)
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
