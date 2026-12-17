defmodule ZcashExplorerWeb.AddressController do
  use ZcashExplorerWeb, :controller

  alias ZcashExplorer.Format
  alias ZcashExplorerWeb.{AddressView, SearchController}

  @tx_page_size 20
  # `s` and `e` come from the query string and every transaction in the range is
  # fetched, so an unbounded range let one request make thousands of RPC calls.
  @max_range 1_000
  @fetch_concurrency 8

  # A key typed into the URL by hand never reaches the node: the same refusal
  # search gives, before any of the lookups below.
  plug :refuse_keys when action in [:get_address, :get_ua]

  defp refuse_keys(%{params: %{"address" => address}} = conn, _opts) do
    if SearchController.key(address),
      do: conn |> SearchController.refuse_key(address) |> halt(),
      else: conn
  end

  defp refuse_keys(conn, _opts), do: conn

  # Shielded and unified addresses have no transparent balance or tx index, so
  # they must be routed away before any of the t-addr RPC calls below. These
  # used to be an `if` inside the transparent clauses whose `render/3` result
  # was discarded, so a z-addr fell through and crashed getaddressbalance/1.
  def get_address(conn, %{"address" => "zc" <> _ = address}), do: render_z_address(conn, address)
  def get_address(conn, %{"address" => "zs" <> _ = address}), do: render_z_address(conn, address)
  def get_address(conn, %{"address" => "zt" <> _ = address}), do: render_z_address(conn, address)

  def get_address(conn, %{"address" => "u" <> _ = address}),
    do: get_ua(conn, %{"address" => address})

  def get_address(conn, %{"address" => address, "s" => s, "e" => e}) do
    with {:ok, s} <- parse_height(s),
         {:ok, e} <- parse_height(e) do
      render_address(conn, address, s, e)
    else
      :error -> invalid_address(conn)
    end
  end

  def get_address(conn, %{"address" => address}) do
    latest_block = latest_block()
    render_address(conn, address, latest_block - @tx_page_size, latest_block)
  end

  def get_ua(conn, %{"address" => "u" <> _ = ua}) do
    case Zcashex.z_listunifiedreceivers(ua) do
      {:ok, details} when is_map(details) ->
        render(conn, "u_address.html",
          v21: true,
          address: ua,
          receivers: AddressView.receivers(details),
          nu8: nu8(),
          page_title: "Unified address #{Format.short(ua)} · Zcash Explorer"
        )

      _rejected ->
        invalid_address(conn)
    end
  end

  def get_ua(conn, _params), do: invalid_address(conn)

  defp render_address(conn, address, s, e) do
    latest_block = latest_block()
    # if requesting for a block that's not yet mined, cap the request to the latest block
    capped_e = min(e, latest_block)
    s = max(s, capped_e - @max_range)

    with {:ok, balance} <- Zcashex.getaddressbalance(address),
         {:ok, txids} <- Zcashex.getaddresstxids(address, max(s, 0), capped_e) do
      render(conn, "address.html",
        address: address,
        balance: balance,
        txs: txids |> fetch_txs(address) |> Enum.reverse(),
        qr: qr(address),
        end_block: e,
        start_block: s,
        latest_block: latest_block,
        capped_e: capped_e,
        page_title: "Zcash Address #{address}"
      )
    else
      {:error, _reason} -> invalid_address(conn)
    end
  end

  # The pool and network come from the prefix, so the address must have the
  # shape search takes for a shielded one (a checksum is not checked).
  defp render_z_address(conn, address) do
    if SearchController.classify(address) == :shielded do
      render(conn, "z_address.html",
        v21: true,
        address: address,
        pool:
          if(String.starts_with?(address, ["zs1", "ztestsapling1"]),
            do: "sapling",
            else: "sprout"
          ),
        network: if(String.starts_with?(address, ["zs1", "zc"]), do: "Mainnet", else: "Testnet"),
        nu8: nu8(),
        page_title: "Shielded address #{Format.short(address)} · Zcash Explorer"
      )
    else
      invalid_address(conn)
    end
  end

  # Sapling's tag follows NU8 (Components.pool_status/2).
  defp nu8, do: ZcashExplorer.Upgrades.nu8(ZcashExplorer.Cache.get("metrics"))

  # The template reads delta["satoshis"] and feeds it to zatoshi_to_zec/1, so
  # the sum has to come from "valueZat", not the ZEC-denominated "value".
  defp fetch_txs(txids, address) do
    txids
    |> Task.async_stream(&Zcashex.getrawtransaction(&1, 1),
      max_concurrency: @fetch_concurrency,
      timeout: 12_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, {:ok, tx}} -> [Map.put(tx, "satoshis", received_zat(tx, address))]
      _ -> []
    end)
  end

  defp received_zat(tx, address) do
    tx
    |> Map.get("vout", [])
    |> Enum.map(fn
      %{"scriptPubKey" => %{"addresses" => [^address]}} = vout -> Map.get(vout, "valueZat", 0)
      _ -> 0
    end)
    |> Enum.sum()
  end

  defp latest_block do
    case ZcashExplorer.Cache.fetch("metrics") do
      {:ok, %{"blocks" => blocks}} -> blocks
      _ -> 0
    end
  end

  defp parse_height(value) do
    case Integer.parse(value) do
      {height, ""} when height >= 0 -> {:ok, height}
      _ -> :error
    end
  end

  defp qr(address) do
    address
    |> EQRCode.encode()
    |> EQRCode.png(width: 150, color: <<0, 0, 0>>, background_color: :transparent)
    |> Base.encode64()
  end

  # An address the node does not know gets the site's 404 page.
  defp invalid_address(conn) do
    conn
    |> put_status(:not_found)
    |> put_view(ZcashExplorerWeb.ErrorView)
    |> render("404.html")
  end
end
