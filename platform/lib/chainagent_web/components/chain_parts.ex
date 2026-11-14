defmodule ChainagentWeb.Components.ChainParts do
  @moduledoc """
  The pieces every chain page draws (`Chainagent.Research`): a chain as one tile,
  the Far view of `docs/product.md`, its Timeline, the dated planes in date order
  with the undated nodes last, and what its Graph draws and the words over it.

  The Timeline draws a chain as the site holds it now, or as one of its revisions
  recorded it (`from_revision/2`), the same way. Each node and each link sits at
  its own anchor, `node-<id>` and `link-<id>`, after the timeline's `prefix`. On a
  chain's own page each node and link with open disputes carries a diamond and
  their count (`dispute_mark/1`), and a link opens in the inspector from its
  relation.
  """

  use Phoenix.Component

  alias Chainagent.Research.Graph
  alias ChainagentWeb.Components.Shell
  alias Phoenix.LiveView.JS
  alias Regent.Primitives

  @kinds %{evidence: "Evidence", point: "Point", chain: "Chain"}
  @kind_names %{"evidence" => :evidence, "point" => :point, "chain" => :chain}
  @relations [:led_to, :supports, :contradicts, :related]
  @relation_names Map.new(@relations, &{Atom.to_string(&1), &1})

  # Each relation as the node it leaves says it, then as the node it reaches does.
  @relation_words %{
    led_to: {"Led to", "Because of"},
    supports: {"Supports", "Supported by"},
    contradicts: {"Contradicts", "Contradicted by"},
    related: {"Related", "Related"}
  }

  @refusals %{
    led_to_backward: "A cause can’t come after its effect.",
    led_to_loop: "That would make a loop.",
    reference_cycle: "That chain already leads back here.",
    unsupported_point: "Each point needs supporting evidence.",
    private_reference: "Publish the chains it refers to first.",
    not_in_chain: "Both ends must be in this chain.",
    not_evidence: "Only evidence has sources.",
    last_citation: "Evidence keeps one source at least.",
    target_removed: "Its node was removed. Dismiss it.",
    already_in_chain: "Already in this chain. Dismiss it."
  }

  @doc "The relations a link takes, in the order a person chooses from them."
  def relations, do: Enum.map(@relations, &{elem(@relation_words[&1], 0), &1})

  attr :id, :string, required: true
  attr :chain, :map, required: true, doc: "with `first_on`, `last_on` and `source_count` loaded"
  attr :href, :string, required: true
  slot :meta, doc: "more of the line under the title, such as its owner"

  @doc "A chain as one tile: its claim, its title, the dates its nodes span and its sources."
  def tile(assigns) do
    ~H"""
    <article id={@id} class="chain-tile">
      <.link navigate={@href} class="chain-tile__claim">{@chain.claim}</.link>
      <p class="chain-tile__title">{@chain.title}</p>
      <p class="chain-tile__meta">
        <span>{span(@chain.first_on, @chain.last_on)}</span>
        <span><.count value={@chain.source_count} one="source" many="sources" /></span>
        {render_slot(@meta)}
      </p>
    </article>
    """
  end

  attr :navigate, :string, required: true
  attr :variant, :string, default: "secondary", values: ~w(primary secondary quiet)
  attr :rest, :global
  slot :inner_block, required: true

  @doc "A step to another page that wears a button's look (`Regent.Primitives.button`)."
  def link_button(assigns) do
    ~H"""
    <.link navigate={@navigate} class={["rg-button", "rg-button--#{@variant}"]} {@rest}>
      <span class="rg-button__label">{render_slot(@inner_block)}</span>
    </.link>
    """
  end

  attr :id, :string, required: true
  attr :person, :map, required: true, doc: "the chain's `owner_person`"

  @doc "Who owns a chain, for the line under its title."
  def owner(assigns) do
    ~H"""
    <span class="chain-owner"><Shell.person_name id={@id} person={@person} /></span>
    """
  end

  attr :value, :integer, required: true
  attr :one, :string, required: true
  attr :many, :string, required: true

  @doc "A count and the word for what it counts."
  def count(assigns) do
    ~H"""
    <Primitives.figure value={Integer.to_string(@value)} /> {if @value == 1, do: @one, else: @many}
    """
  end

  attr :id, :string, required: true
  attr :prefix, :string, default: "", doc: "what each node's and link's anchor starts with"

  attr :planes, :list,
    required: true,
    doc: "`%{on, node_ids}`, as `Chainagent.Research.Graph.planes/1` gives them"

  attr :nodes, :map, required: true, doc: "each node by its id, with its citations' sources"
  attr :links, :list, required: true

  attr :select, :any,
    default: nil,
    doc: "the address that opens a node in the inspector, given its id; nil for none"

  attr :selected, :string, default: nil, doc: "the id of the node open in the inspector"

  attr :select_link, :any,
    default: nil,
    doc: "the address that opens a link in the inspector, given its id; nil for none"

  attr :selected_link, :string, default: nil, doc: "the id of the link open in the inspector"

  attr :disputed, :boolean,
    default: false,
    doc: "whether each node and link shows its open disputes, as the chain's own read counts them"

  attr :hidden, :list, default: [], doc: "the relations whose links the reader turned off"
  slot :reference, doc: "what a chain node shows of the chain it refers to, given the node"
  slot :node_actions, doc: "a node's own controls, given the node"
  slot :source_actions, doc: "a source's own controls, given its citation"
  slot :link_actions, doc: "a link's own controls, given the link"

  @doc "A chain's Timeline: its dated planes in date order, then its undated nodes."
  def timeline(assigns) do
    ~H"""
    <ol id={@id} class="chain-planes">
      <li :for={plane <- @planes} class="chain-plane">
        <h3 class="chain-plane__date">{plane_name(plane.on)}</h3>
        <ol class="chain-nodes">
          <.node_card
            :for={node_id <- plane.node_ids}
            node={Map.fetch!(@nodes, node_id)}
            nodes={@nodes}
            links={@links}
            prefix={@prefix}
            select={@select}
            selected={@selected}
            select_link={@select_link}
            selected_link={@selected_link}
            disputed={@disputed}
            hidden={@hidden}
            reference={@reference}
            node_actions={@node_actions}
            source_actions={@source_actions}
            link_actions={@link_actions}
          />
        </ol>
      </li>
    </ol>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :prefix, :string, required: true
  attr :select, :any, required: true
  attr :selected, :string, required: true
  attr :select_link, :any, required: true
  attr :selected_link, :string, required: true
  attr :disputed, :boolean, required: true
  attr :hidden, :list, required: true
  attr :reference, :list, required: true
  attr :node_actions, :list, required: true
  attr :source_actions, :list, required: true
  attr :link_actions, :list, required: true

  defp node_card(assigns) do
    ~H"""
    <li
      id={"#{@prefix}node-#{@node.id}"}
      class="chain-node"
      data-kind={@node.kind}
      data-selected={to_string(@selected == @node.id)}
    >
      <div class="chain-node__head">
        <Primitives.status class="chain-node__kind">{kind(@node.kind)}</Primitives.status>
        <.link :if={@select} patch={@select.(@node.id)} class="chain-node__title">
          {label(@node)}
        </.link>
        <span :if={!@select} class="chain-node__title">{label(@node)}</span>
        <.dispute_mark
          :if={@disputed and @node.open_dispute_count > 0}
          id={"#{@prefix}node-#{@node.id}-disputes"}
          count={@node.open_dispute_count}
        />
      </div>
      <div :if={@node.kind == :chain} class="chain-node__reference">
        {render_slot(@reference, @node)}
      </div>
      <.sources
        :if={@node.kind == :evidence}
        citations={@node.citations}
        source_actions={@source_actions}
      />
      <p :if={@node.comment} class="chain-node__comment">{@node.comment}</p>
      <.links
        node={@node}
        nodes={@nodes}
        links={@links}
        prefix={@prefix}
        hidden={@hidden}
        select_link={@select_link}
        selected_link={@selected_link}
        disputed={@disputed}
        anchored
        link_actions={@link_actions}
      />
      {render_slot(@node_actions, @node)}
    </li>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :prefix, :string, default: ""
  attr :anchored, :boolean, default: false, doc: "whether each link leaving it sits at its anchor"
  attr :hidden, :list, default: [], doc: "the relations whose links the reader turned off"
  attr :select_link, :any, default: nil, doc: "the address that opens a link, given its id"
  attr :selected_link, :string, default: nil
  attr :disputed, :boolean, default: false, doc: "whether each link shows its open disputes"
  attr :link_actions, :list, default: []

  @doc """
  A node's links, each to the node at its other end: those leaving it by their
  relation, then those reaching it, leaving out the relations turned off. With
  `select_link`, each relation opens its link in the inspector.
  """
  def links(assigns) do
    shown = Enum.reject(assigns.links, &(&1.relation in assigns.hidden))

    assigns =
      assign(assigns,
        leaving: Enum.filter(shown, &(&1.from_node_id == assigns.node.id)),
        reaching: Enum.filter(shown, &(&1.to_node_id == assigns.node.id))
      )

    ~H"""
    <ul :if={@leaving != [] or @reaching != []} class="chain-links">
      <li
        :for={link <- @leaving}
        id={@anchored && "#{@prefix}link-#{link.id}"}
        class="chain-link"
        data-selected={to_string(@selected_link == link.id)}
      >
        <.relation link={link} words={leaving(link.relation)} select_link={@select_link} />
        <a href={"##{@prefix}node-#{link.to_node_id}"}>{label(Map.fetch!(@nodes, link.to_node_id))}</a>
        <.dispute_mark
          :if={@disputed and link.open_dispute_count > 0}
          id={@anchored && "#{@prefix}link-#{link.id}-disputes"}
          count={link.open_dispute_count}
        />
        {render_slot(@link_actions, link)}
      </li>
      <li
        :for={link <- @reaching}
        class="chain-link"
        data-selected={to_string(@selected_link == link.id)}
      >
        <.relation link={link} words={reaching(link.relation)} select_link={@select_link} />
        <a href={"##{@prefix}node-#{link.from_node_id}"}>
          {label(Map.fetch!(@nodes, link.from_node_id))}
        </a>
        <.dispute_mark
          :if={@disputed and link.open_dispute_count > 0}
          count={link.open_dispute_count}
        />
      </li>
    </ul>
    """
  end

  attr :link, :map, required: true
  attr :words, :string, required: true
  attr :select_link, :any, required: true

  # A link's relation, which opens the link in the inspector where links open.
  defp relation(assigns) do
    ~H"""
    <.link :if={@select_link} patch={@select_link.(@link.id)} class="chain-link__relation">
      {@words}
    </.link>
    <span :if={!@select_link} class="chain-link__relation">{@words}</span>
    """
  end

  attr :id, :any, default: nil
  attr :count, :integer, required: true

  @doc """
  What marks a node or a link with open disputes: a diamond and how many, said in
  words to assistive tech, so it never rests on colour alone.
  """
  def dispute_mark(assigns) do
    ~H"""
    <span id={@id} class="chain-disputed">
      <Regent.Icons.icon name="diamond" />
      <Primitives.figure value={Integer.to_string(@count)} />
      <span class="visually-hidden">{if @count == 1, do: "open dispute", else: "open disputes"}</span>
    </span>
    """
  end

  attr :citations, :list, required: true
  attr :source_actions, :list, default: []

  @doc """
  An evidence node's sources, each linking out with who published it (the site it
  is on when nobody named a publisher), and how many when there is more than one.
  """
  def sources(assigns) do
    ~H"""
    <div class="chain-sources">
      <p :if={length(@citations) > 1} class="chain-sources__count">
        <.count value={length(@citations)} one="source" many="sources" />
      </p>
      <ul class="chain-sources__list">
        <li :for={citation <- @citations} class="chain-source">
          <a href={citation.source.url} target="_blank" rel="noopener noreferrer">
            {citation.source.title}
          </a>
          <span class="chain-source__note">{publisher(citation.source)}</span>
          <span :if={citation.source.published_on} class="chain-source__note">
            {date(citation.source.published_on)}
          </span>
          <Primitives.status :if={citation.first_hand} tone="info">First-hand</Primitives.status>
          {render_slot(@source_actions, citation)}
        </li>
      </ul>
    </div>
    """
  end

  @doc """
  A revision's chain as the Timeline and the Graph draw it, `%{planes, nodes, links,
  spine}`, with each citation's source taken from `sources`. The nodes come on their
  dated planes the way `Chainagent.Research.Graph.planes/1` orders them, by the order
  the revision lists them in, which is the order the site learned of them; the spine
  is `Chainagent.Research.Graph.spine/2`'s in that order. A chain node in it names
  the chain it refers to only by its id.
  """
  def from_revision(%{"nodes" => nodes, "citations" => citations, "links" => links}, sources) do
    sources = Map.new(sources, &{&1.id, &1})
    cited = Enum.group_by(citations, & &1["node_id"])

    nodes =
      Enum.map(nodes, fn node ->
        %{
          id: node["id"],
          kind: Map.fetch!(@kind_names, node["kind"]),
          title: node["title"],
          comment: node["comment"],
          event_on: node["event_on"] && Date.from_iso8601!(node["event_on"]),
          referenced_chain_id: node["referenced_chain_id"],
          citations:
            for citation <- Map.get(cited, node["id"], []) do
              %{
                id: citation["id"],
                first_hand: citation["first_hand"],
                source: Map.fetch!(sources, citation["source_id"])
              }
            end
        }
      end)

    planes =
      nodes
      |> Enum.sort_by(&{is_nil(&1.event_on), &1.event_on && Date.to_iso8601(&1.event_on)})
      |> Enum.chunk_by(& &1.event_on)
      |> Enum.map(fn [first | _] = plane ->
        %{on: first.event_on, node_ids: Enum.map(plane, & &1.id)}
      end)

    links =
      Enum.map(links, fn link ->
        %{
          id: link["id"],
          from_node_id: link["from_node_id"],
          to_node_id: link["to_node_id"],
          relation: Map.fetch!(@relation_names, link["relation"])
        }
      end)

    %{
      planes: planes,
      nodes: Map.new(nodes, &{&1.id, &1}),
      links: links,
      spine: Graph.spine_in_order(Enum.flat_map(planes, & &1.node_ids), links)
    }
  end

  attr :group, :string, default: nil, doc: "the chain node a chain open in place is drawn in"
  attr :planes, :list, required: true
  attr :nodes, :map, required: true
  attr :selected, :string, default: nil
  attr :opened, :map, default: %{}

  attr :myself, :any,
    default: nil,
    doc: "the chain page that opens and closes chain nodes in place; nil for none"

  @doc """
  A chain's words in its Graph: each plane's day and each node's name, keyed as the
  ChainGraph hook keys them. On a chain's page a chain node of the reader's own
  chain carries its Open or Close beside its name, the same press as in the
  Timeline; a mouse reaches it, and the keyboard has the Timeline's.
  """
  def graph_words(assigns) do
    ~H"""
    <span
      :for={plane <- @planes}
      id={"chain-graph-plane-#{graph_key(@group, plane_key(plane.on))}"}
      class="chain-graph__plane"
      data-graph-plane={graph_key(@group, plane_key(plane.on))}
      phx-mounted={JS.ignore_attributes(["style"])}
    >
      {plane_name(plane.on)}
    </span>
    <span
      :for={node <- in_order(@planes, @nodes)}
      id={"chain-graph-node-#{graph_key(@group, node.id)}"}
      class="chain-graph__label"
      data-graph-node={graph_key(@group, node.id)}
      data-selected={to_string(node.id == @selected)}
      phx-mounted={JS.ignore_attributes(["style"])}
    >
      <span class="chain-graph__name">{label(node)}</span>
      <span :if={@opened[node.id] == :unavailable} class="chain-graph__note">Not available</span>
      <button
        :if={
          @myself && node.kind == :chain && node.referenced_chain && @opened[node.id] != :unavailable
        }
        type="button"
        class="chain-graph__open"
        tabindex="-1"
        phx-click={if @opened[node.id], do: "close", else: "open"}
        phx-value-node={node.id}
        phx-target={@myself}
      >
        {if @opened[node.id], do: "Close", else: "Open"}
      </button>
    </span>
    """
  end

  @doc """
  A chain's structure as its Graph draws it (`assets/js/chain_graph/layout.ts`):
  its nodes in the order its planes list them, its links and its spine, each
  chain open in place (`opened`, by chain node id) the same way, and the nodes
  and links of the chain itself with open disputes (`disputed`, by id). No words.
  """
  def graph_data(chain, nodes, opened) do
    Jason.encode!(%{
      nodes: Enum.map(in_order(chain.planes, nodes), &graph_node(&1, opened[&1.id])),
      links: Enum.map(chain.links, &graph_link/1),
      spine: chain.spine,
      opened: Map.new(for {id, {:ok, shape}} <- opened, do: {id, graph_shape(shape)}),
      disputed: for(item <- chain.nodes ++ chain.links, item.open_dispute_count > 0, do: item.id)
    })
  end

  defp graph_shape(shape) do
    %{
      nodes: Enum.map(in_order(shape.planes, shape.nodes), &graph_node(&1, nil)),
      links: Enum.map(shape.links, &graph_link/1),
      spine: shape.spine
    }
  end

  defp graph_node(node, opened) do
    base = %{id: node.id, kind: node.kind, on: node.event_on && Date.to_iso8601(node.event_on)}

    if node.kind == :chain,
      do: Map.put(base, :reference, reference_state(node, opened)),
      else: base
  end

  # Whether a chain node's tile is shut, open in place, or not available to the reader.
  defp reference_state(%{referenced_chain: nil}, _opened), do: "gone"
  defp reference_state(_node, :unavailable), do: "gone"
  defp reference_state(_node, {:ok, _shape}), do: "open"
  defp reference_state(_node, nil), do: "closed"

  defp graph_link(link),
    do: %{id: link.id, from: link.from_node_id, to: link.to_node_id, relation: link.relation}

  defp in_order(planes, nodes), do: for(plane <- planes, id <- plane.node_ids, do: nodes[id])

  defp plane_key(nil), do: "undated"
  defp plane_key(day), do: Date.to_iso8601(day)

  defp graph_key(nil, key), do: key
  defp graph_key(group, key), do: "#{group}/#{key}"

  @doc "The sources a revision cites, by id, for `Chainagent.Research.list_sources/1`."
  def cited_sources(%{"citations" => citations}),
    do: citations |> Enum.map(& &1["source_id"]) |> Enum.uniq()

  @doc """
  What a node is called wherever another part of the page names it: its title; for
  a chain node, the title of the chain it refers to, or that it is not available
  to this reader; inside a revision, where that chain is not read, "Chain".
  """
  def label(%{kind: :chain, referenced_chain: %{title: title}}), do: title
  def label(%{kind: :chain, referenced_chain: nil}), do: "Not available"
  def label(%{kind: :chain}), do: "Chain"
  def label(%{title: title}), do: title

  @doc "Who published a source, or the site it is on when nobody named a publisher."
  def publisher(%{publisher: nil, url: url}), do: URI.parse(url).host
  def publisher(%{publisher: publisher}), do: publisher

  @doc "What waits in a chain's Inbox: its open suggestions and open disputes."
  def waiting(chain), do: chain.open_suggestion_count + chain.open_dispute_count

  @doc "What a page says when a change meets a newer revision of the chain."
  def conflict, do: "Changed elsewhere and reloaded. Try again."

  @doc """
  What a page says when one of the chain's rules refuses a change
  (`Chainagent.Research.Refused`), or nil for a code it has no words for.
  """
  def refusal(code), do: Map.get(@refusals, code)

  def kind(kind), do: Map.fetch!(@kinds, kind)
  def leaving(relation), do: elem(Map.fetch!(@relation_words, relation), 0)
  def reaching(relation), do: elem(Map.fetch!(@relation_words, relation), 1)

  @doc "A day as every chain page writes one, such as 3 Mar 2024."
  def date(%Date{} = date), do: Calendar.strftime(date, "%-d %b %Y")

  @doc "The days a chain's dated nodes span, or that it has none."
  def span(nil, nil), do: "Undated"
  def span(day, day), do: date(day)
  def span(first, last), do: "#{date(first)} – #{date(last)}"

  def plane_name(nil), do: "Undated"
  def plane_name(day), do: date(day)
end
