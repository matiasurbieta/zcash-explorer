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
  (getblock maps, by their height) for the calling test.
  """
  def serve(txs, blocks \\ []) do
    opts = %{
      txs: Map.new(txs, &{&1["txid"], &1}),
      blocks: Map.new(blocks, &{Integer.to_string(&1["height"]), &1}),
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
  def call(conn, %{txs: txs, blocks: blocks, test: test}) do
    {:ok, body, conn} = Plug.Conn.read_body(conn)
    %{"method" => method, "params" => params} = Jason.decode!(body)
    send(test, {:rpc, method, params})

    reply =
      case {method, params} do
        {"getrawtransaction", [txid | _]} when is_map_key(txs, txid) ->
          %{"result" => txs[txid], "error" => nil}

        {"getblock", [height | _]} when is_map_key(blocks, height) ->
          %{"result" => blocks[height], "error" => nil}

        {"getblock", _params} ->
          %{"result" => nil, "error" => %{"code" => -8, "message" => "Block not found"}}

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
