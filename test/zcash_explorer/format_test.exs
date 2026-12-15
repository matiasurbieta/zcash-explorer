defmodule ZcashExplorer.FormatTest do
  use ExUnit.Case, async: true

  alias ZcashExplorer.Format

  test "datetime/1 prints UTC" do
    assert Format.datetime(1_797_215_493) == "2026-12-14 02:31:33"
  end

  test "age/1" do
    assert Format.age(-3) == "0 s"
    assert Format.age(36) == "36 s"
    assert Format.age(240) == "4 min"
    assert Format.age(7_300) == "2 h"
    assert Format.age(3 * 86_400 + 5) == "3 d"
  end

  test "int/1 separates thousands" do
    assert Format.int(0) == "0"
    assert Format.int(999) == "999"
    assert Format.int(1_000) == "1,000"
    assert Format.int(3_674_520) == "3,674,520"
  end

  test "kb/1 uses decimal kilobytes, rounded to a tenth" do
    assert Format.kb(53_925) == "53.9 kB"
    assert Format.kb(53_950) == "54.0 kB"
    assert Format.kb(250) == "0.3 kB"
    assert Format.kb(2_000_000) == "2,000.0 kB"
  end

  test "percent/2 rounds to 2 decimals without floats" do
    assert Format.percent(493_196_422_302_701, 1_709_444_599_826_601) == "28.85%"
    assert Format.percent(1, 3) == "33.33%"
    assert Format.percent(2, 3) == "66.67%"
    assert Format.percent(1, 20) == "5.00%"
    assert Format.percent(0, 7) == "0.00%"
  end

  test "gb/1 uses decimal gigabytes" do
    assert Format.gb(284_684_833_115) == "284.7 GB"
  end

  test "date/1 prints the UTC date" do
    assert Format.date(1_529_971_200) == "Jun 26, 2018"
    assert Format.date(1_797_215_493) == "Dec 14, 2026"
  end

  test "zec/1 splits off the trailing zeros, with U+2212 for a minus" do
    assert Format.zec(156_250_000) == {"1.5625", "0000"}
    assert Format.zec(26_041_666) == {"0.26041666", ""}
    assert Format.zec(7_000_000_000) == {"70.", "00000000"}
    assert Format.zec(-49_999_990) == {"−0.4999999", "0"}
  end

  test "zec_plain/1 keeps all 8 decimals and the sign" do
    assert Format.zec_plain(1_709_444_599_826_601) == "17094445.99826601"
    assert Format.zec_plain(7_000_000_000) == "70.00000000"
    assert Format.zec_plain(4_166_666) == "0.04166666"
    assert Format.zec_plain(-49_999_992) == "-0.49999992"
  end
end
