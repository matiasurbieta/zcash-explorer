defmodule ZcashExplorer.StubDay do
  @moduledoc """
  A day of blocks for the application's `Blocks.Stats`, which is empty in
  tests (no warmer feeds it). `fill/1` gives it the 3,456 blocks up to a tip
  and empties it again when the test exits.

  The blocks follow a pattern a test can count by hand: they come 10, 20, 30
  and 40 s apart in turn (by the height's remainder of 4), each is 1,000 B
  but for 50,000 B at every 1,000th height, and besides its coinbase every
  4th holds one fully shielded transaction and the one after it a
  transparent one.
  """
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias ZcashExplorer.Blocks.Stats

  @doc "The slim blocks `tip` down to `tip - 3,455`, as RecentBlocks would feed them."
  def blocks(tip) do
    for h <- tip..(tip - 3_455)//-1 do
      %{
        "height" => h,
        "hash" => "h#{h}",
        "previousblockhash" => "h#{h - 1}",
        "time" => 1_700_000_000 + 100 * div(h, 4) + elem({10, 30, 60, 100}, rem(h, 4)),
        "size" => if(rem(h, 1_000) == 0, do: 50_000, else: 1_000),
        "kinds" =>
          case rem(h, 4) do
            0 -> %{coinbase: 1, fully: 1}
            1 -> %{coinbase: 1, transparent: 1}
            _ -> %{coinbase: 1}
          end
      }
    end
  end

  def fill(tip) do
    on_exit(&empty/0)
    Stats.feed(blocks(tip))
    # the cast is handled once the store answers this
    :sys.get_state(Stats)
    :ok
  end

  @doc "A fresh, empty store: tests have no DATA_DIR, so a restart starts from nothing."
  def empty do
    :ok = Supervisor.terminate_child(ZcashExplorer.Supervisor, Stats)
    {:ok, _pid} = Supervisor.restart_child(ZcashExplorer.Supervisor, Stats)
    :ok
  end
end
