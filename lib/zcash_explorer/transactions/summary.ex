defmodule ZcashExplorer.Transactions.Summary do
  @moduledoc """
  A transaction in one sentence (spec 8), with its own numbers. It feeds
  og:description, Home's rows, the block page's Transactions table and the
  API's `summary`.
  """
  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind

  @doc """
  The sentence as strings and `{:zec, zat}` amounts, so a page can mute the
  trailing zeros. It opens with the kind ("Deshielding: "), except with
  `kind: false`, for rows whose Kind column already says it. `unit:` names the
  network's coin ("ZEC", or "TAZ" on a test network). A count is bound to its
  noun with a no-break space, as on the board. `reveal: false` leaves out
  the last sentence, what the kind makes public, for rows whose Kind mark
  carries it as a tooltip. A coinbase needs its block's
  `Blocks.Reward.at/1` to name the recipients; with nil it gives the total
  only.
  """
  def parts(tx, reward \\ nil, opts \\ []) do
    kind = Kind.of(tx)
    reveal = if Keyword.get(opts, :reveal, true), do: reveal(kind), else: []

    body =
      [body(kind, tx, reward, Keyword.get(opts, :unit, "ZEC")), reveal]
      |> List.flatten()
      |> merge()

    if Keyword.get(opts, :kind, true),
      do: merge([Kind.label(kind) <> ": " | body]),
      else: capitalize(body)
  end

  @doc "The same sentence as plain text, for og:description and the API."
  def text(tx, reward \\ nil, opts \\ []), do: plain(parts(tx, reward, opts))

  @doc "`parts/3`'s list as plain text."
  def plain(parts) do
    Enum.map_join(parts, fn
      {:zec, zat} -> Format.zec_plain(zat)
      text -> String.replace(text, "\u00A0", " ")
    end)
  end

  @doc """
  "What this means": what follows from the kind, in fixed sentences (the
  Transaction board's voice). The page shows the amounts, the pools and what
  is public or hidden elsewhere, so these say only what happens next; nil
  where nothing is left to say (fully shielded, mixed).
  """
  def meaning(tx) do
    case Kind.of(tx) do
      :deshielding ->
        if length(Kind.outputs(tx)) == 1,
          do:
            "From here on this value is public: anyone can follow the receiving address " <>
              "and everything it does next.",
          else:
            "From here on this value is public: anyone can follow the receiving addresses " <>
              "and everything they do next."

      :shielding ->
        "From here on the chain no longer shows where this value goes next." <>
          case left(tx) do
            [] -> ""
            from -> " The sender of the #{names(from)} part stays private too."
          end

      :migration ->
        "Each pool keeps a public total, so the amount crossing between them is public; who owns it is not."

      :transparent ->
        "Anyone can follow these addresses and everything they do next."

      # Its From → To list already says it: new coins and fees, to whom.
      _coinbase_fully_or_mixed ->
        nil
    end
  end

  @doc """
  What a coinbase's outputs do not show, as `parts/3` gives it: the block's
  fees inside the miner's output, each lockbox's share (never an output) and
  the fees removed from supply. Empty when there is none.
  """
  def coinbase_extras(reward, unit) do
    fees =
      if reward.miner_fees > 0,
        do: [["The miner's output includes ", {:zec, reward.miner_fees}, " #{unit} of fees."]],
        else: []

    (fees ++ extras(reward, unit)) |> Enum.intersperse(" ") |> List.flatten() |> merge()
  end

  # The kind's last sentence: what it makes public.
  defp reveal(:fully), do: [" Only the fee and the pool are public."]
  defp reveal(:shielding), do: [" The recipient stays private."]
  defp reveal(:deshielding), do: [" The shielded sender stays private."]
  defp reveal(:migration), do: [" The amount crossing is public; the owner stays private."]
  defp reveal(:transparent), do: [" Every address and amount is public."]
  defp reveal(_coinbase_or_mixed), do: []

  defp body(:fully, tx, _reward, _unit), do: ["value moved inside #{the(Kind.pools(tx))}."]

  # Value another pool gave (an Orchard spend into Ironwood) came in with the
  # transparent inputs, so the sentence names that pool too.
  defp body(:shielding, tx, _reward, unit) do
    {pools, zat} = moved(tx, 1)

    also =
      case left(tx) do
        [] -> ""
        from -> " and #{the(from)}"
      end

    [
      {:zec, zat},
      " #{unit} from #{io(tx, :in, "transparent input")}#{also} entered #{the(pools)}."
    ]
  end

  defp body(:deshielding, tx, _reward, unit) do
    {pools, _zat} = moved(tx, -1)

    [
      {:zec, outputs(tx)},
      " #{unit} left #{the(pools)} to #{io(tx, :out, "transparent output")}."
    ]
  end

  defp body(:migration, tx, _reward, unit) do
    {from, _zat} = moved(tx, -1)
    {to, zat} = moved(tx, 1)

    [
      {:zec, zat},
      " #{unit} moved from #{names(from)} to #{names(to)}."
    ]
  end

  defp body(:mixed, tx, _reward, _unit) do
    [
      "#{io(tx, :in, "transparent input")} and #{io(tx, :out, "output")}",
      " plus a shielded part in #{names(Kind.pools(tx))}."
    ]
  end

  defp body(:transparent, tx, _reward, unit) do
    [
      "#{io(tx, :in, "input")} → #{io(tx, :out, "output")}, ",
      {:zec, outputs(tx)},
      " #{unit}."
    ]
  end

  defp body(:coinbase, tx, nil, unit),
    do: [{:zec, Reward.coinbase(tx)}, " #{unit} paid out at #{height(tx)}."]

  # "paid out", not the spec's "issued": the total includes the miner's fees,
  # and the Lockbox's share is issued without being paid out.
  defp body(:coinbase, tx, reward, unit) do
    others = for %{to: to} = row <- reward.rows, to in [:stream, :founders], do: row

    fees =
      if reward.miner_fees > 0, do: [" (incl. ", {:zec, reward.miner_fees}, " fees)"], else: []

    miner = [
      {:zec, reward.coinbase - Enum.sum(for row <- others, do: row.zat)},
      " to the miner",
      fees
    ]

    [
      [{:zec, reward.coinbase}, " #{unit} paid out at #{height(tx)}: "],
      and_list([miner | for(row <- others, do: [{:zec, row.zat}, " to " <> row.name])]),
      ".",
      for(sentence <- extras(reward, unit), do: [" " | sentence])
    ]
  end

  # Each lockbox's share, then the fees ZIP 235 removed (60%); a block whose
  # fees all went to the miner says nothing about it.
  defp extras(reward, unit) do
    for(
      %{to: :lockbox, zat: zat, name: name} <- reward.rows,
      do: [{:zec, zat}, " #{unit} went to the #{name}."]
    ) ++
      if(is_integer(reward.removed) and reward.removed > 0,
        do: [
          [
            {:zec, reward.removed},
            " #{unit} of the ",
            {:zec, reward.fees},
            " #{unit} in fees was removed from supply."
          ]
        ],
        else: []
      )
  end

  # The pools value entered (sign 1) or left (-1), and how much; when none
  # did, every pool touched.
  defp moved(tx, sign) do
    pools = Kind.pools(tx)
    moved = for id <- pools, zat = sign * Kind.change(tx, id), zat > 0, do: {id, zat}
    ids = if moved == [], do: pools, else: Enum.map(moved, &elem(&1, 0))
    {ids, Enum.sum(for {_id, zat} <- moved, do: zat)}
  end

  # The pools value left, without moved/2's fallback to every pool touched.
  defp left(tx), do: for(id <- Kind.pools(tx), Kind.change(tx, id) < 0, do: id)

  defp outputs(tx), do: Enum.sum(for out <- Kind.outputs(tx), do: out["valueZat"])
  defp height(tx), do: "#" <> Format.int(tx["height"])

  # The inputs or outputs, post-quantum ones (v7, ZIP 273) by their own name:
  # "1 transparent output", "1 post-quantum output", or "2 transparent
  # outputs and 1 post-quantum output".
  defp io(tx, side, noun) do
    {classic, pq} =
      if side == :in, do: {tx["vin"], tx["pqvin"]}, else: {tx["vout"], tx["pqvout"]}

    pq_noun = "post-quantum " <> (noun |> String.split() |> List.last())

    case {classic || [], pq || []} do
      {classic, []} -> count(classic, noun)
      {[], pq} -> count(pq, pq_noun)
      {classic, pq} -> count(classic, noun) <> " and " <> count(pq, pq_noun)
    end
  end

  defp count(list, noun) do
    n = length(list || [])
    "#{Format.int(n)}\u00A0#{noun}#{if n != 1, do: "s"}"
  end

  defp the(pools), do: "the #{names(pools)} pool#{if length(pools) > 1, do: "s"}"
  defp names(pools), do: pools |> Enum.map(&String.capitalize/1) |> and_list() |> Enum.join()

  defp and_list([one]), do: [one]

  defp and_list(items) do
    {init, [last]} = Enum.split(items, -1)
    List.flatten([Enum.intersperse(init, ", "), " and ", last])
  end

  defp merge([a, b | rest]) when is_binary(a) and is_binary(b), do: merge([a <> b | rest])
  defp merge([part | rest]), do: [part | merge(rest)]
  defp merge([]), do: []

  defp capitalize([<<first::utf8, rest::binary>> | parts]),
    do: [String.upcase(<<first::utf8>>) <> rest | parts]

  defp capitalize(parts), do: parts
end
