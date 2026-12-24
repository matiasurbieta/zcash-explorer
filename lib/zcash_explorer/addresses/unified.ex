defmodule ZcashExplorer.Addresses.Unified do
  @moduledoc """
  Unified addresses (ZIP 316) read and written here, for one receiver zebra
  8.0 leaves to its callers: the post-quantum (PQ) one (ZIP 273, typecode
  0x04: a scheme byte and a 32-byte commitment).

  zebra indexes PQ coins by a lookup string, a Revision 2 `tu` address whose
  only receiver is the PQ one: getaddressbalance, getaddresstxids and
  getaddressutxos take it like a transparent address. But a `pqvout` carries
  only the commitment, and z_listunifiedreceivers omits a PQ receiver, so the
  explorer writes and reads the string itself: Bech32m, F4Jumble, and BLAKE2b
  with a personalization, which `:crypto` does not offer.

  Checked against zebra 8.0.1's vectors (pq_ua_lookup_vectors.json) and its
  index, Dec 24 2026. Whether a string is a valid address stays zebra's call:
  this only finds the PQ receiver.
  """
  import Bitwise

  @pq 0x04
  # Typecodes from 0xC0 are metadata (expiry, birthday...), not receivers.
  @metadata 0xC0
  # A lookup string is 91 characters, a mixed payment address about 170. A
  # longer string is not decoded (F4Jumble runs over all of it).
  @max_length 512

  @doc """
  The PQ receiver of unified address `ua`: `{:only, lookup}` when it is the
  address's only receiver, `{:beside, lookup}` next to others, else nil.
  `lookup` is the canonical lookup string (lower case, no metadata), the one
  zebra's index answers with.
  """
  def pq_receiver(ua) when is_binary(ua) and byte_size(ua) <= @max_length do
    # Only a Revision 2 `tu` address may hold one (ZIP 316).
    with {:ok, hrp, bytes} when hrp in ~w(tu tutest) <- bech32m_decode(ua),
         {:ok, items} <- items(hrp, bytes),
         {@pq, <<scheme, commitment::binary-32>>} <- List.keyfind(items, @pq, 0) do
      lookup = encode(hrp, scheme, commitment)

      if Enum.count(items, fn {type, _} -> type < @metadata end) == 1,
        do: {:only, lookup},
        else: {:beside, lookup}
    else
      _none -> nil
    end
  end

  def pq_receiver(_other), do: nil

  @doc """
  A `pqvout` entry's lookup string, on `network` ("mainnet" or "testnet"),
  or nil without a commitment.
  """
  def lookup(%{"scheme" => scheme, "commitment" => hex}, network) when is_integer(scheme) do
    with {:ok, commitment} when byte_size(commitment) == 32 <- Base.decode16(hex, case: :mixed),
         do: encode(if(network == "mainnet", do: "tu", else: "tutest"), scheme, commitment),
         else: (_bad -> nil)
  end

  def lookup(_output, _network), do: nil

  defp encode(hrp, scheme, commitment),
    do: bech32m_encode(hrp, f4jumble(<<@pq, 33, scheme, commitment::binary, pad(hrp)::binary>>))

  # The items before the 16-byte padding, which holds the HRP.
  defp items(hrp, bytes) when byte_size(bytes) >= 38 do
    raw = f4unjumble(bytes)
    body = binary_part(raw, 0, byte_size(raw) - 16)
    if binary_part(raw, byte_size(raw), -16) == pad(hrp), do: tlv(body, []), else: :error
  end

  defp items(_hrp, _bytes), do: :error

  defp pad(hrp), do: hrp <> :binary.copy(<<0>>, 16 - byte_size(hrp))

  defp tlv("", acc), do: {:ok, Enum.reverse(acc)}

  defp tlv(bin, acc) do
    with {:ok, type, rest} <- compact(bin),
         {:ok, len, rest} <- compact(rest),
         <<data::binary-size(^len), rest::binary>> <- rest do
      tlv(rest, [{type, data} | acc])
    else
      _bad -> :error
    end
  end

  defp compact(<<n, rest::binary>>) when n < 0xFD, do: {:ok, n, rest}
  defp compact(<<0xFD, n::little-16, rest::binary>>), do: {:ok, n, rest}
  defp compact(<<0xFE, n::little-32, rest::binary>>), do: {:ok, n, rest}
  defp compact(_bad), do: :error

  # F4Jumble (ZIP 316): a 4-round Feistel network over BLAKE2b.
  defp f4jumble(m) do
    {x, y} = halves(m)
    y = xor(y, g(0, x, byte_size(y)))
    x = xor(x, h(0, y, byte_size(x)))
    y = xor(y, g(1, x, byte_size(y)))
    x = xor(x, h(1, y, byte_size(x)))
    x <> y
  end

  defp f4unjumble(m) do
    {x, y} = halves(m)
    x = xor(x, h(1, y, byte_size(x)))
    y = xor(y, g(1, x, byte_size(y)))
    x = xor(x, h(0, y, byte_size(x)))
    y = xor(y, g(0, x, byte_size(y)))
    x <> y
  end

  defp halves(m), do: :erlang.split_binary(m, min(64, div(byte_size(m), 2)))

  defp h(i, u, len), do: blake2b(u, len, "UA_F4Jumble_H" <> <<i, 0, 0>>)

  defp g(i, u, len) do
    for(
      j <- 0..div(len - 1, 64),
      into: "",
      do: blake2b(u, 64, "UA_F4Jumble_G" <> <<i, j::little-16>>)
    )
    |> binary_part(0, len)
  end

  defp xor(a, b), do: :crypto.exor(a, b)

  # Bech32m (BIP 350), without BIP 173's 90-character limit (ZIP 316 lifts it).
  @charset ~c"qpzry9x8gf2tvdw0s3jn54khce6mua7l"
  @values @charset |> Enum.with_index() |> Map.new()
  @bech32m 0x2BC830A3

  defp bech32m_encode(hrp, bytes) do
    data = for <<w::5 <- pad_bits(bytes)>>, do: w
    pm = bxor(polymod(expand(hrp) ++ data ++ [0, 0, 0, 0, 0, 0]), @bech32m)
    words = data ++ for(i <- 0..5, do: pm >>> (5 * (5 - i)) &&& 31)
    hrp <> "1" <> for(w <- words, into: "", do: <<Enum.at(@charset, w)>>)
  end

  defp pad_bits(bytes), do: <<bytes::bitstring, 0::size(rem(5 - rem(bit_size(bytes), 5), 5))>>

  # One case throughout (a QR code carries capitals); the padding bits zero.
  defp bech32m_decode(s) do
    lower = String.downcase(s)

    with true <- s in [lower, String.upcase(s)],
         [data, hrp] <- lower |> String.reverse() |> String.split("1", parts: 2),
         hrp = String.reverse(hrp),
         words = for(<<c <- String.reverse(data)>>, do: @values[c]),
         true <- length(words) >= 6 and nil not in words,
         @bech32m <- polymod(expand(hrp) ++ words) do
      bits = for w <- Enum.drop(words, -6), into: <<>>, do: <<w::5>>
      {n, spare} = {div(bit_size(bits), 8), rem(bit_size(bits), 8)}
      <<bytes::binary-size(^n), rest::bitstring>> = bits
      if spare <= 4 and rest == <<0::size(spare)>>, do: {:ok, hrp, bytes}, else: :error
    else
      _bad -> :error
    end
  end

  @gen [0x3B6A57B2, 0x26508E6D, 0x1EA119FA, 0x3D4233DD, 0x2A1462B3]

  defp polymod(words) do
    Enum.reduce(words, 1, fn w, chk ->
      top = chk >>> 25
      chk = bxor((chk &&& 0x1FFFFFF) <<< 5, w)

      @gen
      |> Enum.with_index()
      |> Enum.reduce(chk, fn {g, i}, chk ->
        if (top >>> i &&& 1) == 1, do: bxor(chk, g), else: chk
      end)
    end)
  end

  defp expand(hrp), do: for(<<c <- hrp>>, do: c >>> 5) ++ [0] ++ for(<<c <- hrp>>, do: c &&& 31)

  # BLAKE2b (RFC 7693) with an output length and a 16-byte personalization.
  @mask 0xFFFFFFFFFFFFFFFF
  @iv {0x6A09E667F3BCC908, 0xBB67AE8584CAA73B, 0x3C6EF372FE94F82B, 0xA54FF53A5F1D36F1,
       0x510E527FADE682D1, 0x9B05688C2B3E6C1F, 0x1F83D9ABFB41BD6B, 0x5BE0CD19137E2179}
  @sigma [
           [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
           [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
           [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
           [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
           [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
           [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
           [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
           [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
           [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
           [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
         ]
         |> Enum.map(&List.to_tuple/1)
         |> List.to_tuple()

  @doc false
  def blake2b(msg, len, <<p0::little-64, p1::little-64>>) when len in 1..64 do
    {h0, h1, h2, h3, h4, h5, h6, h7} = @iv
    h = {bxor(h0, 0x01010000 ||| len), h1, h2, h3, h4, h5, bxor(h6, p0), bxor(h7, p1)}

    msg
    |> blocks(h, 0)
    |> Tuple.to_list()
    |> Enum.map_join(&<<&1::little-64>>)
    |> binary_part(0, len)
  end

  defp blocks(<<block::binary-128, rest::binary>>, h, t) when rest != "",
    do: blocks(rest, compress(h, block, t + 128, false), t + 128)

  defp blocks(last, h, t),
    do: compress(h, last <> :binary.copy(<<0>>, 128 - byte_size(last)), t + byte_size(last), true)

  defp compress(h, block, t, last?) do
    m = List.to_tuple(for(<<w::little-64 <- block>>, do: w))
    v = List.to_tuple(Tuple.to_list(h) ++ Tuple.to_list(@iv))
    v = put_elem(v, 12, bxor(elem(v, 12), t &&& @mask))
    v = put_elem(v, 13, bxor(elem(v, 13), t >>> 64))
    v = if last?, do: put_elem(v, 14, bxor(elem(v, 14), @mask)), else: v
    v = Enum.reduce(0..11, v, fn r, v -> round(v, m, elem(@sigma, rem(r, 10))) end)
    List.to_tuple(for(i <- 0..7, do: bxor(bxor(elem(h, i), elem(v, i)), elem(v, i + 8))))
  end

  defp round(v, m, s) do
    w = fn i -> elem(m, elem(s, i)) end

    v
    |> mix(0, 4, 8, 12, w.(0), w.(1))
    |> mix(1, 5, 9, 13, w.(2), w.(3))
    |> mix(2, 6, 10, 14, w.(4), w.(5))
    |> mix(3, 7, 11, 15, w.(6), w.(7))
    |> mix(0, 5, 10, 15, w.(8), w.(9))
    |> mix(1, 6, 11, 12, w.(10), w.(11))
    |> mix(2, 7, 8, 13, w.(12), w.(13))
    |> mix(3, 4, 9, 14, w.(14), w.(15))
  end

  defp mix(v, a, b, c, d, x, y) do
    va = elem(v, a) + elem(v, b) + x &&& @mask
    vd = rotr(bxor(elem(v, d), va), 32)
    vc = elem(v, c) + vd &&& @mask
    vb = rotr(bxor(elem(v, b), vc), 24)
    va = va + vb + y &&& @mask
    vd = rotr(bxor(vd, va), 16)
    vc = vc + vd &&& @mask
    vb = rotr(bxor(vb, vc), 63)
    v |> put_elem(a, va) |> put_elem(b, vb) |> put_elem(c, vc) |> put_elem(d, vd)
  end

  defp rotr(x, n), do: (x >>> n ||| x <<< (64 - n)) &&& @mask
end
