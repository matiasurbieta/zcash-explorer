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

  test "gb/1 uses decimal gigabytes" do
    assert Format.gb(284_684_833_115) == "284.7 GB"
  end

  test "zec_plain/1 keeps all 8 decimals and the sign" do
    assert Format.zec_plain(1_709_444_599_826_601) == "17094445.99826601"
    assert Format.zec_plain(7_000_000_000) == "70.00000000"
    assert Format.zec_plain(4_166_666) == "0.04166666"
    assert Format.zec_plain(-49_999_992) == "-0.49999992"
  end
end
