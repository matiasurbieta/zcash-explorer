defmodule ZcashExplorerWeb.StubNode do
  @moduledoc """
  A JSON-RPC node that knows only the transactions and blocks a test gives
  it, so a page can be rendered end to end, headers included. `serve/2`
  points the RPC client at it until the test exits; every call is sent to the
  test process as `{:rpc, method, params}`.
  """
  @behaviour Plug

  @ua "u1266j7d7t0qqhmyfwwzm6uz4l8hpf98pa24elftz70yvdy87cv4f6jhuc5lc3p92lqlyw58t2k4kn0x2ytmh2z062qklc002yu67rjrsjz602ey4ff7rsg7pdhfhml7ng3gqcgps506seggfxextpufy8jgn5elw2ttcvzrqcayetws5z0cfnjlxr5njvy5vky56xyyupu7ceywprmz0"
  @ua_receivers %{
    "orchard" =>
      "u13ema0ec5lw9z7tlhdus07lcncq25vnef9t9ncax2md4hvs9p5sfv03c2eaema3tc3xvdzkhpyzeuu0qfxnvahqh2gmrnv6e0wapy9mvf",
    "sapling" => "zs1das2v8wedfwnkugaufv7zfzlnmmjwl4dq0grhx5whuy2l2efz4janalwpkrwv9kxfy9yjxdfgfy",
    "p2pkh" => "t1MYuafbgYXktkNAJAPKLhh1yt5j5CZ7kvD"
  }

  # A Revision 2 address with an Orchard and a post-quantum receiver (zebra
  # 8.0.1's vector orchard_and_pq) and what zebra 8.0.1 answered for it on
  # Dec 24 2026: the Orchard receiver alone, as it omits a post-quantum one.
  @pq_ua "tu1dzxx3k83tgyatunps4l7ws0865phznk4yjs0hvsd4m5fkuclwsen2njhd0prsrxzd2w8hjns4em7yg2lyxneq2xn6t3jtaagj3jc9st2qlql2f2ksmpsdfg2ycarjd2k7wccx2pyg57fhspcr7skr7y5as5epver"
  @pq_ua_receivers %{
    "orchard" =>
      "u1fyqq5fr7d6e78tag3qfv69ey3tw6rs7d5qpm8ge3uy2vrjgykhc5jyrkmz6d09kawzdagft7wxwe397zx8f4yaqa4mrkj8apl502mq4u"
  }

  def ua, do: @ua
  def ua_receivers, do: @ua_receivers
  def pq_ua, do: @pq_ua
  def pq_ua_receivers, do: @pq_ua_receivers

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc """
  Serves `txs` (raw getrawtransaction maps, by their txid) and `blocks`
  (getblock(h, 1) maps, by their height or hash; at verbosity 2 each txid
  becomes its transaction from `txs`) for the calling test, and `subsidy`
  (a getblocksubsidy answer) at any height from the first halving. The
  highest block served is the tip (getblockcount, getbestblockhash), and
  getblockheader reads a negative height from it as zebra does (-1 is the
  tip); any other getblockheader answers a served block. `missing_tx` is
  zebra's answer for any other txid: the wording before 8.0 unless a test
  gives 8.0's. `chain_info` is the getblockchaininfo answer.
  sendrawtransaction takes a served transaction's `hex` and answers its
  txid; any other hex gets zebra's error for bytes that are no transaction.
  z_listunifiedreceivers answers `ua/0` (Pages2's unified address) with
  `ua_receivers/0`, `pq_ua/0` with `pq_ua_receivers/0`, and anything else
  with an error. `addresses` maps a
  transparent address to its `%{"balance", "txids", "utxos"}` (the node's
  answers; getaddresstxids keeps the txids whose served transaction is in the
  asked range) or to the error message zebra gives for it.
  """
  def serve(
        txs,
        blocks \\ [],
        subsidy \\ nil,
        missing_tx \\ "No such mempool or main chain transaction",
        chain_info \\ nil,
        addresses \\ %{}
      ) do
    opts = %{
      subsidy: subsidy,
      chain_info: chain_info,
      addresses: addresses,
      missing_tx: missing_tx,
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
  def call(conn, %{txs: txs, blocks: blocks, subsidy: subsidy, tip: tip, test: test} = opts) do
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

        {"getblockheader", ["-" <> _ = rel | _]} when tip != nil ->
          case tip["height"] + String.to_integer(rel) + 1 do
            h when h < 0 ->
              %{
                "result" => nil,
                "error" => %{
                  "code" => -8,
                  "message" => "underflow when adding negative height to tip"
                }
              }

            h ->
              %{"result" => %{"height" => h}, "error" => nil}
          end

        {"getblockheader", [id | _]} when is_map_key(blocks, id) ->
          %{"result" => blocks[id], "error" => nil}

        {"getblockchaininfo", []} when is_map(opts.chain_info) ->
          %{"result" => opts.chain_info, "error" => nil}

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

        {"sendrawtransaction", [hex]} ->
          case Enum.find(Map.values(txs), &(&1["hex"] == hex)) do
            %{"txid" => txid} ->
              %{"result" => txid, "error" => nil}

            nil ->
              %{
                "result" => nil,
                "error" => %{"code" => -22, "message" => "io error: failed to fill whole buffer"}
              }
          end

        {"getaddress" <> call, [%{"addresses" => [addr]} = range]}
        when is_map_key(opts.addresses, addr) ->
          case {opts.addresses[addr], call} do
            {message, _call} when is_binary(message) ->
              %{"result" => nil, "error" => %{"code" => -5, "message" => message}}

            {known, "balance"} ->
              %{"result" => known["balance"], "error" => nil}

            {known, "utxos"} ->
              %{"result" => known["utxos"], "error" => nil}

            {known, "txids"} ->
              ids =
                for id <- known["txids"],
                    txs[id]["height"] in range["start"]..range["end"],
                    do: id

              %{"result" => ids, "error" => nil}
          end

        {"z_listunifiedreceivers", [@ua]} ->
          %{"result" => @ua_receivers, "error" => nil}

        {"z_listunifiedreceivers", [@pq_ua]} ->
          %{"result" => @pq_ua_receivers, "error" => nil}

        {"z_listunifiedreceivers", _params} ->
          %{"result" => nil, "error" => %{"code" => -5, "message" => "Invalid address"}}

        {"getrawtransaction", _params} ->
          %{
            "result" => nil,
            "error" => %{"code" => -5, "message" => opts.missing_tx}
          }

        _other ->
          %{"result" => nil, "error" => %{"code" => -8, "message" => "not in this test's node"}}
      end

    Plug.Conn.send_resp(conn, 200, Jason.encode!(Map.put(reply, "id", "zcashex")))
  end
end
