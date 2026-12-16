defmodule ZcashExplorer.Transactions.Summary do
  @moduledoc """
  A transaction in one sentence (spec 8), with its own numbers. It feeds the
  transaction lead, og:description, Home's rows and the API's `summary`.
  """
  alias ZcashExplorer.Blocks.Reward
  alias ZcashExplorer.Format
  alias ZcashExplorer.Transactions.Kind

  @doc """
  The sentence as strings and `{:zec, zat}` amounts, so a page can mute the
  trailing zeros. It opens with the kind ("Deshielding: "), except with
  `kind: false`, for rows whose Kind column already says it. `unit:` names the
  network's coin ("ZEC", or "TAZ" on a test network). A count is bound to its
  noun with a no-break space, as on the board. A coinbase needs its block's
  `Blocks.Reward.at/1` to name the recipients; with nil it gives the total
  only.
  """
  def parts(tx, reward \\ nil, opts \\ []) do
    kind = Kind.of(tx)
    body = body(kind, tx, reward, Keyword.get(opts, :unit, "ZEC")) |> List.flatten() |> merge()

    if Keyword.get(opts, :kind, true),
      do: merge([Kind.label(kind) <> ": " | body]),
      else: capitalize(body)
  end

  @doc "The same sentence as plain text, for og:description and the API."
  def text(tx, reward \\ nil, opts \\ []) do
    Enum.map_join(parts(tx, reward, opts), fn
      {:zec, zat} -> Format.zec_plain(zat)
      text -> String.replace(text, "\u00A0", " ")
    end)
  end

  @doc """
  "What this means": fixed sentences per kind (the Transaction board's voice),
  with the transaction's own amount and pools. Amounts drop their trailing
  zeros, as the board's prose does ("the 70 ZEC").
  """
  def meaning(tx, unit \\ "ZEC") do
    case Kind.of(tx) do
      :deshielding ->
        {pools, _zat} = moved(tx, -1)

        receiving =
          if length(tx["vout"]) == 1,
            do: "t-address and everything it does",
            else: "t-addresses and everything they do"

        "From here on the #{short(outputs(tx))} #{unit} is public: anyone can follow the receiving " <>
          "#{receiving} next. Inside #{names(pools)}, the chain keeps no readable trace of who " <>
          "sent it or which notes it came from."

      :shielding ->
        {pools, zat} = moved(tx, 1)

        came_from =
          case left(tx) do
            [] ->
              "The transparent addresses it came from stay public."

            from ->
              "The transparent addresses that paid in stay public; the #{names(from)} part's sender does not."
          end

        "From here on the #{short(zat)} #{unit} is inside #{names(pools)}: the chain no longer shows " <>
          "who holds it or where it goes next. " <> came_from

      :fully ->
        "Everything happened inside #{names(Kind.pools(tx))}: the chain shows that this " <>
          "transaction exists and the fee it paid, but not who sent it, who received it or how much moved."

      :migration ->
        {from, _zat} = moved(tx, -1)
        {to, zat} = moved(tx, 1)

        "The #{short(zat)} #{unit} moved from #{names(from)} into #{names(to)}. Each pool keeps a " <>
          "public total, so the amount crossing between them is public; who owns it is not."

      :mixed ->
        "The transparent inputs and outputs are public, with their addresses and amounts. The " <>
          "part inside #{names(Kind.pools(tx))} is not: its senders, recipients and amounts stay hidden."

      :transparent ->
        "Nothing here is private: anyone can follow every address and amount, and everything " <>
          "those addresses do next."

      :coinbase ->
        "Every block starts with a coinbase: it pays out the new coins and the miner's share of " <>
          "the fees. Its recipients and amounts are public, like any transparent output."
    end
  end

  @doc """
  The flow section's sentence heading, with the transaction's own numbers
  (the board's "70 ZEC came out of Ironwood; the inside stays sealed").
  """
  def flow_title(tx, unit \\ "ZEC") do
    case Kind.of(tx) do
      :deshielding ->
        {pools, _zat} = moved(tx, -1)
        "#{short(outputs(tx))} #{unit} came out of #{names(pools)}; the inside stays sealed"

      :shielding ->
        {pools, zat} = moved(tx, 1)
        "#{short(zat)} #{unit} went into #{names(pools)}; the inside stays sealed"

      :fully ->
        "Only the fee came out of #{names(Kind.pools(tx))}; the inside stays sealed"

      :migration ->
        {from, _zat} = moved(tx, -1)
        {to, zat} = moved(tx, 1)
        "#{short(zat)} #{unit} crossed from #{names(from)} into #{names(to)}"

      :mixed ->
        "#{count(tx["vin"], "transparent input")} and #{count(tx["vout"], "output")}, " <>
          "with a sealed part in #{names(Kind.pools(tx))}"

      :transparent ->
        "#{short(outputs(tx))} #{unit} moved in the open, from #{count(tx["vin"], "input")} " <>
          "to #{count(tx["vout"], "output")}"

      :coinbase ->
        "#{short(Reward.coinbase(tx))} #{unit} paid out to #{count(tx["vout"], "output")}"
    end
  end

  defp short(zat), do: Format.zec_short(zat)

  defp body(:fully, tx, _reward, _unit),
    do: ["value moved inside #{the(Kind.pools(tx))}. Only the fee and the pool are public."]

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
      " #{unit} from #{count(tx["vin"], "transparent input")}#{also} entered #{the(pools)}.",
      " The recipient stays private."
    ]
  end

  defp body(:deshielding, tx, _reward, unit) do
    {pools, _zat} = moved(tx, -1)

    [
      {:zec, outputs(tx)},
      " #{unit} left #{the(pools)} to #{count(tx["vout"], "transparent output")}.",
      " The shielded sender stays private."
    ]
  end

  defp body(:migration, tx, _reward, unit) do
    {from, _zat} = moved(tx, -1)
    {to, zat} = moved(tx, 1)

    [
      {:zec, zat},
      " #{unit} moved from #{names(from)} to #{names(to)}.",
      " The amount crossing is public; the owner stays private."
    ]
  end

  defp body(:mixed, tx, _reward, _unit) do
    [
      "#{count(tx["vin"], "transparent input")} and #{count(tx["vout"], "output")}",
      " plus a shielded part in #{names(Kind.pools(tx))}."
    ]
  end

  defp body(:transparent, tx, _reward, unit) do
    [
      "#{count(tx["vin"], "input")} → #{count(tx["vout"], "output")}, ",
      {:zec, outputs(tx)},
      " #{unit}. Every address and amount is public."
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
      for(
        %{to: :lockbox, zat: zat} <- reward.rows,
        do: [" ", {:zec, zat}, " #{unit} went to the Lockbox."]
      ),
      # ZIP 235 removes 60% of the fees; a block whose fees all went to the
      # miner says nothing about it.
      if(is_integer(reward.removed) and reward.removed > 0,
        do: [
          " ",
          {:zec, reward.removed},
          " #{unit} of the ",
          {:zec, reward.fees},
          " #{unit} in fees was removed from supply."
        ],
        else: []
      )
    ]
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

  defp outputs(tx), do: Enum.sum(for out <- tx["vout"] || [], do: out["valueZat"])
  defp height(tx), do: "#" <> Format.int(tx["height"])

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
