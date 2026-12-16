defmodule ZcashExplorerWeb.StubNode do
  @moduledoc """
  A JSON-RPC node that knows only the transactions and blocks a test gives
  it, so a page can be rendered end to end, headers included. `serve/2`
  points the RPC client at it until the test exits; every call is sent to the
  test process as `{:rpc, method, params}`.
  """
  @behaviour Plug

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  Serves `txs` (raw getrawtransaction maps, by their txid) and `blocks`
  (getblock(h, 1) maps, by their height or hash; at verbosity 2 each txid
  becomes its transaction from `txs`) for the calling test, and `subsidy`
  (a getblocksubsidy answer) at any height from the first halving. The
  highest block served is the tip (getblockcount, getbestblockhash).
  """
  def serve(txs, blocks \\ [], subsidy \\ nil) do
    opts = %{
      subsidy: subsidy,
      txs: Map.new(txs, &{&1["txid"], &1}),
      blocks:
        Map.new(
          for(b <- blocks, id <- [Integer.to_string(b["height"]), b["hash"]], id, do: {id, b})
        ),
      tip: Enum.max_by(blocks, & &1["height"], fn -> nil end),
      test: self()
    }

    {:ok, _} = Plug.Cowboy.http(__MODULE__, opts, port: 0, ref: __MODULE__)
    config = :persistent_term.get(Zcashex.Client)

    :persistent_term.put(Zcashex.Client, %{
      config
      | host: "127.0.0.1",
        port: :ranch.get_port(__MODULE__)
    })

    on_exit(fn ->
      :persistent_term.put(Zcashex.Client, config)
      Plug.Cowboy.shutdown(__MODULE__)
    end)
  end

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, %{txs: txs, blocks: blocks, subsidy: subsidy, tip: tip, test: test}) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    %{"method" => method, "params" => params} = Jason.decode!(body)
    send(test, {:rpc, method, params})

    reply =
      case {method, params} do
        {"getrawtransaction", [txid | _]} when is_map_key(txs, txid) ->
          %{"result" => txs[txid], "error" => nil}

        {"getblock", [id, 2]} when is_map_key(blocks, id) ->
          %{
            "result" => Map.update!(blocks[id], "tx", &Enum.map(&1, fn t -> txs[t] end)),
            "error" => nil
          }

        {"getblock", [id | _]} when is_map_key(blocks, id) ->
          %{"result" => blocks[id], "error" => nil}

        {"getblockcount", []} when tip != nil ->
          %{"result" => tip["height"], "error" => nil}

        {"getbestblockhash", []} when tip != nil ->
          %{"result" => tip["hash"], "error" => nil}

        {"getblock", _params} ->
          %{"result" => nil, "error" => %{"code" => -8, "message" => "Block not found"}}

        # zebra-rpc's get_block_subsidy below mainnet's first halving.
        {"getblocksubsidy", [height]} when height < 1_046_400 ->
          %{
            "result" => nil,
            "error" => %{
              "code" => 0,
              "message" =>
                "Zebra does not support founders' reward subsidies, use a block height that is after the first halving"
            }
          }

        {"getblocksubsidy", _height} when is_map(subsidy) ->
          %{"result" => subsidy, "error" => nil}

        {"getrawtransaction", _params} ->
          %{
            "result" => nil,
            "error" => %{"code" => -5, "message" => "No such mempool or main chain transaction"}
          }

        _other ->
          %{"result" => nil, "error" => %{"code" => -8, "message" => "not in this test's node"}}
      end

    Plug.Conn.send_resp(conn, 200, Jason.encode!(Map.put(reply, "id", "zcashex")))
  end
end
