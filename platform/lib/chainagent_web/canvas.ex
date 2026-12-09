defmodule ChainagentWeb.Canvas do
  @moduledoc """
  Where everything on a canvas stands (`ChainagentWeb.Components.Canvas`), worked
  out once on the server so the page only moves and scales the whole picture.

  Time runs down the page in `rows`, in the order given; a row is as tall as the
  tallest stack of cards any lane has in it, and a row nothing stands in is left
  out. A card is the standard height unless it brings its own.
  `lanes` stand side by side, left to right, in the order of the page's Layers
  list. Every lane keeps its place whether it is on or off, and its cards count
  toward the rows either way, so switching one on or off never moves the rest.

  Each lane on has one spine down through its cards. A link between two cards
  next to each other in the lane rides the spine; any other link leaves the
  card's right edge and runs down a gutter beside the lane, each in a slot of its
  own so no two overlap, ending in an arrowhead for "led to". A lane that
  answers the first lane's claim (`join: :claim`) runs its spine up to the claim
  at the top; a lane opened from a card (`join: {:card, key}`) is joined to that
  card. Each link's word sits at the first place along its path where it covers
  no card and no other word, or is left out.

  `dots` are the Lake's items on none of the lanes on: small marks in the free
  space of their row, a row growing only when it has no room left.

  `price` is a market's price beside the lanes, on the same rows: a quiet line
  down a narrow track left of the first lane, through each dated row the
  market has a price for, 0% at the track's left and 100% at its right, with
  each row's figure beside it.

  `series` are the first lane's Series, each a line down a track of its own as
  wide as the price's, between the price and the first lane: out of its card's
  left edge on its start row, at its start price, then down each later row its
  market has a close for to its latest price on its last row, which stands
  even with no card on it. The Series whose card is highest stands farthest
  left, so no line crosses another.

  Every position is in the picture's own units, before any zoom; `bounds` holds
  everything on, which the first view and Fit bring into the frame.
  """

  @card_w 216
  @card_h 56
  @stack_gap 8
  @row_pad 10
  @dot_row 56
  @cell 24
  @gutter 18
  @slot 12
  @lane_gap 40
  @left 24
  @top 72
  @head_y 64
  @head_h 80
  @right 32
  @bottom 56
  @word_h 18
  # The price track, and each Series' track: its line's width, then its
  # figures', then the gap to the next.
  @price_line 56
  @price_figures 40
  @price_gap 24
  @track @price_line + @price_figures + @price_gap

  @words %{
    led_to: "led to",
    supports: "supports",
    contradicts: "contradicts",
    related: "related",
    opens: "opens"
  }

  # A Series' link to its point says the Series' reading.
  @readings %{supports: "supports", disputes: "disputes", neither: "neither"}

  @doc "The chain colour of the layer at `index` in a Layers list: 1 to 8, wrapping."
  def tone(index), do: rem(index, 8) + 1

  @doc """
  Lays out `rows` (`%{key, label}`) and `lanes`, each `%{key, on?, cards, links}`
  with each card `%{key, row}`, and optionally its height `h`, and each link
  `%{from, to, relation}` between its own cards, a `bears_on` link with the
  `reading` of the Series it leaves, and optionally `join` (`:claim` with
  `join_word`, or `{:card, key}` for a card of an earlier lane). Options:
  `head`, the first lane's claim (`%{title, text}`) drawn at its top; `dots`,
  each `%{key, row}`; `price`, a market's `%{days}`, its price (a percentage)
  by day, for the rows with a `day`; `series`, each `%{key, card, start_row,
  end_row, start, latest, closes}`: the key of its card in the first lane, the
  rows its line starts and ends on, its start and latest price, and its
  market's close (a percentage) by day for the rows between. Lanes, cards,
  dots, the price and each Series keep every other field they came with; the
  price is left out when no row has one.
  """
  def layout(rows, lanes, opts \\ []) do
    head = opts[:head]
    dots = Enum.sort_by(opts[:dots] || [], & &1.key)
    series = opts[:series] || []
    top = if head, do: @head_y + @head_h + 40, else: @top

    used =
      MapSet.new(
        for(lane <- lanes, card <- lane.cards, do: card.row) ++
          Enum.map(dots, & &1.row) ++ Enum.map(series, & &1.end_row)
      )

    rows = Enum.filter(rows, &MapSet.member?(used, &1.key))
    price = priced(opts[:price], rows)
    tracks_x = if price, do: @left + @track, else: @left
    left = tracks_x + length(series) * @track
    stacks = stacks(lanes)
    heights = Map.new(rows, &{&1.key, row_h(Map.get(stacks, &1.key, 0))})

    # Which gutter slot each routed link takes depends only on the order of the
    # cards down the page, which the dots never change, so the lanes are placed
    # once, on the rows before any grows for its dots.
    first = place(lanes, stack_rows(rows, heights, top))
    {lanes_x, width} = lane_xs(first, left)
    # The claim stands at the top of the first lane, which is always on.
    head_box = head && Map.merge(head, %{x: left, y: @head_y, w: @card_w, h: @head_h})
    at_x = &(&1 |> Map.put(:x, lanes_x[&1.key]) |> shift_cards())

    heights = grow(rows, heights, top, Enum.map(first, at_x), dots, {left, width}, head_box)
    rows = stack_rows(rows, heights, top)
    row_y = Map.new(rows, &{&1.key, &1.y})
    on = lanes |> place(rows) |> Enum.map(at_x) |> Enum.filter(& &1.on?)
    cards = for lane <- on, card <- lane.cards, do: card
    by_key = Map.new(cards, &{&1.key, &1})
    {routes, taken} = routes(on, by_key, head_box, cards)
    dots = place_dots(rows, on, dots, {left, width}, head_box)
    height = rows |> Enum.map(&(&1.y + &1.h)) |> Enum.max(fn -> top end)
    price = price && track(price, rows)
    series = series_tracks(series, tracks_x, rows, by_key)

    %{
      width: width,
      height: height + @bottom,
      rows: rows,
      head: head_box,
      price: price,
      series: series,
      lanes:
        Enum.map(on, fn lane ->
          Map.merge(lane, %{
            w: @card_w,
            spine: spine(lane, head_box),
            routes: Map.get(routes, lane.key, [])
          })
        end),
      cards: Enum.sort_by(cards, &{row_y[&1.row], &1.lane_index, &1.y}),
      dots: dots,
      bounds: bounds(cards, head_box, dots, taken, routes, [price | series])
    }
  end

  # How tall each row's cards stand at most in any one lane, on or off: their
  # heights and the gaps between them.
  defp stacks(lanes) do
    for lane <- lanes, {row, cards} <- Enum.group_by(lane.cards, & &1.row), reduce: %{} do
      acc ->
        h = Enum.sum_by(cards, &card_h/1) + (length(cards) - 1) * @stack_gap
        Map.update(acc, row, h, &max(&1, h))
    end
  end

  defp row_h(0), do: @dot_row
  defp row_h(stack), do: stack + 2 * @row_pad

  defp card_h(card), do: Map.get(card, :h, @card_h)

  defp stack_rows(rows, heights, top) do
    {rows, _bottom} =
      Enum.map_reduce(rows, top, fn row, y ->
        h = Map.fetch!(heights, row.key)
        {Map.merge(row, %{y: y, h: h}), y + h}
      end)

    rows
  end

  # Each lane's cards on their rows, stacked in the order given, each a gap below
  # the last, and the links that ride its spine or run down its gutter, in their
  # slots.
  defp place(lanes, rows) do
    tops = Map.new(rows, &{&1.key, &1.y + @row_pad})

    lanes
    |> Enum.with_index()
    |> Enum.map(fn {lane, index} ->
      {cards, _next} =
        Enum.map_reduce(lane.cards, tops, fn card, next ->
          y = Map.fetch!(next, card.row)
          h = card_h(card)

          {Map.merge(card, %{y: y, w: @card_w, h: h, lane_index: index, tone: lane.tone}),
           Map.put(next, card.row, y + h + @stack_gap)}
        end)

      Map.merge(lane, %{cards: Enum.sort_by(cards, & &1.y), index: index})
    end)
    |> then(fn lanes -> Enum.map(lanes, &Map.put(&1, :paths, paths(&1, lanes))) end)
  end

  # The links a lane draws: those between its own cards, and the joins from one
  # of its cards to a lane opened from it. Each is on the spine, when its cards
  # are neighbours, or in a gutter slot of the lane.
  defp paths(lane, lanes) do
    order = lane.cards |> Enum.with_index(&{&1.key, &2}) |> Map.new()
    at = Map.new(lane.cards, &{&1.key, &1})

    own =
      for link <- Map.get(lane, :links, []),
          at[link.from] && at[link.to] && link.from != link.to,
          do:
            Map.put(
              link,
              :kind,
              if(abs(order[link.from] - order[link.to]) == 1, do: :spine, else: :gutter)
            )

    opened =
      for other <- lanes,
          match?({:card, _key}, other[:join]),
          {:card, key} = other.join,
          at[key],
          other.cards != [],
          do: %{from: key, to_lane: other.key, relation: :opens, kind: :gutter}

    {gutter, spine} = Enum.split_with(own ++ opened, &(&1.kind == :gutter))
    spine ++ slots(gutter, at, lanes)
  end

  # The gutter links of a lane in slots: the fewest such that no two links whose
  # spans down the page overlap share one.
  defp slots(links, at, lanes) do
    firsts = Map.new(lanes, &{&1.key, List.first(&1.cards)})

    links
    |> Enum.map(fn link ->
      y2 = if link[:to_lane], do: firsts[link.to_lane].y, else: at[link.to].y
      {a, b} = Enum.min_max([at[link.from].y, y2])
      {link, a, b}
    end)
    |> Enum.sort_by(fn {_link, a, b} -> {a, b} end)
    |> Enum.map_reduce([], fn {link, a, b}, ends ->
      slot = Enum.find_index(ends, &(&1 < a)) || length(ends)
      ends = if slot < length(ends), do: List.replace_at(ends, slot, b), else: ends ++ [b]
      {Map.put(link, :slot, slot), ends}
    end)
    |> elem(0)
  end

  # Each lane's left edge, from `left`, and the picture's width: a lane is as
  # wide as its cards and its gutter's slots.
  defp lane_xs(lanes, left) do
    {xs, right} =
      Enum.map_reduce(lanes, left, fn lane, x ->
        slots = lane.paths |> Enum.map(&(Map.get(&1, :slot, -1) + 1)) |> Enum.max(fn -> 0 end)
        {{lane.key, x}, x + @card_w + @gutter + slots * @slot + @lane_gap}
      end)

    {Map.new(xs), max(right - @lane_gap + @right, left + 2 * (@card_w + @lane_gap))}
  end

  defp shift_cards(lane),
    do: Map.update!(lane, :cards, fn cards -> Enum.map(cards, &Map.put(&1, :x, lane.x)) end)

  # ---- Lines ----

  defp spine(%{cards: []}, _head), do: nil

  defp spine(lane, head) do
    x = lane.x + div(@card_w, 2)
    last = List.last(lane.cards)
    y1 = if lane.index == 0 and head, do: head.y + head.h, else: hd(lane.cards).y - 12
    %{x: x, y1: y1, y2: last.y + last.h + 12}
  end

  # Every line of every lane on, with its word placed, by lane; and the boxes
  # the words took.
  defp routes(lanes, by_key, head, cards) do
    firsts = Map.new(lanes, &{&1.key, List.first(&1.cards)})
    joined = claim_joins(lanes, head)

    {drawn, _ports} =
      Enum.flat_map_reduce(lanes, %{}, fn lane, ports ->
        {paths, ports} =
          lane.paths
          |> Enum.filter(&((&1[:to_lane] && firsts[&1.to_lane]) || &1[:to]))
          |> Enum.map_reduce(ports, fn path, ports ->
            {points, ports} = points(path, lane, by_key, firsts, ports)

            {%{
               key: route_key(path),
               lane: lane.key,
               relation: path.relation,
               reading: path[:reading],
               points: points,
               arrow: path.relation in [:led_to, :opens],
               text: text(path),
               line: if(path.relation == :opens, do: :dashdot, else: nil)
             }, ports}
          end)

        {paths ++ Map.get(joined, lane.key, []), ports}
      end)

    obstacles = Enum.map(cards, &box/1) ++ if(head, do: [box(head)], else: [])

    {routes, taken} =
      Enum.map_reduce(drawn, [], fn route, taken ->
        word = word(route, obstacles ++ taken)
        taken = if word, do: [word | taken], else: taken
        {route |> Map.put(:word, word) |> Map.put(:d, d(route.points)), taken}
      end)

    {Enum.group_by(routes, & &1.lane), taken}
  end

  defp route_key(%{to_lane: lane, from: from}), do: "#{from}-#{lane}"
  defp route_key(%{from: from, to: to}), do: "#{from}-#{to}"

  defp text(%{relation: :bears_on, reading: reading}), do: Map.fetch!(@readings, reading)
  defp text(%{relation: relation}), do: Map.fetch!(@words, relation)

  # A spine link from one card's edge to its neighbour's; a gutter link out of
  # the right edge, down its slot and back in; a join from a card to the lane it
  # opens, along its slot to that lane's first card.
  defp points(%{kind: :spine, from: from, to: to}, lane, by_key, _firsts, ports) do
    {a, b} = {by_key[from], by_key[to]}
    x = lane.x + div(@card_w, 2)

    {if(a.y < b.y, do: [{x, a.y + a.h}, {x, b.y}], else: [{x, a.y}, {x, b.y + b.h}]), ports}
  end

  defp points(%{to_lane: to_lane} = path, lane, by_key, firsts, ports) do
    {a, b} = {by_key[path.from], firsts[to_lane]}
    gx = lane.x + @card_w + @gutter + path.slot * @slot
    {ya, ports} = port(a, ports)
    yb = b.y + div(b.h, 2) + 2
    {[{lane.x + @card_w, ya}, {gx, ya}, {gx, yb}, {b.x, yb}], ports}
  end

  defp points(path, lane, by_key, _firsts, ports) do
    {a, b} = {by_key[path.from], by_key[path.to]}
    gx = lane.x + @card_w + @gutter + path.slot * @slot
    {ya, ports} = port(a, ports)
    {yb, ports} = port(b, ports)
    {[{lane.x + @card_w, ya}, {gx, ya}, {gx, yb}, {lane.x + @card_w, yb}], ports}
  end

  # Where the next gutter line meets a card's right edge, each a step below the
  # last, so lines meeting one card never share a point.
  defp port(card, ports) do
    n = Map.get(ports, card.key, 0)
    {min(card.y + 18 + n * 10, card.y + card.h - 10), Map.put(ports, card.key, n + 1)}
  end

  # Each lane that answers the claim, joined to it by its spine run up and
  # across: the nearest lane lowest, so no join crosses another.
  defp claim_joins(_lanes, nil), do: %{}

  defp claim_joins(lanes, head) do
    joining = Enum.filter(lanes, &(&1[:join] == :claim and &1.cards != []))
    n = length(joining)
    step = if n > 1, do: min(12, div(head.h - 28, n - 1)), else: 0

    joining
    |> Enum.with_index()
    |> Map.new(fn {lane, j} ->
      y = head.y + head.h - 14 - j * step
      x = lane.x + div(@card_w, 2)

      {lane.key,
       [
         %{
           key: "claim-#{lane.key}",
           lane: lane.key,
           relation: :claim,
           points: [{x, hd(lane.cards).y - 12}, {x, y}, {head.x + head.w, y}],
           arrow: true,
           text: lane.join_word,
           line: lane.line
         }
       ]}
    end)
  end

  # The path through `points`, its corners rounded.
  defp d([{x, y} | rest]) do
    {segments, _prev} =
      rest
      |> Enum.with_index()
      |> Enum.map_reduce({x, y}, fn {{px, py}, i}, {lx, ly} ->
        case Enum.at(rest, i + 1) do
          nil ->
            {"L#{px} #{py}", {px, py}}

          {nx, ny} ->
            r = Enum.min([8, dist({lx, ly}, {px, py}) / 2, dist({px, py}, {nx, ny}) / 2])
            {ax, ay} = toward({px, py}, {lx, ly}, r)
            {bx, by} = toward({px, py}, {nx, ny}, r)
            {"L#{num(ax)} #{num(ay)} Q#{px} #{py} #{num(bx)} #{num(by)}", {px, py}}
        end
      end)

    Enum.join(["M#{x} #{y}" | segments], " ")
  end

  defp dist({x1, y1}, {x2, y2}), do: abs(x2 - x1) + abs(y2 - y1)

  defp toward({x, y}, {tx, ty}, r) do
    len = max(dist({x, y}, {tx, ty}), 1)
    {x + (tx - x) * r / len, y + (ty - y) * r / len}
  end

  defp num(v), do: Float.round(v, 1)

  # The first spot along the path, from its middle outward, where the word
  # covers no card and no other word; nil when there is none.
  defp word(%{text: nil}, _taken), do: nil

  defp word(route, taken) do
    w = String.length(route.text) * 7 + 14

    route.points
    |> along()
    |> Enum.map(fn {x, y} -> %{x: x - div(w, 2), y: y - div(@word_h, 2), w: w, h: @word_h} end)
    |> Enum.find(fn spot -> not Enum.any?(taken, &overlap?(spot, &1)) end)
    |> case do
      nil -> nil
      spot -> Map.put(spot, :text, route.text)
    end
  end

  # Points every 8 units along a path, the middle first, then outward.
  defp along(points) do
    spots =
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.flat_map(fn [{x1, y1}, {x2, y2}] ->
        n = max(div(dist({x1, y1}, {x2, y2}), 8), 1)
        for i <- 0..(n - 1), do: {round(x1 + (x2 - x1) * i / n), round(y1 + (y2 - y1) * i / n)}
      end)

    mid = div(length(spots), 2)

    spots
    |> Enum.with_index()
    |> Enum.sort_by(fn {_spot, i} -> abs(i - mid) end)
    |> Enum.map(&elem(&1, 0))
  end

  defp box(%{x: x, y: y, w: w, h: h}), do: %{x: x, y: y, w: w, h: h}

  defp overlap?(a, b),
    do:
      a.x < b.x + b.w + 4 and b.x < a.x + a.w + 4 and a.y < b.y + b.h + 2 and b.y < a.y + a.h + 2

  # ---- The price ----

  # The market's price on each row it has one for, nil when it has none.
  defp priced(nil, _rows), do: nil

  defp priced(%{days: days} = price, rows) do
    case for(row <- rows, row[:day], value = days[row.day], do: {row.key, value}) do
      [] -> nil
      on_rows -> Map.put(price, :on_rows, on_rows)
    end
  end

  # The track left of the lanes and the line down it: a point on each row it
  # has a price for, beside the row's first card.
  defp track(%{on_rows: on_rows} = price, rows) do
    at = Map.new(rows, &{&1.key, &1})
    unit = Map.get(price, :unit) || :percent
    range = price_range(Enum.map(on_rows, &elem(&1, 1)), unit)

    points =
      for {key, value} <- on_rows,
          do: %{key: key, x: at_price(@left, value, range), y: beside(at[key]), value: value}

    top = hd(points).y - div(@card_h, 2)
    bottom = List.last(points).y + div(@card_h, 2)

    price
    |> Map.drop([:days, :on_rows])
    |> Map.merge(%{
      unit: unit,
      x: @left,
      line_w: @price_line,
      w: @price_line + @price_figures,
      y: top,
      h: bottom - top,
      points: points,
      d: Enum.map_join(Enum.with_index(points), " ", &step/1)
    })
  end

  defp step({%{x: x, y: y}, 0}), do: "M#{x} #{y}"
  defp step({%{x: x, y: y}, _index}), do: "L#{x} #{y}"

  defp price_range(_values, :percent), do: {0.0, 100.0}

  defp price_range(values, _unit) do
    floats = Enum.map(values, &Decimal.to_float/1)

    case floats do
      [] ->
        {0.0, 100.0}

      list ->
        {lo, hi} = Enum.min_max(list)
        if hi - lo < 0.0001, do: {max(lo - 1.0, 0.0), hi + 1.0}, else: {lo, hi}
    end
  end

  # Where a price stands across a track whose left edge is `x`.
  defp at_price(x, value, {lo, hi}) do
    ratio = (Decimal.to_float(value) - lo) / max(hi - lo, 0.0001)
    clamped = ratio |> max(0.0) |> min(1.0)
    x + round(clamped * @price_line)
  end

  # Where a track's point stands down a row: beside the row's first card.
  defp beside(row), do: row.y + min(@row_pad + div(@card_h, 2), div(row.h, 2))

  # ---- The Series ----

  # Each Series' track, from `x`, the one whose card is highest farthest left:
  # its line out of its card's left edge at its start price, down through each
  # later row its market has a close for, to its latest price on its last row;
  # its start figure over that first stretch, its latest figure and move beside
  # the end, under it when the line ends on the row it starts on.
  defp series_tracks(series, x, rows, by_key) do
    index = rows |> Enum.with_index(&{&1.key, &2}) |> Map.new()

    series
    |> Enum.map(&{&1, Map.fetch!(by_key, &1.card)})
    |> Enum.sort_by(fn {_one, card} -> card.y end)
    |> Enum.with_index(fn {one, card}, i ->
      series_track(one, card, x + i * @track, rows, index)
    end)
  end

  defp series_track(one, card, x, rows, index) do
    y = card.y + div(card.h, 2)
    first = Map.fetch!(index, one.start_row)
    last = Map.fetch!(index, one.end_row)
    unit = Map.get(one, :unit) || :percent

    mid_values =
      for row <- Enum.slice(rows, (first + 1)..(last - 1)//1),
          value = row[:day] && one.closes[row.day],
          do: value

    range = price_range([one.start, one.latest | mid_values], unit)
    start = %{key: one.start_row, x: at_price(x, one.start, range), y: y}

    between =
      for row <- Enum.slice(rows, (first + 1)..(last - 1)//1),
          value = row[:day] && one.closes[row.day],
          do: %{key: row.key, x: at_price(x, value, range), y: beside(row)}

    {points, from, to} =
      if last > first do
        row = Enum.at(rows, last)
        finish = %{key: one.end_row, x: at_price(x, one.latest, range), y: beside(row)}
        {[start] ++ between ++ [finish], %{y: y - 9, value: one.start}, finish.y}
      else
        {[start], nil, y + 10}
      end

    top = y - div(@card_h, 2)
    bottom = to + div(@card_h, 2)
    figures = x + @price_line + 6

    one
    |> Map.delete(:closes)
    |> Map.merge(%{
      unit: unit,
      x: x,
      line_w: @price_line,
      w: @price_line + @price_figures,
      y: top,
      h: bottom - top,
      points: points,
      d: Enum.join(["M#{card.x} #{y}" | Enum.map(points, &"L#{&1.x} #{&1.y}")], " "),
      from: from && Map.put(from, :x, figures),
      to: %{x: figures, y: to, value: one.latest}
    })
  end

  # ---- The Lake's dots ----

  # Rows grow for the dots they cannot hold, a band of cells at a time.
  defp grow(_rows, heights, _top, _lanes, [], _across, _head), do: heights

  defp grow(rows, heights, top, lanes, dots, {left, width} = across, head) do
    lanes = Enum.filter(lanes, & &1.on?)
    wanted = Enum.frequencies_by(dots, & &1.row)
    cols = div(width - left - @right, @cell)

    rows
    |> stack_rows(heights, top)
    |> Map.new(fn row ->
      short = Map.get(wanted, row.key, 0) - length(cells(row, lanes, across, head))
      extra = if short > 0, do: div(short + cols - 1, cols) * @cell, else: 0
      {row.key, row.h + extra}
    end)
  end

  # The cells of a row, right of `left`, no card and no claim takes.
  defp cells(row, lanes, {left, width}, head) do
    blocked =
      for(
        lane <- lanes,
        card <- lane.cards,
        card.y < row.y + row.h,
        card.y + card.h > row.y,
        do: box(card)
      ) ++ if(head, do: [box(head)], else: [])

    for y <- Range.new(row.y + 4, row.y + row.h - @cell, @cell),
        x <- Range.new(left, width - @right - @cell, @cell),
        cell = %{x: x, y: y, w: @cell, h: @cell},
        not Enum.any?(blocked, &overlap?(cell, &1)),
        do: cell
  end

  defp place_dots(_rows, _lanes, [], _across, _head), do: []

  defp place_dots(rows, lanes, dots, across, head) do
    by_row = Enum.group_by(dots, & &1.row)

    for row <- rows,
        in_row = Map.get(by_row, row.key, []),
        in_row != [],
        free = row |> cells(lanes, across, head) |> Enum.sort_by(&:erlang.phash2({row.key, &1})),
        {dot, cell} <- Enum.zip(in_row, free),
        do: Map.merge(dot, %{x: cell.x + div(@cell, 2), y: cell.y + div(@cell, 2)})
  end

  # Everything on: its cards, the claim, the price's and the Series' tracks and
  # the lines with their words, and the dots beneath them. Dots wider than the
  # lanes on are the picture's surroundings, there to pan to; with no lane on,
  # the dots are the picture.
  defp bounds(cards, head, dots, words, routes, tracks) do
    points =
      for route <- routes |> Map.values() |> List.flatten(), {x, y} <- route.points, do: {x, y}

    marks = Enum.map(dots, &%{x: &1.x - 6, y: &1.y - 6, w: 12, h: 12})

    boxes =
      Enum.map(cards, &box/1) ++
        if(head, do: [box(head)], else: []) ++
        for(track <- tracks, track, do: box(track)) ++
        Enum.map(words, &box/1) ++ Enum.map(points, fn {x, y} -> %{x: x, y: y, w: 0, h: 0} end)

    case boxes do
      [] ->
        around(marks)

      boxes ->
        lanes = around(boxes)

        around(
          boxes ++ Enum.filter(marks, &(&1.x >= lanes.x and &1.x + &1.w <= lanes.x + lanes.w))
        )
    end
  end

  defp around([]), do: %{x: 0, y: 0, w: 0, h: 0}

  defp around(boxes) do
    x = boxes |> Enum.map(& &1.x) |> Enum.min()
    y = boxes |> Enum.map(& &1.y) |> Enum.min()
    right = boxes |> Enum.map(&(&1.x + &1.w)) |> Enum.max()
    bottom = boxes |> Enum.map(&(&1.y + &1.h)) |> Enum.max()
    %{x: x, y: y, w: right - x, h: bottom - y}
  end
end
