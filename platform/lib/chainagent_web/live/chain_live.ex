defmodule ChainagentWeb.ChainLive do
  @moduledoc """
  A chain as its reader sees it (`Chainagent.Research`): its claim as the
  headline, its Spine as a short numbered run of steps, then its Graph and its
  Timeline, two readings of the same planes: the dated planes in date order and
  the undated nodes last. Each node and each link has its own anchor in the
  Timeline. The node named by `?node=`, or else the link named by `?link=`, opens
  in the inspector beside them, or over them as a sheet on a narrow screen; an
  open node is the one marked in the Graph.

  The Graph is drawn on the GPU (`assets/js/hooks/chain_graph.ts`) from the
  chain's structure in `data-graph`, with every word on it placed from this page.
  The Timeline is its full equivalent, and the page alone where the Graph cannot be
  drawn. On a narrow screen the two take turns under Timeline and Graph tabs.
  `?hide=` names the relations whose links the reader turned off, in both.

  The inspector lists the disputes of the node or link open in it, for anyone who
  may read the chain, and the count of open ones stands under the claim; the
  Timeline and the Graph mark what has any open. A signed-in reader who cannot
  edit the chain may dispute the node or link open in the inspector
  (`ChainagentWeb.ChainDisputeLive`) and suggest a change about the node open
  there (`ChainagentWeb.ChainSuggestLive`); its owner finds its Inbox from here,
  with what waits there.

  A chain node shows the chain it refers to as a tile, which opens in place on the
  revision it was pinned at, read only, in the Timeline and in the Graph at once; a
  chain the reader may not see shows as not available and nothing of it.

  The chain is read as the reader for the page, and again each time the shell
  says it changed (`Chainagent.Research.Chain.topic/1`); the disputes open in the
  inspector are read with it, and again when another node or link opens.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, Revision}
  alias ChainagentWeb.{ChainDisputeLive, ChainSuggestLive}
  alias ChainagentWeb.Components.{ChainParts, Shell}
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read
  alias Regent.Primitives

  @load [
    :owner_person,
    :first_on,
    :last_on,
    :source_count,
    :open_suggestion_count,
    :open_dispute_count
  ]
  @dispute_load [:source, :disputer]
  @states %{open: "Open", answered: "Answered", accepted: "Accepted"}
  @tones %{open: "info", answered: "neutral", accepted: "success"}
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
     |> assign(
       account: nil,
       actor: nil,
       shown: :nobody,
       chain: %Read{},
       disputes: %Read{},
       # The node or link whose disputes were read last: `{node_id, link_id}`.
       inspected: nil,
       editable?: false,
       opened: %{}
     )}
  end

  # The chain changed: read again, keeping the references open as they are, since
  # each is pinned to its revision.
  @impl true
  def update(%{changed: true}, socket), do: {:ok, socket |> read() |> read_disputes()}

  # The shell renders this with every update of its own, so the chain is read
  # again only for a different reader or chain.
  def update(
        %{
          id: id,
          lease: lease,
          account: account,
          chain_id: chain_id,
          node_id: node_id,
          link_id: link_id,
          hide: hide
        },
        socket
      ) do
    actor = account && Human.for_account(account)

    socket =
      assign(socket,
        id: id,
        lease: lease,
        account: account,
        actor: actor,
        chain_id: chain_id,
        node_id: node_id,
        link_id: if(node_id, do: nil, else: link_id),
        hidden: hidden(hide)
      )

    socket =
      if socket.assigns.shown == {actor, chain_id},
        do: socket,
        else: socket |> assign(shown: {actor, chain_id}, opened: %{}, inspected: nil) |> read()

    if socket.assigns.inspected == {node_id, socket.assigns.link_id},
      do: {:ok, socket},
      else: {:ok, read_disputes(socket)}
  end

  @impl true
  def handle_event("open", %{"node" => node_id}, socket),
    do:
      {:noreply, update(socket, :opened, &Map.put(&1, node_id, open_reference(socket, node_id)))}

  def handle_event("close", %{"node" => node_id}, socket),
    do: {:noreply, update(socket, :opened, &Map.delete(&1, node_id))}

  # A relation's links turned off or on again, in the address so they stay so.
  def handle_event("relation", %{"relation" => name}, socket) do
    %{chain_id: chain_id, hidden: hidden} = socket.assigns
    relation = Map.fetch!(Map.new(relation_names()), name)

    hidden =
      if relation in hidden,
        do: List.delete(hidden, relation),
        else: [relation | hidden]

    {:noreply, push_patch(socket, to: chain_path(chain_id, open(socket.assigns), hidden))}
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do: assign(socket, account: account, actor: Human.for_account(account))

  @impl true
  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})
    selected = assigns.node_id && Map.get(nodes, assigns.node_id)
    selected_link = assigns.link_id && Enum.find(chain.links, &(&1.id == assigns.link_id))

    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: nodes,
        selected: selected,
        selected_link: selected_link,
        inspecting?: selected != nil or selected_link != nil
      )

    ~H"""
    <article id="chain-page" class="chain-page" data-inspecting={to_string(@inspecting?)}>
      <.page_head title={@shown_chain.claim}>
        <:actions :if={@editable?}>
          <ChainParts.link_button id="chain-inbox" navigate={~p"/app/chains/#{@shown_chain.id}/inbox"}>
            Inbox <Primitives.figure value={Integer.to_string(ChainParts.waiting(@shown_chain))} />
          </ChainParts.link_button>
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
        <span id="chain-dispute-count" class="chain-meta__disputes">
          <Regent.Icons.icon name="diamond" />
          <ChainParts.count
            value={@shown_chain.open_dispute_count}
            one="open dispute"
            many="open disputes"
          />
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
              patch={chain_path(@shown_chain.id, [node: node_id], @hidden)}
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
              select={&chain_path(@shown_chain.id, [node: &1], @hidden)}
              selected={@node_id}
              select_link={&chain_path(@shown_chain.id, [link: &1], @hidden)}
              selected_link={@link_id}
              disputed
              hidden={@hidden}
            >
              <:reference :let={node}>
                <.reference node={node} opened={@opened[node.id]} myself={@myself} />
              </:reference>
            </ChainParts.timeline>
          </section>
        </div>

        <aside
          :if={@inspecting?}
          id="chain-inspector"
          class="chain-inspector"
          aria-labelledby="chain-inspector-title"
        >
          <.inspector
            :if={@selected}
            node={@selected}
            nodes={@nodes}
            links={@shown_chain.links}
            hidden={@hidden}
            select_link={&chain_path(@shown_chain.id, [link: &1], @hidden)}
            close={chain_path(@shown_chain.id, [], @hidden)}
          />
          <.link_inspector
            :if={@selected_link}
            link={@selected_link}
            nodes={@nodes}
            select={&chain_path(@shown_chain.id, [node: &1], @hidden)}
            close={chain_path(@shown_chain.id, [], @hidden)}
          />
          <.disputes
            disputes={@disputes}
            nodes={@nodes}
            select={&chain_path(@shown_chain.id, [node: &1], @hidden)}
          />
          <.live_component
            :if={@actor && not @editable?}
            module={ChainDisputeLive}
            id="chain-dispute"
            lease={@lease}
            account={@account}
            chain={@shown_chain}
            target={if @selected, do: {:node, @selected}, else: {:link, @selected_link}}
          />
          <.live_component
            :if={@actor && @selected && not @editable?}
            module={ChainSuggestLive}
            id="chain-suggest"
            lease={@lease}
            account={@account}
            chain={@shown_chain}
            node={@selected}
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
  defp states, do: @states
  defp tones, do: @tones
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
      data-graph={ChainParts.graph_data(@chain, @nodes, @opened)}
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
          <ChainParts.graph_words
            planes={@chain.planes}
            nodes={@nodes}
            selected={@selected}
            opened={@opened}
            myself={@myself}
          />
          <ChainParts.graph_words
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
  attr :select_link, :any, required: true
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
      <div :if={@node.contributor}>
        <dt>From</dt>
        <dd id="chain-inspector-from">
          <ChainParts.owner id="chain-inspector-from-person" person={@node.contributor} />
        </dd>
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
    <ChainParts.links
      node={@node}
      nodes={@nodes}
      links={@links}
      hidden={@hidden}
      select_link={@select_link}
      disputed
    />
    """
  end

  attr :link, :map, required: true
  attr :nodes, :map, required: true
  attr :select, :any, required: true
  attr :close, :string, required: true

  # Everything about one link: the nodes at its ends, each opening in its place.
  defp link_inspector(assigns) do
    ~H"""
    <div class="chain-inspector__head">
      <Primitives.status>Link</Primitives.status>
      <.link patch={@close} id="chain-inspector-close" class="chain-inspector__close">Close</.link>
    </div>
    <h2 id="chain-inspector-title" class="chain-inspector__title">
      {ChainParts.leaving(@link.relation)}
    </h2>
    <dl class="chain-facts">
      <div>
        <dt>From</dt>
        <dd>
          <.link id="chain-inspector-from-node" patch={@select.(@link.from_node_id)}>
            {ChainParts.label(Map.fetch!(@nodes, @link.from_node_id))}
          </.link>
        </dd>
      </div>
      <div>
        <dt>To</dt>
        <dd>
          <.link id="chain-inspector-to-node" patch={@select.(@link.to_node_id)}>
            {ChainParts.label(Map.fetch!(@nodes, @link.to_node_id))}
          </.link>
        </dd>
      </div>
      <div>
        <dt>Added</dt>
        <dd>{ChainParts.date(DateTime.to_date(@link.inserted_at))}</dd>
      </div>
    </dl>
    """
  end

  attr :disputes, Read, required: true
  attr :nodes, :map, required: true
  attr :select, :any, required: true

  # The disputes of what is open in the inspector, oldest first: each one's source,
  # its line, who sent it, and the owner's answer.
  defp disputes(assigns) do
    assigns = assign(assigns, :listed, assigns.disputes.value || [])

    ~H"""
    <section id="chain-disputes" class="chain-disputes" aria-labelledby="chain-disputes-title">
      <h3 id="chain-disputes-title">Disputes</h3>
      <p :if={@disputes.state in [:error, :stale]} class="chain-disputes__none">
        Couldn’t be loaded. Refresh the page to try again.
      </p>
      <p :if={@disputes.state == :empty} id="chain-disputes-none" class="chain-disputes__none">
        None
      </p>
      <ol :if={@listed != []} id="chain-dispute-list" class="chain-disputes__list">
        <li :for={dispute <- @listed} id={"dispute-#{dispute.id}"} class="chain-dispute">
          <div class="chain-dispute__head">
            <Primitives.status tone={Map.fetch!(tones(), dispute.state)}>
              {Map.fetch!(states(), dispute.state)}
            </Primitives.status>
            <span class="chain-source__note">
              {ChainParts.date(DateTime.to_date(dispute.inserted_at))}
            </span>
          </div>
          <p class="chain-source">
            <a href={dispute.source.url} target="_blank" rel="noopener noreferrer">
              {dispute.source.title}
            </a>
            <span class="chain-source__note">{ChainParts.publisher(dispute.source)}</span>
          </p>
          <blockquote class="inbox-item__reason">{dispute.reason}</blockquote>
          <p class="inbox-item__from">
            <span class="chain-owner">
              <Shell.person_name id={"dispute-#{dispute.id}-from"} person={dispute.disputer} />
            </span>
          </p>
          <div :if={dispute.answer} id={"dispute-#{dispute.id}-answer"} class="chain-dispute__answer">
            <span class="chain-dispute__label">Answer</span>
            <p>{dispute.answer}</p>
            <.link
              :if={dispute.answer_node_id && Map.has_key?(@nodes, dispute.answer_node_id)}
              patch={@select.(dispute.answer_node_id)}
            >
              {ChainParts.label(Map.fetch!(@nodes, dispute.answer_node_id))}
            </.link>
          </div>
        </li>
      </ol>
    </section>
    """
  end

  # The chain's address with what is open in the inspector, `[node: id]`,
  # `[link: id]` or `[]`, and the relations turned off, if any, in the order the
  # page lists them.
  defp chain_path(chain_id, open, hidden) do
    hide = for {name, relation} <- relation_names(), relation in hidden, do: name
    query = Enum.reject(open ++ [hide: Enum.join(hide, ",")], &(elem(&1, 1) in [nil, ""]))
    ~p"/chains/#{chain_id}?#{query}"
  end

  # What the address has open in the inspector now.
  defp open(%{node_id: node_id, link_id: link_id}),
    do: Enum.reject([node: node_id, link: link_id], &is_nil(elem(&1, 1)))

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

  defp read(%{assigns: %{chain_id: chain_id, actor: actor}} = socket) do
    socket =
      Read.now(socket, :chain, {chain_id, actor && actor.human_account_id}, fn ->
        Research.get_chain_for_display(chain_id, actor: actor, load: @load)
      end)

    assign(socket, :editable?, editable?(actor, socket.assigns.chain.value))
  end

  # The disputes of the node or link open in the inspector, as the reader may read
  # them; none while nothing is open.
  defp read_disputes(%{assigns: %{node_id: nil, link_id: nil}} = socket),
    do: socket |> Read.clear(:disputes) |> assign(:inspected, {nil, nil})

  defp read_disputes(
         %{assigns: %{chain_id: chain_id, node_id: node_id, link_id: link_id, actor: actor}} =
           socket
       ) do
    socket
    |> assign(:inspected, {node_id, link_id})
    |> Read.now(:disputes, {chain_id, node_id, link_id, actor && actor.human_account_id}, fn ->
      Research.list_chain_disputes(chain_id, %{node_id: node_id, link_id: link_id},
        actor: actor,
        load: @dispute_load
      )
    end)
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
