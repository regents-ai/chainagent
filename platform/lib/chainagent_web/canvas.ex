defmodule ChainagentWeb.Canvas do
  @moduledoc """
  Where everything on a canvas stands (`ChainagentWeb.Components.Canvas`), worked
  out once on the server so the page only moves and scales the whole picture.

  Time runs down the page in `rows`, in the order given; a row is as tall as the
  most cards any lane stacks in it, and a row with no card is left out. `lanes`
  stand side by side, left to right: a lane of cards, each card in its row, or a
  lane of marks, each mark level with the card it points at and joined to it.
  `lines` join two cards by their relation, as an arc on the cards' right side,
  or join a card to the top of a lane (`to_lane`), as a chain card does the
  layer it opens to. Every position is in the picture's own units, before any
  zoom.
  """

  @card_w 240
  @card_h 96
  @stack_gap 12
  @row_pad 20
  @lane_gap 72
  @mark_pitch 200
  @mark_inset 20
  @left 128
  @top 64
  @right 72
  @bottom 56

  @doc "A card's size, which every card shares."
  def card_size, do: {@card_w, @card_h}

  @doc """
  Lays out `rows` (`%{key, label}`), `lanes` (each `%{key, kind: :cards, cards}`
  with each card `%{key, row}`, or `%{key, kind: :marks, marks}` with each mark
  `%{key, card}`) and `lines` (`%{from, to, relation}` between card keys, or
  `%{from, to_lane}`). Lanes and cards keep every other field they came with.
  """
  def layout(rows, lanes, lines) do
    cards = for %{kind: :cards, cards: cards} <- lanes, card <- cards, do: card
    used = MapSet.new(cards, & &1.row)
    rows = Enum.filter(rows, &MapSet.member?(used, &1.key))
    stacks = stacks(lanes)

    {rows, bottom} =
      Enum.map_reduce(rows, @top, fn row, y ->
        high = Map.get(stacks, row.key, 1)
        h = high * @card_h + (high - 1) * @stack_gap + 2 * @row_pad
        {Map.merge(row, %{y: y, h: h}), y + h}
      end)

    row_y = Map.new(rows, &{&1.key, &1.y})

    {lanes, right} =
      Enum.map_reduce(lanes, @left, fn lane, x ->
        pitch = if lane.kind == :cards, do: @card_w + @lane_gap, else: @mark_pitch
        {Map.merge(lane, %{x: x, w: pitch - 16}), x + pitch}
      end)

    lanes = Enum.map(lanes, &place_lane(&1, row_y))

    placed =
      for %{kind: :cards, cards: cards} <- lanes, card <- cards, into: %{}, do: {card.key, card}

    lanes = Enum.map(lanes, &place_marks(&1, placed))
    by_lane = Map.new(lanes, &{&1.key, &1})

    %{
      width: right - @lane_gap + @right,
      height: bottom + @bottom,
      rows: rows,
      lanes: lanes,
      cards: placed |> Map.values() |> Enum.sort_by(&{&1.order_row, &1.lane_index, &1.y}),
      lines: lines |> Enum.flat_map(&line(&1, placed, by_lane)) |> spread_words(),
      joins: Enum.flat_map(lanes, &joins(&1, placed))
    }
  end

  # How many cards each row stacks at most in any one lane.
  defp stacks(lanes) do
    for %{kind: :cards, cards: cards} <- lanes,
        {row, in_row} <- Enum.frequencies_by(cards, & &1.row),
        reduce: %{} do
      acc -> Map.update(acc, row, in_row, &max(&1, in_row))
    end
  end

  defp place_lane(%{kind: :cards} = lane, row_y) do
    index = lane.x

    {cards, _seen} =
      Enum.map_reduce(lane.cards, %{}, fn card, seen ->
        n = Map.get(seen, card.row, 0)
        y = Map.fetch!(row_y, card.row) + @row_pad + n * (@card_h + @stack_gap)

        {Map.merge(card, %{
           x: lane.x,
           y: y,
           w: @card_w,
           h: @card_h,
           lane_index: index,
           order_row: y - n * (@card_h + @stack_gap)
         }), Map.put(seen, card.row, n + 1)}
      end)

    Map.merge(lane, %{
      cards: cards,
      spine: spine(lane.x + div(@card_w, 2), Enum.map(cards, & &1.y), @card_h)
    })
  end

  defp place_lane(%{kind: :marks} = lane, _row_y), do: lane

  defp place_marks(%{kind: :marks} = lane, placed) do
    x = lane.x + @mark_inset

    marks =
      for mark <- lane.marks,
          card = placed[mark.card],
          card != nil,
          do: Map.merge(mark, %{x: x, y: card.y + div(@card_h, 2)})

    Map.merge(lane, %{marks: marks, spine: spine(x, Enum.map(marks, & &1.y), 0)})
  end

  defp place_marks(lane, _placed), do: lane

  # The lane's own line, down through everything in it.
  defp spine(_x, [], _h), do: nil

  defp spine(x, ys, h),
    do: %{x: x, y1: Enum.min(ys) - 12, y2: Enum.max(ys) + h + 12}

  # A mark lane's joins: each card it marks, to its mark.
  defp joins(%{kind: :marks, marks: marks} = lane, placed) do
    for mark <- marks do
      card = Map.fetch!(placed, mark.card)
      %{lane: lane.key, card: card.key, x1: card.x + @card_w, x2: mark.x, y: mark.y}
    end
  end

  defp joins(_lane, _placed), do: []

  defp line(%{from: from, to_lane: lane_key} = line, placed, by_lane) do
    with %{} = card <- placed[from],
         %{cards: [first | _]} <- by_lane[lane_key] do
      {x1, y1} = {card.x + @card_w, card.y + div(@card_h, 2)}
      {x2, y2} = {first.x, first.y + div(@card_h, 2)}
      mid = div(x1 + x2, 2)
      {fx1, fx2} = {card.x + div(@card_w, 2), first.x + div(@card_w, 2)}

      [
        Map.merge(line, %{
          relation: :opens,
          d: "M#{x1} #{y1} C#{mid} #{y1} #{mid} #{y2} #{x2} #{y2}",
          far:
            "M#{fx1} #{y1} C#{div(fx1 + fx2, 2)} #{y1} #{div(fx1 + fx2, 2)} #{y2} #{fx2} #{y2}",
          word: nil
        })
      ]
    else
      _missing -> []
    end
  end

  defp line(%{from: from, to: to} = line, placed, _by_lane) do
    case {placed[from], placed[to]} do
      {%{} = a, %{} = b} -> [Map.merge(line, arc(a, b))]
      _missing -> []
    end
  end

  # A line's word that would sit on another's moves down until each reads alone.
  defp spread_words(lines) do
    {lines, _taken} =
      Enum.map_reduce(lines, [], fn
        %{word: %{x: x, y: y}} = line, taken ->
          y = free_y(x, y, taken)
          {put_in(line, [:word, :y], y), [{x, y} | taken]}

        line, taken ->
          {line, taken}
      end)

    lines
  end

  defp free_y(x, y, taken) do
    if Enum.any?(taken, fn {tx, ty} -> abs(tx - x) < 80 and abs(ty - y) < 14 end),
      do: free_y(x, y + 14, taken),
      else: y
  end

  # An arc out to the right of both cards, wider the further apart they stand.
  defp arc(a, b) do
    {ya, yb} = {a.y + div(@card_h, 2), b.y + div(@card_h, 2)}
    bulge = min(56, 18 + div(abs(yb - ya), 8))
    {xa, xb} = {a.x + @card_w, b.x + @card_w}
    edge = max(xa, xb) + bulge
    {ca, cb} = {a.x + div(@card_w, 2), b.x + div(@card_w, 2)}
    far_edge = max(ca, cb) + bulge + 24

    %{
      d: "M#{xa} #{ya} C#{edge} #{ya} #{edge} #{yb} #{xb} #{yb}",
      far: "M#{ca} #{ya} C#{far_edge} #{ya} #{far_edge} #{yb} #{cb} #{yb}",
      word: %{x: edge - div(bulge, 4) + 4, y: div(ya + yb, 2)}
    }
  end
end
