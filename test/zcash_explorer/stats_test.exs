defmodule ZcashExplorer.Blocks.StatsTest do
  # Each test starts a store of its own (its name is its ETS table); the
  # application's is left alone.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  @moduletag :capture_log

  alias ZcashExplorer.Blocks.Stats

  @day 3_456

  # A chain is height => hash; a fork from `fork_from` carries another tag,
  # so its blocks link to other parents (as in recent_blocks_test).
  defp hash(h, fork_from),
    do: if(fork_from && h >= fork_from, do: "b#{h}", else: "a#{h}")

  # RecentBlocks' slim block: 25 s apart, 1,000 B, a coinbase and, every
  # fourth block, a fully shielded transaction.
  defp block(h, fork_from) do
    %{
      "height" => h,
      "hash" => hash(h, fork_from),
      "previousblockhash" => hash(h - 1, fork_from),
      "time" => 1_797_000_000 + h * 25,
      "size" => 1_000,
      "kinds" => if(rem(h, 4) == 0, do: %{coinbase: 1, fully: 1}, else: %{coinbase: 1})
    }
  end

  # RecentBlocks' window at `tip`, newest first.
  defp window(tip, fork_from \\ nil), do: for(h <- tip..(tip - 20)//-1, do: block(h, fork_from))

  # getblock(h, 2) as the backfill asks for it: every height asked is sent
  # to the test, and `running` counts the calls in flight.
  defp fetcher(fork_from \\ nil) do
    test = self()
    running = :counters.new(1, [])

    fn h ->
      :counters.add(running, 1, 1)
      send(test, {:fetched, h, :counters.get(running, 1)})
      Process.sleep(1)
      :counters.sub(running, 1, 1)
      {:ok, block(h, fork_from) |> Map.delete("kinds") |> Map.put("tx", txs(h))}
    end
  end

  defp txs(h) do
    coinbase = %{"vin" => [%{"coinbase" => "00"}], "vout" => []}
    shielded = %{"vin" => [], "vout" => [], "orchard" => %{"actions" => [%{}]}}
    if rem(h, 4) == 0, do: [coinbase, shielded], else: [coinbase]
  end

  # {height, calls in flight} for every fetch so far, emptying the mailbox.
  defp fetched do
    receive do
      {:fetched, h, n} -> [{h, n} | fetched()]
    after
      0 -> []
    end
  end

  defp start(opts) do
    name = :"stats_#{System.unique_integer([:positive])}"

    opts =
      Keyword.merge([name: name, day: @day, fetch: fetcher(), ready: fn -> true end], opts)

    start_supervised!({Stats, opts}, id: name)
    name
  end

  # Until the casts are handled and no backfill runs.
  defp settle(name) do
    if :sys.get_state(name).task, do: Process.sleep(5) && settle(name), else: name
  end

  defp heights(name), do: for({h, _, _, _, _} <- :ets.tab2list(name), is_integer(h), do: h)
  defp hash_at(name, h), do: with([{_, hash, _, _, _}] <- :ets.lookup(name, h), do: hash)

  @tip 10_000

  describe "backfill" do
    test "reads the 3,456 blocks under the tip that the feed did not bring, 4 at a time" do
      name = start([])
      assert Stats.day(name) == nil

      Stats.feed(window(@tip), name)
      settle(name)

      calls = fetched()
      asked = for {h, _} <- calls, do: h
      # RecentBlocks brought the newest 21; the rest are asked for once each.
      assert Enum.sort(asked) == Enum.to_list((@tip - @day + 1)..(@tip - 21))
      assert length(asked) == @day - 21
      assert calls |> Enum.map(&elem(&1, 1)) |> Enum.max() == 4

      assert Enum.sort(heights(name)) == Enum.to_list((@tip - @day + 1)..@tip)
      assert %{blocks: @day, to: @tip} = Stats.day(name)
    end

    test "waits until the warmers are warm" do
      ready = :counters.new(1, [])
      name = start(ready: fn -> :counters.get(ready, 1) == 1 end)

      Stats.feed(window(@tip), name)
      settle(name)
      assert fetched() == []
      assert length(heights(name)) == 21

      :counters.add(ready, 1, 1)
      Stats.feed(window(@tip), name)
      settle(name)
      assert length(fetched()) == @day - 21
    end

    test "a block the node did not give is asked for again on a later feed" do
      down = :counters.new(1, [])
      good = fetcher()

      fetch = fn h ->
        if h == 75 and :counters.get(down, 1) == 0, do: {:error, "timeout"}, else: good.(h)
      end

      name = start(day: 30, fetch: fetch)
      Stats.feed(window(100), name)
      settle(name)
      assert Stats.day(name) == nil
      assert 75 not in heights(name)

      _ = fetched()
      :counters.add(down, 1, 1)
      Stats.feed(window(100), name)
      settle(name)

      assert [{75, 1}] = fetched()
      assert %{blocks: 30} = Stats.day(name)
    end
  end

  describe "feed" do
    test "a new block makes no node call once the window is whole" do
      name = start([])
      Stats.feed(window(@tip), name)
      settle(name)
      _ = fetched()

      Stats.feed(window(@tip + 1), name)
      settle(name)

      assert fetched() == []
      assert %{to: 10_001, blocks: @day} = Stats.day(name)
    end

    test "a reorg inside the window replaces the rows of the blocks it took" do
      name = start(day: 30)
      Stats.feed(window(100), name)
      settle(name)
      assert hash_at(name, 99) == "a99"

      Stats.feed(window(100, 98), name)
      settle(name)

      assert Enum.map(97..100, &hash_at(name, &1)) == ["a97", "b98", "b99", "b100"]
      refute Enum.any?(:ets.tab2list(name), &(elem(&1, 1) in ["a98", "a99", "a100"]))
    end

    test "a reorg to a shorter chain leaves no row above the new tip" do
      name = start(day: 30)
      Stats.feed(window(100), name)
      Stats.feed(window(98, 97), name)
      settle(name)

      assert Enum.max(heights(name)) == 98
      assert hash_at(name, 98) == "b98"
    end

    test "a reorg deeper than the window drops the unfinal rows under it, and they are read again" do
      name = start(day: 60)
      Stats.feed(window(1_000), name)
      settle(name)
      _ = fetched()
      assert hash_at(name, 975) == "a975"

      # The new branch forks 30 blocks down: RecentBlocks' 21 no longer link
      # to the row under them.
      fork = fetcher(970)
      :sys.replace_state(name, &%{&1 | fetch: fork})
      Stats.feed(window(1_000, 970), name)
      settle(name)

      assert Enum.map([969, 970, 975, 1_000], &hash_at(name, &1)) == ~w(a969 b970 b975 b1000)
      # only rows inside the reorg window (99 blocks) were read again
      assert fetched() |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.to_list(941..979)
    end

    test "rows below tip - 2 x 3,456 are pruned" do
      name = start(day: 30)
      Stats.feed(window(100), name)
      settle(name)
      assert Enum.min(heights(name)) == 71

      Stats.feed(window(140), name)
      settle(name)

      assert Enum.min(heights(name)) == 80
      assert Enum.max(heights(name)) == 140
    end

    test "a raw getblock(h, 2) answer is kept as its row, not as the block" do
      name = start(ready: fn -> false end)
      {:ok, raw} = fetcher().(8)
      Stats.note(raw, 8, name)
      :sys.get_state(name)

      assert :ets.lookup(name, 8) ==
               [{8, "a8", 1_797_000_200, 1_000, %{coinbase: 1, fully: 1}}]
    end
  end

  describe "the file" do
    # A DATA_DIR of the test's own, outside the repository.
    setup do
      dir = Path.join(System.tmp_dir!(), "zx-stats-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      %{tmp_dir: dir}
    end

    test "a restart resumes from the file and reads only what is missing", %{tmp_dir: dir} do
      name = start(dir: dir)
      Stats.feed(window(@tip), name)
      Stats.keep("post_quantum", %{"height" => 9_900, "coins" => %{"t:0" => 5}}, name)
      settle(name)
      stop_supervised!(name)
      _ = fetched()
      assert File.exists?(Path.join(dir, "block_stats.dets"))

      name = start(dir: dir)
      assert length(heights(name)) == @day
      assert Stats.kept("post_quantum", name) == %{"height" => 9_900, "coins" => %{"t:0" => 5}}

      # 30 blocks later: 21 come with the feed, 9 are missing.
      Stats.feed(window(@tip + 30), name)
      settle(name)

      assert fetched() |> Enum.map(&elem(&1, 0)) |> Enum.sort() == Enum.to_list(10_001..10_009)
      assert %{to: 10_030, blocks: @day} = Stats.day(name)
    end

    test "no DATA_DIR, or one that is missing, keeps the rows in memory and says so once", %{
      tmp_dir: dir
    } do
      # An unset DATA_DIR is said at info, which tests do not print.
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: :warning) end)

      for missing <- [nil, Path.join(dir, "not-there")] do
        {name, log} = with_log(fn -> start(dir: missing, day: 30) end)
        assert log =~ "in memory"
        assert length(String.split(log, "\n", trim: true)) == 1

        Stats.feed(window(100), name)
        settle(name)
        assert %{blocks: 30} = Stats.day(name)
        stop_supervised!(name)
      end

      refute File.exists?(Path.join(dir, "not-there"))
    end

    test "a file that is not a dets file is discarded and the rows are read again", %{
      tmp_dir: dir
    } do
      file = Path.join(dir, "block_stats.dets")
      File.write!(file, String.duplicate("not a dets file ", 200))

      {name, log} = with_log(fn -> start(dir: dir, day: 30) end)
      assert log =~ "discarded"
      assert heights(name) == []

      Stats.feed(window(100), name)
      settle(name)
      assert length(fetched()) == 9
      stop_supervised!(name)

      # and the new file is a good one
      name = start(dir: dir, day: 30)
      assert length(heights(name)) == 30
    end

    test "a file of another format is discarded", %{tmp_dir: dir} do
      file = String.to_charlist(Path.join(dir, "block_stats.dets"))
      {:ok, ref} = :dets.open_file(:old_format, file: file)
      :ok = :dets.insert(ref, [{:format, 0}, {100, "a100", 1, 2}])
      :ok = :dets.close(ref)

      {name, log} = with_log(fn -> start(dir: dir, day: 30) end)
      assert log =~ "discarded"
      assert heights(name) == []
    end
  end

  describe "summary/1" do
    # Newest first; block h comes `gap` seconds after h - 1.
    defp rows(gaps_and_sizes) do
      {rows, _} =
        gaps_and_sizes
        |> Enum.with_index(1)
        |> Enum.map_reduce(1_000, fn {{gap, size}, h}, time ->
          {%{"height" => h, "time" => time + gap, "size" => size, "kinds" => %{coinbase: 1}},
           time + gap}
        end)

      Enum.reverse(rows)
    end

    test "gives the spacing's mean, median, 9-in-10 and longest, and the sizes' mean and largest" do
      gaps = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 250]
      s = Stats.summary(rows(Enum.zip(gaps, [500 | List.duplicate(1_000, 9)] ++ [6_500])))

      assert s.blocks == 11
      assert s.to == 11
      assert s.time == 1_700
      # 10 intervals between 11 blocks: 10..90 and 250
      assert s.interval == %{count: 10, mean: 70.0, median: 55.0, p90: 90, max: 250}
      assert s.size == %{mean: 1_454, max: 6_500}
      assert %{blocks: 11, total: 0} = s.mix
    end
  end

  test "before/2 compares a block with the 3,456 before it, only when it has them all" do
    name = start(day: 30, ready: fn -> false end)
    Stats.feed(window(100), name)
    settle(name)

    assert Stats.before(100, name) == nil

    :sys.replace_state(name, &%{&1 | ready: fn -> true end})
    Stats.feed(window(100), name)
    settle(name)

    # #101's 30 blocks before it are #71..#100; #100's would start at #70.
    assert %{blocks: 30, to: 100, size: %{mean: 1_000, max: 1_000}} = Stats.before(101, name)
    assert Stats.before(100, name) == nil
  end

  test "reads answer nil while the store is down" do
    assert Stats.day(:no_such_store) == nil
    assert Stats.before(5, :no_such_store) == nil
    assert Stats.kept("post_quantum", :no_such_store) == nil
  end
end
