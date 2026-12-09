defmodule ChainagentWeb.Canvas.ChainPicture do
  @moduledoc """
  A chain's page as a canvas (`ChainagentWeb.Canvas`): the chain's own nodes in
  the first lane, in ink, under its claim; then a lane for every layer in the
  page's Layers list, in its order, each keeping its place and its colour
  whether it is on or off: each chain node's chain, at the revision it was
  pinned at, joined to its card; each attached chain, joined to the claim and
  told apart by its stance as well as its colour: supporting with a solid line
  and a plus, disputing with a broken line and a minus, neither with a dotted
  line and a diamond. The Lake, last in the list, adds the items of the chain's
  dates that no lane on cites, as dots.

  A node stands on its event date, else the date its earliest source was
  published, else in the Undated band at the foot. Its card shows Jev's label for
  its first labelled source, with the label's reason, and who published that
  source; Jev's reasons are public, and nothing private reaches a card. A card
  of the chain's own or an attached chain's node is as tall as the node's
  importance says, 3 the standard card; a pinned chain's cards are standard.

  A chain tied to a market shows the market's price beside the lanes, on each
  dated row it has a price for (`ChainagentWeb.Canvas` `price`).

  A Series' card says its reading and its move since its start day, in any
  lane. Each of the chain's own Series with a price to compare also runs as a
  line down a track of its own beside the lanes, to its latest price's day
  (`ChainagentWeb.Canvas` `series`), in its reading's look; its link to the
  point it bears on says its reading too.
  """

  alias ChainagentWeb.Canvas
  alias ChainagentWeb.Components.ChainParts

  @stances %{
    supports: %{mark: "circle-plus", line: :solid, word: "supports"},
    disputes: %{mark: "circle-minus", line: :dashed, word: "disputes"},
    none: %{mark: "diamond", line: :dotted, word: "related"}
  }
  @reference %{mark: "git-branch", line: :dashdot}
  @kind_marks %{
    evidence: "file-text",
    point: "circle-dot",
    chain: "git-branch",
    series: "chart-line"
  }
  @heights %{1 => 44, 2 => 50, 3 => 56, 4 => 68, 5 => 80}

  @doc "A stance's mark and line, as its lane and its row in Layers wear them."
  def stance_look(stance), do: Map.fetch!(@stances, stance)

  @doc "The look of a chain opened from one of the chain's own nodes."
  def reference_look, do: @reference

  @doc """
  The picture for `chain` (with its nodes and links), its node `selected`, the
  relations `hidden`, and `layers`, the Layers list in its order, each
  `%{key, on?, tone}` and either `kind: :reference` with its `node` and, while
  on, `shape` (`{:ok, shape}` or `:unavailable`), or `kind: :attached` with its
  `attachment` and `chain` (its nodes and links). `lake` is the Lake's items in
  the chain's dates while the Lake is on, else nil. `select` gives a node card's
  link (`{:patch, to}` or `{:navigate, to}`) and `toggle` a chain node's Open
  press, or nil for none. `price` is the tied market's `%{days, venue, url}`,
  its price by day, or nil for none. `closes` is each own Series' market's
  close by day, by the Series' id, between its start day and its last
  (`spans/1`), as far as it has been read.
  """
  def picture(chain, opts) do
    hidden = Keyword.fetch!(opts, :hidden)
    series = series(chain.nodes, opts[:select], Keyword.get(opts, :closes, %{}))

    main = %{
      key: "chain",
      on?: true,
      title: chain.title,
      href: nil,
      mark: nil,
      tone: :ink,
      line: :solid,
      links: links(chain.links, Map.new(chain.nodes, &{&1.id, &1}), "n-", hidden),
      cards:
        Enum.map(chain.nodes, fn node ->
          card(node, "n-#{node.id}", opts[:select].(node.id))
          |> sized(node)
          |> Map.merge(%{
            selected: node.id == opts[:selected],
            toggle:
              opts[:toggle] && node.kind == :chain && node.referenced_chain &&
                opts[:toggle].(node)
          })
        end)
    }

    lanes = [main | Enum.map(Keyword.fetch!(opts, :layers), &lane(&1, hidden))]
    rows = rows(lanes, Enum.map(series, & &1.day))

    Canvas.layout(rows, lanes,
      head: %{title: chain.title, text: chain.claim},
      dots: dots(opts[:lake], lanes, rows),
      price: opts[:price],
      series: series
    )
  end

  # Each of the chain's own Series with a reading, as its line down its track.
  defp series(nodes, select, closes) do
    for %{kind: :series, reading: %{} = reading} = node <- nodes do
      last = last_day(node)

      %{
        key: "s-#{node.id}",
        card: "n-#{node.id}",
        day: last,
        start_row: row_key(node.event_on),
        end_row: row_key(last),
        start: reading.start_price,
        latest: reading.latest_price,
        unit: (Map.get(node, :market) && Map.get(node.market, :unit)) || :percent,
        closes: Map.get(closes, node.id, %{}),
        title: ChainParts.label(node),
        link: select.(node.id),
        reading: reading.side,
        importance: node.importance,
        move: ChainParts.move(reading),
        sentence: ChainParts.sentence(node)
      }
    end
  end

  @doc "The day a Series' line ends on: its latest price's, or its start day when that is later."
  def last_day(%{event_on: start, reading: %{latest_hour: hour}}),
    do: Enum.max([start, DateTime.to_date(hour)], Date)

  @doc """
  Each of the chain's own Series with a reading as `{id, market_id, first,
  last}`: the days its line runs between, its start day and `last_day/1`, over
  which its market's closes are read (`Chainagent.Research.MarketPrice.series_closes/1`).
  """
  def spans(%{nodes: nodes}) do
    for %{kind: :series, reading: %{}} = node <- nodes,
        do: {node.id, node.market_id, node.event_on, last_day(node)}
  end

  defp lane(%{kind: :reference, node: node} = layer, hidden) do
    prefix = "r-#{node.id}-"
    to = fn id -> {:navigate, "/chains/#{node.referenced_chain_id}?node=#{id}"} end

    {cards, links} =
      case layer[:shape] do
        {:ok, shape} ->
          {for(
             plane <- shape.planes,
             id <- plane.node_ids,
             do: card(shape.nodes[id], prefix <> id, to.(id))
           ), links(shape.links, shape.nodes, prefix, hidden)}

        _closed ->
          {[], []}
      end

    %{
      key: "ref-#{node.id}",
      on?: layer.on?,
      title: ChainParts.label(node),
      href: "/chains/#{node.referenced_chain_id}",
      mark: @reference.mark,
      tone: layer.tone,
      line: @reference.line,
      join: {:card, "n-#{node.id}"},
      cards: Enum.map(cards, &Map.put(&1, :line, @reference.line)),
      links: links
    }
  end

  defp lane(%{kind: :attached, attachment: attachment, chain: layer} = entry, hidden) do
    look = stance_look(attachment.stance)
    prefix = "a-#{layer.id}-"
    to = fn id -> {:navigate, "/chains/#{layer.id}?node=#{id}"} end

    %{
      key: "a-#{layer.id}",
      on?: entry.on?,
      title: layer.title,
      href: "/chains/#{layer.id}",
      owner: layer.owner_person,
      mark: look.mark,
      tone: entry.tone,
      line: look.line,
      join: :claim,
      join_word: look.word,
      cards:
        Enum.map(
          layer.nodes,
          &(card(&1, prefix <> &1.id, to.(&1.id)) |> sized(&1) |> Map.put(:line, look.line))
        ),
      links: links(layer.links, Map.new(layer.nodes, &{&1.id, &1}), prefix, hidden)
    }
  end

  # The dated rows every lane's cards stand on, and the days the Series' lines
  # end on, in date order, then Undated.
  defp rows(lanes, ends) do
    for(%{cards: cards} <- lanes, card <- cards, do: card.day)
    |> Enum.concat(ends)
    |> Enum.uniq()
    |> Enum.sort_by(&{is_nil(&1), &1 && Date.to_iso8601(&1)})
    |> Enum.map(&%{key: row_key(&1), day: &1, label: ChainParts.plane_name(&1)})
  end

  @doc """
  The first and last dates the chain's picture stands on, its Series' lines'
  last days among them, nil when none is dated.
  """
  def dates(%{nodes: nodes}) do
    ends = for %{kind: :series, reading: %{}} = node <- nodes, do: last_day(node)

    case nodes |> Enum.map(&day/1) |> Enum.concat(ends) |> Enum.reject(&is_nil/1) do
      [] -> nil
      days -> Enum.min_max_by(days, & &1, Date)
    end
  end

  # The Lake's items no lane on cites, each in the latest dated row on or before
  # its day, the first dated row for one earlier still.
  defp dots(nil, _lanes, _rows), do: []

  defp dots(items, lanes, rows) do
    dated = Enum.filter(rows, & &1.day)

    cited =
      MapSet.new(for lane <- lanes, lane.on?, card <- lane.cards, id <- card.sources, do: id)

    for item <- items, item.id not in cited, dated != [] do
      day = item.published_on || DateTime.to_date(item.inserted_at)
      row = dated |> Enum.take_while(&(Date.compare(&1.day, day) != :gt)) |> List.last()

      %{
        key: "d-#{item.id}",
        row: (row || hd(dated)).key,
        href: "/sources/#{item.id}",
        title: item.title,
        label: item.label,
        origin: ChainParts.publisher(item),
        when: ChainParts.plane_name(day)
      }
    end
  end

  defp row_key(nil), do: "undated"
  defp row_key(day), do: Date.to_iso8601(day)

  # The links on, among `nodes` by id; a Series' link with its reading.
  defp links(links, nodes, prefix, hidden) do
    for link <- links,
        link.relation not in hidden,
        do: %{
          from: prefix <> link.from_node_id,
          to: prefix <> link.to_node_id,
          relation: link.relation,
          reading: if(link.relation == :bears_on, do: ChainParts.side(nodes[link.from_node_id]))
        }
  end

  # A Series' card: its reading's word beside its title, its move under it.
  defp card(%{kind: :series} = node, key, link) do
    day = day(node)

    %{
      key: key,
      row: row_key(day),
      day: day,
      kind: :series,
      link: link,
      title: ChainParts.label(node),
      mark: @kind_marks.series,
      kicker: ChainParts.kind(:series),
      reading: ChainParts.side(node),
      reading_word: node.reading && ChainParts.reading(node),
      sentence: ChainParts.figures(node),
      sources: []
    }
  end

  defp card(node, key, link) do
    sources = Enum.map(node.citations, & &1.source)
    source = Enum.find(sources, &(&1.label != nil))
    first = List.first(sources)
    day = day(node)

    {kicker, mark, label, reason} =
      case source do
        %{label: label, label_reason: reason} ->
          {word, icon, _tone} = ChainParts.label_parts(label)
          {word, icon, label, reason && ChainParts.label_reason(reason)}

        nil ->
          {ChainParts.kind(node.kind), Map.fetch!(@kind_marks, node.kind), nil, nil}
      end

    %{
      key: key,
      row: row_key(day),
      day: day,
      kind: node.kind,
      link: link,
      title: ChainParts.label(node),
      mark: mark,
      kicker: kicker,
      label: label,
      reason: reason,
      origin: first && ChainParts.publisher(first),
      when: ChainParts.plane_name(day),
      sources: Enum.map(sources, & &1.id)
    }
  end

  defp sized(card, node),
    do: Map.merge(card, %{importance: node.importance, h: Map.fetch!(@heights, node.importance)})

  @doc "The day a node stands on: its event date, else its earliest source's, else none."
  def day(%{event_on: %Date{} = day}), do: day

  def day(node) do
    node.citations
    |> Enum.map(& &1.source.published_on)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end
end
