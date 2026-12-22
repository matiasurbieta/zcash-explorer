defmodule ZcashExplorerWeb.Plugs.Shed do
  @moduledoc """
  Answers 503 at once while the VM holds more than half its container's
  memory limit, so the requests already running can finish instead of the
  kernel killing the whole explorer.

  On Dec 21-22 a crawler sent testnet up to ~370 requests a second (ten
  clients sent 97% of them) and the explorer was killed at its 2 GB limit
  three times in 45 minutes, answering 502 for a minute or two each time.
  """
  import Plug.Conn

  # cgroup v2 (host A) and v1 (host B, AlmaLinux 8).
  @files ["/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes"]

  def init(opts), do: opts

  def call(conn, _opts) do
    if over?(limit()) do
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("retry-after", "30")
      |> send_resp(503, "Busy, try again in a minute.")
      |> halt()
    else
      conn
    end
  end

  @doc false
  def over?(nil), do: false
  def over?(limit), do: :erlang.memory(:total) > div(limit, 2)

  # Read once; nil without a limit (a laptop, a test).
  defp limit do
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
