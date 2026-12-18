defmodule ZcashExplorer.Format do
  @moduledoc """
  Formatting for values the node hands over as integers: zats, unix seconds
  and bytes. Stdlib only (it replaced Timex and Sizeable).
  """

  @doc "Unix seconds as `Dec 14, 2026, 02:11:33`, in UTC: a column headed UTC."
  def datetime(unix) when is_integer(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%b %-d, %Y, %H:%M:%S")

  @doc "Unix seconds as the UTC date `Jun 26, 2018`."
  def date(unix) when is_integer(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%b %-d, %Y")

  @doc "Unix seconds as `Dec 14, 2026, 02:11:33 UTC`."
  def utc(unix) when is_integer(unix), do: datetime(unix) <> " UTC"

  @doc "Unix seconds as the UTC clock time `02:38:25 UTC`."
  def clock(unix) when is_integer(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%H:%M:%S UTC")

  @doc "A hash or an address in the 4-character chunks pages print it in; the last may be shorter."
  def chunks(<<chunk::binary-4, rest::binary>>) when rest != "", do: [chunk | chunks(rest)]
  def chunks(""), do: []
  def chunks(tail) when is_binary(tail), do: [tail]

  @doc "A hash cut in the middle, as lists print it: `dfed 0591 … 1973`."
  def short_hash(hash) when is_binary(hash) do
    chunks = chunks(hash)
    Enum.join(Enum.take(chunks, 2) ++ ["…", List.last(chunks)], " ")
  end

  @doc "An address cut in the middle: `t1SWupg…tyvG9`."
  def short(text) when byte_size(text) > 15,
    do: binary_part(text, 0, 7) <> "…" <> binary_part(text, byte_size(text), -5)

  def short(text), do: text

  @doc "Seconds as `36 s`, `4 min`, `2 h` or `3 d`. A negative span (clock skew) is `0 s`."
  def age(s) when is_integer(s) and s < 60, do: "#{max(s, 0)} s"
  def age(s) when is_integer(s) and s < 3_600, do: "#{div(s, 60)} min"
  def age(s) when is_integer(s) and s < 86_400, do: "#{div(s, 3_600)} h"
  def age(s) when is_integer(s), do: "#{div(s, 86_400)} d"

  @doc "An integer with thousands separators: `3674520` is `3,674,520`."
  def int(n) when is_integer(n), do: Regex.replace(~r/\B(?=(\d{3})+$)/, "#{n}", ",")

  @doc "Bytes as kilobytes with one decimal (1 kB = 1,000 B): `53925` is `53.9 kB`."
  def kb(bytes) when is_integer(bytes) do
    tenths = div(bytes + 50, 100)
    "#{int(div(tenths, 10))}.#{rem(tenths, 10)} kB"
  end

  @doc "`part` of `whole` as a percentage, rounded in integers to `places` decimals: `28.85%`."
  def percent(part, whole, places \\ 2)
      when is_integer(part) and part >= 0 and is_integer(whole) and whole > 0 do
    scale = Integer.pow(10, places)
    units = div(part * 200 * scale + whole, whole * 2)
    frac = if places > 0, do: "." <> String.pad_leading("#{rem(units, scale)}", places, "0")
    "#{div(units, scale)}#{frac}%"
  end

  @doc "A block's difficulty (zebra's float) with 2 decimals: `113,717,857.08`."
  def difficulty(d) when is_number(d) do
    hundredths = round(d * 100)
    "#{int(div(hundredths, 100))}." <> String.pad_leading("#{rem(hundredths, 100)}", 2, "0")
  end

  @doc "Seconds of a mean or median kept in tenths: `25.2`, and `18` for 18.0."
  def secs(s) when is_number(s),
    do: (s / 1) |> :erlang.float_to_binary(decimals: 1) |> String.trim_trailing(".0")

  @doc "Bytes as gigabytes with one decimal (1 GB = 10^9 B): `284.7 GB`."
  def gb(bytes) when is_integer(bytes),
    do: :erlang.float_to_binary(bytes / 1.0e9, decimals: 1) <> " GB"

  @doc "Zats as a plain ZEC decimal with 8 places: `1709444599826601` is `17094445.99826601`."
  def zec_plain(zat) when is_integer(zat) do
    sign = if zat < 0, do: "-", else: ""
    zat = abs(zat)
    "#{sign}#{div(zat, 100_000_000)}." <> String.pad_leading("#{rem(zat, 100_000_000)}", 8, "0")
  end

  @doc "Zats as ZEC for prose and headings, without trailing zeros: `7000000000` is `70`."
  def zec_short(zat) when is_integer(zat),
    do: zat |> zec() |> elem(0) |> String.trim_trailing(".")

  @doc "Unix seconds as the UTC weekday and date `Mon, Dec 14, 2026`."
  def day(unix) when is_integer(unix),
    do: unix |> DateTime.from_unix!() |> Calendar.strftime("%a, %b %-d, %Y")

  @doc """
  Zats as ZEC with 8 decimals, split into the significant part and the trailing
  zeros pages mute: `156250000` is `{"1.5625", "0000"}`. A minus is U+2212.
  """
  def zec(zat) when is_integer(zat) do
    plain = zec_plain(abs(zat))
    significant = String.trim_trailing(plain, "0")
    sign = if zat < 0, do: "−", else: ""
    {sign <> significant, String.duplicate("0", byte_size(plain) - byte_size(significant))}
  end
end
