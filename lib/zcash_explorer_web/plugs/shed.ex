defmodule ZcashExplorerWeb.Plugs.Shed do
  @moduledoc """
  What keeps the explorer up. While the VM holds more than half its
  container's memory limit, it answers 503 at once, so the requests already
  running can finish instead of the kernel killing the whole explorer. A
  browser must solve a small proof of work before its first page, and a bot
  that says it is one waits its turn instead (below).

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

    cond do
      over?(limit) and over_after_collecting?(limit) ->
        conn |> not_now() |> send_resp(503, "Busy, try again in a minute.") |> halt()

      not challenge?(conn) ->
        conn

      lane = bot_lane(conn) ->
        if turn?(lane),
          do: conn,
          else:
            conn |> not_now() |> send_resp(503, "Crawling too fast, come back later.") |> halt()

      true ->
        token = Phoenix.Token.sign(ZcashExplorerWeb.Endpoint, "pow", nil)

        conn
        |> not_now()
        |> put_resp_content_type("text/html")
        |> send_resp(503, page(token))
        |> halt()
    end
  end

  defp not_now(conn) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("retry-after", "30")
  end

  # Without a pass a browser must find a hash first (~16,000 SHA-256, about a
  # second), which a crawler that runs no JavaScript never does. A pass lasts
  # an hour. Asked only under load, it let a crawler back in each time the
  # load passed: from Dec 22 11:45 to Dec 23 14:50 one on ~5,000 IPs, one or
  # two requests each, never looked hammered yet kept the address-history
  # slots full, and 5,848 address pages answered busy.
  @bits 14
  @pass_age 3600

  # A bot that says it is one cannot pass (it runs no JavaScript or keeps no
  # cookie), yet search engines and link previews must see pages. So it waits
  # its turn: a request every half second for each well-known bot, and one
  # more such lane shared by every other bot, whatever it calls itself (in
  # those 27 hours a whale-inflow monitor read 23,495 pages; Googlebot 315,
  # but 228 in one minute). Booked over 10 s ahead, it is told to come back.
  # ponytail: the user agent is taken at its word, so a crawler calling itself
  # Googlebot takes Googlebot's turns; check by reverse DNS if one ever does.
  @bots ~w(googlebot bingbot applebot duckduckbot yandexbot baiduspider amazonbot
           gptbot oai-searchbot claudebot perplexitybot bytespider semrushbot ahrefsbot
           telegrambot twitterbot facebookexternalhit slackbot discordbot whatsapp linkedinbot)
  @bot ~r/bot|crawl|spider|slurp|monitor|observer|facebookexternalhit|whatsapp/i
  @turn 500
  @max_wait 10_000

  defp bot_lane(conn) do
    with [ua] <- get_req_header(conn, "user-agent"), true <- ua =~ @bot do
      ua = String.downcase(ua)
      (Enum.find_index(@bots, &String.contains?(ua, &1)) || length(@bots)) + 1
    else
      _not_a_bot -> nil
    end
  end

  # Books the lane's next turn and sleeps until it; false when that is too far.
  defp turn?(lane) do
    turns = atomics(:turns, length(@bots) + 1)
    now = System.os_time(:millisecond)
    next = :atomics.get(turns, lane)
    at = max(now, next)

    cond do
      at - now > @max_wait -> false
      :atomics.compare_exchange(turns, lane, next, at + @turn) == :ok -> Process.sleep(at - now)
      true -> turn?(lane)
    end
  end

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
    <p>Crawlers ask this explorer for more than it can answer, so before your first page your browser does a small calculation to show it is not one. This page loads by itself in a second or two, and you will not be asked again for an hour.</p>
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
