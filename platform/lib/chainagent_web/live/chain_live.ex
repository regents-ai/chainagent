defmodule ChainagentWeb.ChainLive do
  @moduledoc """
  A chain as its reader sees it (`Chainagent.Research`): its claim as the
  headline, its Spine as a short numbered run of steps, then its Timeline, the
  dated planes in date order and the undated nodes last. Each node and each link
  has its own anchor. The node named by `?node=` opens in the inspector beside the
  Timeline, or over it as a sheet on a narrow screen.

  A chain node shows the chain it refers to as a tile, which opens in place on the
  revision it was pinned at, read only; a chain the reader may not see shows as not
  available and nothing of it.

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
        %{id: id, lease: lease, account: account, chain_id: chain_id, node_id: node_id},
        socket
      ) do
    actor = account && Human.for_account(account)

    socket =
      assign(socket, id: id, lease: lease, actor: actor, chain_id: chain_id, node_id: node_id)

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
            <a href={"#node-#{node_id}"}>{ChainParts.label(Map.fetch!(@nodes, node_id))}</a>
          </li>
        </ol>
      </section>

      <div class="chain-body">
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
            select={&node_path(@shown_chain.id, &1)}
            selected={@node_id}
          >
            <:reference :let={node}>
              <.reference node={node} opened={@opened[node.id]} myself={@myself} />
            </:reference>
          </ChainParts.timeline>
        </section>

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
            close={~p"/chains/#{@shown_chain.id}"}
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
    <ChainParts.links node={@node} nodes={@nodes} links={@links} />
    """
  end

  defp node_path(chain_id, node_id), do: ~p"/chains/#{chain_id}?node=#{node_id}"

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
