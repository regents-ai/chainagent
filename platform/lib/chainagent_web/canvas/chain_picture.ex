defmodule ChainagentWeb.Canvas.ChainPicture do
  @moduledoc """
  A chain's page as a canvas (`ChainagentWeb.Canvas`): the chain's own nodes in
  the first lane; each chain node the reader opened, as the chain it refers to at
  the revision it was pinned at, in a lane of its own beside it, joined to its
  card; then each attached chain switched on, in a lane of its own, told apart
  by its stance: supporting with a solid line and a plus, disputing with a
  broken line and a minus, neither with a dotted line and a diamond.

  A node stands on its event date, else the date its earliest source was
  published, else in the Undated band at the foot. Its card shows Jev's label for
  its first labelled source, with the label's reason, and who published that
  source; Jev's reasons are public, and nothing private reaches a card.
  """

  alias ChainagentWeb.Canvas
  alias ChainagentWeb.Components.ChainParts

  @stances %{
    supports: %{mark: "circle-plus", tone: "var(--ash-ink)", line: :solid},
    disputes: %{mark: "circle-minus", tone: "var(--ash-signal)", line: :dashed},
    none: %{mark: "diamond", tone: "var(--ash-quiet)", line: :dotted}
  }
  @reference %{mark: "git-branch", tone: "var(--ash-ink)", line: :dashdot}
  @kind_marks %{evidence: "file-text", point: "circle-dot", chain: "git-branch"}

  @doc "A stance's mark, tone and line, as its lane and its row in Layers wear them."
  def stance_look(stance), do: Map.fetch!(@stances, stance)

  @doc "The look of a chain opened from one of the chain's own nodes."
  def reference_look, do: @reference

  @doc """
  The picture for `chain` (with its nodes and links), its node `selected`, the
  relations `hidden`, the references `opened` (by chain node id, `{:ok, shape}`
  or `:unavailable`), the attached chains on (`[{attachment, chain}]`, each chain
  with its nodes and links), `select` giving a node card's link (`{:patch, to}` or `{:navigate, to}`) and
  `toggle` giving a chain node's Open press, or nil for none.
  """
  def picture(chain, opts) do
    hidden = Keyword.fetch!(opts, :hidden)
    opened = Keyword.fetch!(opts, :opened)

    main = %{
      key: "chain",
      kind: :cards,
      title: chain.title,
      href: nil,
      mark: nil,
      tone: "var(--ash-ink)",
      line: :solid,
      cards:
        Enum.map(chain.nodes, fn node ->
          card(node, "n-#{node.id}", "var(--ash-ink)", opts[:select].(node.id))
          |> Map.merge(%{
            selected: node.id == opts[:selected],
            toggle:
              opts[:toggle] && node.kind == :chain && node.referenced_chain &&
                opts[:toggle].(node)
          })
        end)
    }

    references =
      for node <- chain.nodes, match?({:ok, _shape}, opened[node.id]) do
        {:ok, shape} = opened[node.id]
        prefix = "r-#{node.id}-"
        to = fn id -> {:navigate, "/chains/#{node.referenced_chain_id}?node=#{id}"} end

        {lane(
           "ref-#{node.id}",
           ChainParts.label(node),
           "/chains/#{node.referenced_chain_id}",
           nil,
           @reference,
           for(
             plane <- shape.planes,
             id <- plane.node_ids,
             do: card(shape.nodes[id], prefix <> id, @reference.tone, to.(id))
           )
         ),
         links(shape.links, prefix, hidden) ++
           [%{from: "n-#{node.id}", to_lane: "ref-#{node.id}"}]}
      end

    attached =
      for {attachment, layer} <- Keyword.fetch!(opts, :attached) do
        look = stance_look(attachment.stance)
        prefix = "a-#{layer.id}-"
        to = fn id -> {:navigate, "/chains/#{layer.id}?node=#{id}"} end

        {lane(
           "a-#{layer.id}",
           layer.title,
           "/chains/#{layer.id}",
           layer.owner_person,
           look,
           Enum.map(layer.nodes, &card(&1, prefix <> &1.id, look.tone, to.(&1.id)))
         ), links(layer.links, prefix, hidden)}
      end

    lanes = [main | Enum.map(references ++ attached, &elem(&1, 0))]

    lines =
      links(chain.links, "n-", hidden) ++ Enum.flat_map(references ++ attached, &elem(&1, 1))

    Canvas.layout(rows(lanes), lanes, lines)
  end

  defp lane(key, title, href, owner, look, cards),
    do: %{
      key: key,
      kind: :cards,
      title: title,
      href: href,
      owner: owner,
      mark: look.mark,
      tone: look.tone,
      line: look.line,
      cards: Enum.map(cards, &Map.put(&1, :line, look.line))
    }

  # The dated rows every lane's cards stand on, in date order, then Undated.
  defp rows(lanes) do
    for(%{cards: cards} <- lanes, card <- cards, uniq: true, do: card.day)
    |> Enum.sort_by(&{is_nil(&1), &1 && Date.to_iso8601(&1)})
    |> Enum.map(&%{key: row_key(&1), label: ChainParts.plane_name(&1)})
  end

  defp row_key(nil), do: "undated"
  defp row_key(day), do: Date.to_iso8601(day)

  defp links(links, prefix, hidden) do
    for link <- links,
        link.relation not in hidden,
        do: %{
          from: prefix <> link.from_node_id,
          to: prefix <> link.to_node_id,
          relation: link.relation
        }
  end

  defp card(node, key, tone, link) do
    source = node.citations |> Enum.map(& &1.source) |> Enum.find(&(&1.label != nil))
    first = node.citations |> Enum.map(& &1.source) |> List.first()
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
      tone: tone
    }
  end

  @doc "The day a node stands on: its event date, else its earliest source's, else none."
  def day(%{event_on: %Date{} = day}), do: day

  def day(node) do
    node.citations
    |> Enum.map(& &1.source.published_on)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end
end
