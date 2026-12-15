defmodule ZcashExplorer.Format do
  @moduledoc """
  Formatting for values the node hands over as integers: zats, unix seconds
  and bytes. Stdlib only (it replaced Timex and Sizeable).
  """

  @doc "Unix seconds as `2026-12-14 02:11:33`, in UTC."
  def datetime(unix) when is_integer(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%Y-%m-%d %H:%M:%S")

  @doc "Seconds as `36 s`, `4 min`, `2 h` or `3 d`. A negative span (clock skew) is `0 s`."
  def age(s) when is_integer(s) and s < 60, do: "#{max(s, 0)} s"
  def age(s) when is_integer(s) and s < 3_600, do: "#{div(s, 60)} min"
  def age(s) when is_integer(s) and s < 86_400, do: "#{div(s, 3_600)} h"
  def age(s) when is_integer(s), do: "#{div(s, 86_400)} d"

  @doc "Bytes as gigabytes with one decimal (1 GB = 10^9 B): `284.7 GB`."
  def gb(bytes) when is_integer(bytes),
    do: :erlang.float_to_binary(bytes / 1.0e9, decimals: 1) <> " GB"

  @doc "Zats as a plain ZEC decimal with 8 places: `1709444599826601` is `17094445.99826601`."
  def zec_plain(zat) when is_integer(zat) do
    sign = if zat < 0, do: "-", else: ""
    zat = abs(zat)
    "#{sign}#{div(zat, 100_000_000)}." <> String.pad_leading("#{rem(zat, 100_000_000)}", 8, "0")
  end
end
