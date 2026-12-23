defmodule ZcashExplorerWeb.Plugs.Shed do
  @moduledoc """
  What the explorer does when overwhelmed. While the VM holds more than half
  its container's memory limit, it answers 503 at once, so the requests
  already running can finish instead of the kernel killing the whole
  explorer. While it is hammered with requests, or turns address histories
  away, a browser must first solve a small proof of work (below).

  On Dec 21-22 a crawler sent testnet up to ~370 requests a second (ten
  clients sent 97% of them) and the explorer was killed at its 2 GB limit
  three times in 45 minutes, answering 502 for a minute or two each time.
  """
  import Plug.Conn

  # cgroup v2 (host A) and v1 (host B, AlmaLinux 8).
  @files ["/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes"]

  def init(opts), do: opts

  def call(conn, _opts) do
    limit = limit()
    cap(limit)
    hammered? = hammered?() or pressed?()

    cond do
      over?(limit) and over_after_collecting?(limit) ->
        conn |> not_now() |> send_resp(503, "Busy, try again in a minute.") |> halt()

      hammered? and challenge?(conn) ->
        token = Phoenix.Token.sign(ZcashExplorerWeb.Endpoint, "pow", nil)

        conn
        |> not_now()
        |> put_resp_content_type("text/html")
        |> send_resp(503, page(token))
        |> halt()

      true ->
        conn
    end
  end

  defp not_now(conn) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("retry-after", "30")
  end

  # Hammered: past :pow_requests (200) in this explorer's current or last 10
  # seconds. Mainnet's day on Dec 22: a median of 10, 162 at most, except a
  # Chrome/131 crawler's 436; testnet's crawl sent 4,569. Then a browser
  # without a pass must find a hash first (~16,000 SHA-256, about a second),
  # which a crawler that runs no JavaScript never does. A pass lasts an hour.
  @window 10
  @bits 14
  @pass_age 3600

  defp hammered? do
    counts = atomics(:requests, 3)
    window = div(System.os_time(:second), @window)
    seen = :atomics.get(counts, 1)

    if seen != window and :atomics.compare_exchange(counts, 1, seen, window) == :ok do
      last = :atomics.exchange(counts, 2, 0)
      :atomics.put(counts, 3, if(seen == window - 1, do: last, else: 0))
    end

    max(:atomics.add_get(counts, 2, 1), :atomics.get(counts, 3)) >
      Application.get_env(:zcash_explorer, :pow_requests, 200)
  end

  # Or pressed: an address history was turned away for want of a slot in the
  # last minute. From Dec 22 11:45 to Dec 23 14:50 a crawler on ~5,000 IPs, one
  # or two requests each, never passed the request count but kept the history
  # slots full: 5,848 address pages answered busy, 4,697 of them to it.
  @pressed_for 60

  @doc "Notes that a history was turned away (AddressController.busy?/0)."
  def pressed, do: :atomics.put(atomics(:pressed, 1), 1, System.os_time(:second))

  defp pressed?,
    do: System.os_time(:second) - :atomics.get(atomics(:pressed, 1), 1) < @pressed_for

  # Never the API (its clients run no page), the status strip (app.js fetches
  # it without cookies), a form post, or a request that did not come through
  # nginx from the internet. nginx sets x-real-ip on all it forwards: Tor
  # reaches the app directly, and many browse it without JavaScript; Uptime
  # Kuma comes from a Docker network on host A, and its two challenged checks
  # on Dec 22-23 each counted as the explorer being down.
  defp challenge?(%{method: "GET", request_path: path} = conn) do
    not String.starts_with?(path, "/api/") and not String.ends_with?(path, "/raw") and
      path != "/strip" and internet?(get_req_header(conn, "x-real-ip")) and not passed?(conn)
  end

  defp challenge?(_conn), do: false

  defp internet?([ip]) do
    case :inet.parse_address(String.to_charlist(ip)) do
      {:ok, {a, b, _, _}} ->
        a not in [10, 127] and {a, b} != {192, 168} and not (a == 172 and b in 16..31)

      {:ok, {a, _, _, _, _, _, _, _} = v6} ->
        v6 != {0, 0, 0, 0, 0, 0, 0, 1} and a not in 0xFC00..0xFDFF

      {:error, _} ->
        false
    end
  end

  defp internet?(_none), do: false

  # The cookie is "token:nonce": a token this explorer signed within the hour
  # and a nonce whose SHA-256 of the whole value starts with @bits zero bits.
  defp passed?(conn) do
    with %{"zx_pow" => pass} <- fetch_cookies(conn).req_cookies,
         [token, _nonce] <- String.split(pass, ":", parts: 2),
         {:ok, _} <-
           Phoenix.Token.verify(ZcashExplorerWeb.Endpoint, "pow", token, max_age: @pass_age),
         <<0::size(@bits), _::bitstring>> <- :crypto.hash(:sha256, pass) do
      true
    else
      _no_pass -> false
    end
  end

  # The CSP allows no inline script: the work is /js/pow.js, which Plug.Static
  # serves before this plug, so it is never asked for a pass itself.
  defp page(token) do
    """
    <!DOCTYPE html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex"><title>One moment · Zcash Explorer</title>
    <style>body{font:16px/1.5 system-ui,sans-serif;max-width:34rem;margin:18vh auto;padding:0 20px}</style></head>
    <body><h1>One moment</h1>
    <p>The explorer is getting more requests than it can answer. Your browser is doing a small calculation to show it is not a bot; this page loads by itself in a second or two, and you will not be asked again for an hour.</p>
    <noscript><p>This check needs JavaScript. Without it, try again in a few minutes.</p></noscript>
    <script src="/js/pow.js" data-c="#{token}" data-bits="#{@bits}" data-age="#{@pass_age}"></script>
    </body></html>
    """
  end

  # Refusing new requests cannot stop one already running: on Dec 22 a single
  # testnet address page grew to 1.8 GB and the explorer swapped for minutes.
  # So a request may hold an eighth of the limit, the node's answers it holds
  # included; past that it alone is killed. A quarter let four address
  # histories (AddressController.busy_max/1) fill the limit, and the cache
  # holds ~1 GB more: host B was killed at 4 GB twice on Dec 22 afternoon.
  @doc "Caps the calling process as a request is (work a request hands to another process)."
  def cap, do: cap(limit())

  defp cap(nil), do: :ok

  defp cap(limit) do
    words = div(limit, 8 * :erlang.system_info(:wordsize))

    Process.flag(:max_heap_size, %{
      size: words,
      kill: true,
      error_logger: true,
      include_shared_binaries: true
    })
  end

  @doc false
  def over?(nil), do: false
  def over?(limit), do: :erlang.memory(:total) > div(limit, 2)

  # An idle process keeps the heap it grew to until it collects again. On
  # Dec 22 Cachex's LRW hook, which is sent a copy of every value written,
  # sat on 2.2 GB after a burst and host B answered everything 503 for five
  # minutes. So collect every process before refusing, once per 10 seconds.
  defp over_after_collecting?(limit) do
    clock = atomics(:collected, 1)
    last = :atomics.get(clock, 1)
    now = System.os_time(:second)

    if now - last >= 10 and :atomics.compare_exchange(clock, 1, last, now) == :ok do
      Enum.each(Process.list(), &:erlang.garbage_collect/1)
    end

    over?(limit)
  end

  # Made once, shared by every request.
  defp atomics(name, size) do
    case :persistent_term.get({__MODULE__, name}, nil) do
      nil ->
        ref = :atomics.new(size, [])
        :persistent_term.put({__MODULE__, name}, ref)
        ref

      ref ->
        ref
    end
  end

  @doc false
  # Read once; nil without a limit (a laptop, a test).
  def limit do
    case :persistent_term.get(__MODULE__, :unread) do
      :unread ->
        limit = Enum.find_value(@files, &parse(File.read(&1)))
        :persistent_term.put(__MODULE__, limit)
        limit

      limit ->
        limit
    end
  end

  @doc false
  # v2 says "max" and v1 a number near 2^63 when there is no limit.
  def parse({:ok, text}) do
    case Integer.parse(String.trim(text)) do
      {bytes, ""} when bytes < 1_000_000_000_000 -> bytes
      _no_limit -> nil
    end
  end

  def parse(_unreadable), do: nil
end
