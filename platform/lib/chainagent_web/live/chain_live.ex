defmodule ChainagentWeb.ChainLive do
  @moduledoc """
  A chain as its reader sees it (`Chainagent.Research`): its claim as the
  headline, its Spine as a short numbered run of steps, then its Graph and its
  Timeline, two readings of the same planes: the dated planes in date order and
  the undated nodes last. Each node and each link has its own anchor in the
  Timeline. The node named by `?node=` opens in the inspector beside them, or over
  them as a sheet on a narrow screen, and is the one marked in the Graph.

  The Graph is drawn on the GPU (`assets/js/hooks/chain_graph.ts`) from the
  chain's structure in `data-graph`, with every word on it placed from this page.
  The Timeline is its full equivalent, and the page alone where the Graph cannot be
  drawn. On a narrow screen the two take turns under Timeline and Graph tabs.
  `?hide=` names the relations whose links the reader turned off, in both.

  A chain node shows the chain it refers to as a tile, which opens in place on the
  revision it was pinned at, read only, in the Timeline and in the Graph at once; a
  chain the reader may not see shows as not available and nothing of it.

  The chain is read as the reader for the page, and again each time the shell
  says it changed (`Chainagent.Research.Chain.topic/1`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, Revision}
  alias ChainagentWeb.Components.ChainParts
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @load [:owner_person, :first_on, :last_on, :source_count]
  @modes %{reporting: "Reporting", thesis: "Thesis", prediction: "Prediction"}
  @zoom_levels [
    %{value: "far", label: "Far"},
    %{value: "middle", label: "Middle"},
    %{value: "near", label: "Near"}
  ]
  @views [%{value: "timeline", label: "Timeline"}, %{value: "graph", label: "Graph"}]

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(actor: nil, shown: :nobody, chain: %Read{}, editable?: false, opened: %{})}
  end

  # The chain changed: read again, keeping the references open as they are, since
  # each is pinned to its revision.
  @impl true
  def update(%{changed: true}, socket), do: {:ok, read(socket)}

  # The shell renders this with every update of its own, so the chain is read
  # again only for a different reader or chain.
  def update(
        %{
          id: id,
          lease: lease,
          account: account,
          chain_id: chain_id,
          node_id: node_id,
          hide: hide
        },
        socket
      ) do
    actor = account && Human.for_account(account)

    socket =
      assign(socket,
        id: id,
        lease: lease,
        actor: actor,
        chain_id: chain_id,
        node_id: node_id,
        hidden: hidden(hide)
      )

    if socket.assigns.shown == {actor, chain_id},
      do: {:ok, socket},
      else: {:ok, socket |> assign(shown: {actor, chain_id}, opened: %{}) |> read()}
  end

  @impl true
  def handle_event("open", %{"node" => node_id}, socket),
    do:
      {:noreply, update(socket, :opened, &Map.put(&1, node_id, open_reference(socket, node_id)))}

  def handle_event("close", %{"node" => node_id}, socket),
    do: {:noreply, update(socket, :opened, &Map.delete(&1, node_id))}

  # A relation's links turned off or on again, in the address so they stay so.
  def handle_event("relation", %{"relation" => name}, socket) do
    %{chain_id: chain_id, node_id: node_id, hidden: hidden} = socket.assigns
    relation = Map.fetch!(Map.new(relation_names()), name)

    hidden =
      if relation in hidden,
        do: List.delete(hidden, relation),
        else: [relation | hidden]

    {:noreply, push_patch(socket, to: chain_path(chain_id, node_id, hidden))}
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  @impl true
  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})

    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: nodes,
        selected: assigns.node_id && Map.get(nodes, assigns.node_id)
      )

    ~H"""
    <article id="chain-page" class="chain-page" data-inspecting={to_string(@selected != nil)}>
      <.page_head title={@shown_chain.claim}>
        <:actions :if={@editable?}>
          <ChainParts.link_button id="chain-edit" navigate={~p"/app/chains/#{@shown_chain.id}/edit"}>
            Edit
          </ChainParts.link_button>
        </:actions>
      </.page_head>

      <Primitives.notice :if={@chain.state == :stale} tone="error">
        The latest changes couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <p class="chain-meta">
        <span class="chain-meta__title">{@shown_chain.title}</span>
        <Primitives.status>{Map.fetch!(modes(), @shown_chain.mode)}</Primitives.status>
        <Primitives.status :if={@shown_chain.visibility == :private}>Private</Primitives.status>
        <span>{ChainParts.span(@shown_chain.first_on, @shown_chain.last_on)}</span>
        <span>
          <ChainParts.count value={@shown_chain.source_count} one="source" many="sources" />
        </span>
        <ChainParts.owner id="chain-owner" person={@shown_chain.owner_person} />
      </p>
      <p :if={@shown_chain.description} class="chain-description">{@shown_chain.description}</p>

      <section
        :if={@shown_chain.spine != []}
        id="chain-spine"
        class="chain-section"
        aria-labelledby="chain-spine-title"
      >
        <h2 id="chain-spine-title">Spine</h2>
        <ol :for={path <- @shown_chain.spine} class="chain-spine">
          <li :for={node_id <- path}>
            <.link
              patch={chain_path(@shown_chain.id, node_id, @hidden)}
              aria-current={to_string(node_id == @node_id)}
            >
              {ChainParts.label(Map.fetch!(@nodes, node_id))}
            </.link>
          </li>
        </ol>
      </section>

      <div
        :if={@shown_chain.links != []}
        id="chain-relations"
        class="chain-relations"
        role="group"
        aria-labelledby="chain-relations-title"
      >
        <span id="chain-relations-title" class="chain-relations__title">Links</span>
        <button
          :for={{name, relation} <- ChainParts.relations()}
          id={"chain-relation-#{relation}"}
          type="button"
          class="chain-relation"
          data-relation={relation}
          aria-pressed={to_string(relation not in @hidden)}
          phx-click="relation"
          phx-value-relation={relation}
          phx-target={@myself}
        >
          <span class="chain-relation__line" aria-hidden="true"></span>
          {name}
        </button>
      </div>

      <div class="chain-body">
        <div id="chain-views" class="chain-views">
          <div
            :if={@shown_chain.nodes != []}
            id="chain-view-control"
            class="chain-views__control"
            phx-update="ignore"
          >
            <Primitives.segmented
              id="chain-view"
              label="View"
              name="chain-view"
              phx-hook="MotionTravel"
              options={views()}
              value="timeline"
            />
          </div>

          <.graph
            :if={@shown_chain.nodes != []}
            chain={@shown_chain}
            nodes={@nodes}
            opened={@opened}
            selected={@selected && @selected.id}
            hidden={@hidden}
            myself={@myself}
          />

          <section id="chain-timeline" class="chain-section" aria-labelledby="chain-timeline-title">
            <h2 id="chain-timeline-title">Timeline</h2>
            <Primitives.empty_state
              :if={@shown_chain.nodes == []}
              id="chain-timeline-empty"
              title="No nodes"
            />
            <ChainParts.timeline
              id="chain-planes"
              planes={@shown_chain.planes}
              nodes={@nodes}
              links={@shown_chain.links}
              select={&chain_path(@shown_chain.id, &1, @hidden)}
              selected={@node_id}
              hidden={@hidden}
            >
              <:reference :let={node}>
                <.reference node={node} opened={@opened[node.id]} myself={@myself} />
              </:reference>
            </ChainParts.timeline>
          </section>
        </div>

        <aside
          :if={@selected}
          id="chain-inspector"
          class="chain-inspector"
          aria-labelledby="chain-inspector-title"
        >
          <.inspector
            node={@selected}
            nodes={@nodes}
            links={@shown_chain.links}
            hidden={@hidden}
            close={chain_path(@shown_chain.id, nil, @hidden)}
          />
        </aside>
      </div>
    </article>
    """
  end

  def render(assigns) do
    ~H"""
    <article id="chain-page" class="chain-page">
      <.page_head title="Chain" />
      <Primitives.notice :if={@chain.state == :error} tone="error">
        This chain couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state :if={@chain.state == :empty} id="chain-gone" title="Not available" />
    </article>
    """
  end

  defp modes, do: @modes
  defp views, do: @views
  defp zoom_levels, do: @zoom_levels

  attr :chain, :map, required: true
  attr :nodes, :map, required: true
  attr :opened, :map, required: true
  attr :selected, :string, required: true, doc: "the id of the node open in the inspector, or nil"
  attr :hidden, :list, required: true
  attr :myself, :any, required: true

  # The chain as a picture of its planes, drawn by the ChainGraph hook from
  # `data-graph`, which holds no words: every word on it is placed from here, over
  # the canvas, and hidden from assistive tech, which reads the Timeline instead.
  # Each chain open in place is drawn inside it, with its own words.
  defp graph(assigns) do
    ~H"""
    <section
      id="chain-graph"
      class="chain-section chain-graph"
      aria-labelledby="chain-graph-title"
      phx-hook="ChainGraph"
      phx-mounted={JS.ignore_attributes(["data-chain-graph-ready"])}
      data-graph={graph_data(@chain, @nodes, @opened)}
      data-selected={@selected}
      data-hidden={Enum.map_join(@hidden, ",", &Atom.to_string/1)}
    >
      <div class="chain-graph__head">
        <h2 id="chain-graph-title">Graph</h2>
        <div id="chain-zoom-control" phx-update="ignore">
          <Primitives.segmented
            id="chain-zoom"
            label="Zoom"
            name="chain-zoom"
            phx-hook="MotionTravel"
            options={zoom_levels()}
            value="middle"
          />
        </div>
      </div>
      <div class="chain-graph__stage">
        <div id="chain-graph-surface" class="chain-graph__surface" phx-update="ignore">
          <canvas
            class="chain-graph__canvas"
            data-chain-graph-canvas
            tabindex="0"
            role="img"
            aria-label="Picture of the Timeline"
            aria-details="chain-timeline"
            aria-keyshortcuts="ArrowUp ArrowDown ArrowLeft ArrowRight + - Escape"
          ></canvas>
        </div>
        <div class="chain-graph__words" aria-hidden="true">
          <div class="chain-graph__tile" data-graph-tile phx-mounted={JS.ignore_attributes(["style"])}>
            <p class="chain-graph__claim">{@chain.claim}</p>
            <p class="chain-graph__meta">
              <span>{ChainParts.span(@chain.first_on, @chain.last_on)}</span>
              <span><ChainParts.count value={@chain.source_count} one="source" many="sources" /></span>
            </p>
          </div>
          <.graph_words
            planes={@chain.planes}
            nodes={@nodes}
            selected={@selected}
            opened={@opened}
            myself={@myself}
          />
          <.graph_words
            :for={{chain_node_id, {:ok, shape}} <- @opened}
            group={chain_node_id}
            planes={shape.planes}
            nodes={shape.nodes}
          />
        </div>
      </div>
    </section>
    """
  end

  attr :group, :string, default: nil, doc: "the chain node a chain open in place is drawn in"
  attr :planes, :list, required: true
  attr :nodes, :map, required: true
  attr :selected, :string, default: nil
  attr :opened, :map, default: %{}
  attr :myself, :any, default: nil

  # A chain's words in the Graph: each plane's day and each node's name, keyed as
  # the hook keys them. A chain node of the reader's own chain carries its Open or
  # Close beside its name, the same press as in the Timeline; a mouse reaches it,
  # and the keyboard has the Timeline's.
  defp graph_words(assigns) do
    ~H"""
    <span
      :for={plane <- @planes}
      id={"chain-graph-plane-#{graph_key(@group, plane_key(plane.on))}"}
      class="chain-graph__plane"
      data-graph-plane={graph_key(@group, plane_key(plane.on))}
      phx-mounted={JS.ignore_attributes(["style"])}
    >
      {ChainParts.plane_name(plane.on)}
    </span>
    <span
      :for={node <- in_order(@planes, @nodes)}
      id={"chain-graph-node-#{graph_key(@group, node.id)}"}
      class="chain-graph__label"
      data-graph-node={graph_key(@group, node.id)}
      data-selected={to_string(node.id == @selected)}
      phx-mounted={JS.ignore_attributes(["style"])}
    >
      <span class="chain-graph__name">{ChainParts.label(node)}</span>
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

  attr :node, :map, required: true
  attr :opened, :any, required: true, doc: "nil while closed, else what it opened on"
  attr :myself, :any, required: true

  # A chain node's tile: the claim of the chain it refers to, linking to it, and
  # the revision it was pinned at, which opens here read only. Nothing of a chain
  # the reader may not see.
  defp reference(%{node: %{referenced_chain: nil}} = assigns), do: ~H""

  defp reference(assigns) do
    ~H"""
    <div class="chain-reference">
      <.link navigate={~p"/chains/#{@node.referenced_chain_id}"} class="chain-reference__claim">
        {@node.referenced_chain.claim}
      </.link>
      <div class="chain-reference__bar">
        <span class="chain-reference__revision">
          Revision <Primitives.figure value={Integer.to_string(@node.referenced_revision)} />
        </span>
        <Primitives.button
          id={"ref-#{@node.id}-toggle"}
          type="button"
          variant="secondary"
          arrow={false}
          phx-click={if @opened, do: "close", else: "open"}
          phx-value-node={@node.id}
          phx-target={@myself}
          aria-expanded={to_string(@opened != nil)}
          aria-controls={"ref-#{@node.id}"}
        >
          {if @opened, do: "Close", else: "Open"}
        </Primitives.button>
      </div>
      <div :if={@opened} id={"ref-#{@node.id}"} class="chain-reference__body">
        <p :if={@opened == :unavailable} class="chain-reference__gone">Not available</p>
        <Primitives.empty_state
          :if={match?({:ok, %{planes: []}}, @opened)}
          id={"ref-#{@node.id}-empty"}
          title="No nodes"
        />
        <ChainParts.timeline
          :if={@opened != :unavailable}
          id={"ref-#{@node.id}-planes"}
          prefix={"ref-#{@node.id}-"}
          planes={elem(@opened, 1).planes}
          nodes={elem(@opened, 1).nodes}
          links={elem(@opened, 1).links}
        >
          <:reference :let={nested}>
            <.link navigate={~p"/chains/#{nested.referenced_chain_id}"}>View</.link>
          </:reference>
        </ChainParts.timeline>
      </div>
    </div>
    """
  end

  attr :node, :map, required: true
  attr :nodes, :map, required: true
  attr :links, :list, required: true
  attr :hidden, :list, required: true
  attr :close, :string, required: true

  # Everything about one node.
  defp inspector(assigns) do
    ~H"""
    <div class="chain-inspector__head">
      <Primitives.status>{ChainParts.kind(@node.kind)}</Primitives.status>
      <.link patch={@close} id="chain-inspector-close" class="chain-inspector__close">Close</.link>
    </div>
    <h2 id="chain-inspector-title" class="chain-inspector__title">{ChainParts.label(@node)}</h2>
    <dl class="chain-facts">
      <div>
        <dt>Date</dt>
        <dd>{ChainParts.plane_name(@node.event_on)}</dd>
      </div>
      <div>
        <dt>Added</dt>
        <dd>{ChainParts.date(DateTime.to_date(@node.inserted_at))}</dd>
      </div>
      <div :if={@node.kind == :chain and @node.referenced_chain != nil}>
        <dt>Revision</dt>
        <dd><Primitives.figure value={Integer.to_string(@node.referenced_revision)} /></dd>
      </div>
    </dl>
    <p :if={@node.kind == :chain and @node.referenced_chain != nil} class="chain-inspector__claim">
      <.link navigate={~p"/chains/#{@node.referenced_chain_id}"}>
        {@node.referenced_chain.claim}
      </.link>
    </p>
    <ChainParts.sources :if={@node.kind == :evidence} citations={@node.citations} />
    <p :if={@node.comment} class="chain-node__comment">{@node.comment}</p>
    <ChainParts.links node={@node} nodes={@nodes} links={@links} hidden={@hidden} />
    """
  end

  # The chain's address with the node open in the inspector, if any, and the
  # relations turned off, if any, in the order the page lists them.
  defp chain_path(chain_id, node_id, hidden) do
    hide = for {name, relation} <- relation_names(), relation in hidden, do: name
    query = Enum.reject([node: node_id, hide: Enum.join(hide, ",")], &(elem(&1, 1) in [nil, ""]))
    ~p"/chains/#{chain_id}?#{query}"
  end

  # Each relation as `?hide=` names it, in the order the page lists them.
  defp relation_names,
    do:
      for({_label, relation} <- ChainParts.relations(), do: {Atom.to_string(relation), relation})

  # The relations `?hide=` turns off; any other word in it names none.
  defp hidden(nil), do: []

  defp hidden(hide) do
    names = String.split(hide, ",")
    for {name, relation} <- relation_names(), name in names, do: relation
  end

  defp in_order(planes, nodes), do: for(plane <- planes, id <- plane.node_ids, do: nodes[id])

  defp plane_key(nil), do: "undated"
  defp plane_key(day), do: Date.to_iso8601(day)

  defp graph_key(nil, key), do: key
  defp graph_key(group, key), do: "#{group}/#{key}"

  # The chain's structure as the Graph draws it (`assets/js/chain_graph/layout.ts`):
  # its nodes in the order its planes list them, its links and its spine, and each
  # chain open in place the same way. No words.
  defp graph_data(chain, nodes, opened) do
    Jason.encode!(%{
      nodes: Enum.map(in_order(chain.planes, nodes), &graph_node(&1, opened[&1.id])),
      links: Enum.map(chain.links, &graph_link/1),
      spine: chain.spine,
      opened: Map.new(for {id, {:ok, shape}} <- opened, do: {id, graph_shape(shape)})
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

  defp read(%{assigns: %{chain_id: chain_id, actor: actor}} = socket) do
    socket =
      Read.now(socket, :chain, {chain_id, actor && actor.human_account_id}, fn ->
        Research.get_chain_for_display(chain_id, actor: actor, load: @load)
      end)

    assign(socket, :editable?, editable?(actor, socket.assigns.chain.value))
  end

  defp editable?(%Human{} = actor, %Chain{} = chain), do: Research.can_edit_chain?(actor, chain)
  defp editable?(_actor, _chain), do: false

  # What a chain node opens on: the chain it refers to as its revision pinned
  # here recorded it, read as the reader, with each source it cites.
  defp open_reference(%{assigns: %{chain: %Read{value: chain}, actor: actor}}, node_id) do
    with %Chain{} <- chain,
         %{kind: :chain, referenced_chain: %Chain{}} = node <-
           Enum.find(chain.nodes, &(&1.id == node_id)),
         {:ok, %Revision{snapshot: snapshot}} <-
           Research.get_revision(node.referenced_chain_id, node.referenced_revision, actor: actor),
         {:ok, sources} <- Research.list_sources(ChainParts.cited_sources(snapshot)) do
      {:ok, ChainParts.from_revision(snapshot, sources)}
    else
      _unavailable -> :unavailable
    end
  end
end
