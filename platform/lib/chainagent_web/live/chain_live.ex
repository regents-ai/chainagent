defmodule ChainagentWeb.ChainLive do
  @moduledoc """
  A chain as its reader sees it (`Chainagent.Research`): its claim as the
  headline, its Spine as a short numbered run of steps, then its canvas and its
  Timeline, two readings of the same chain. The canvas
  (`ChainagentWeb.Components.Canvas`, laid out by
  `ChainagentWeb.Canvas.ChainPicture`) puts each node on its date down the page,
  joined by the chain's links; the Timeline lists the dated planes in date order
  and the undated nodes last, each node and each link at its own anchor. The
  node named by `?node=` opens in the inspector beside them, or over them as a
  sheet on a narrow screen, and is the one marked on the canvas. On a narrow
  screen the two take turns under Timeline and Canvas tabs, the Timeline first,
  and the Timeline is the page alone where the canvas cannot be drawn. `?hide=`
  names the relations whose links the reader turned off, in both.

  Layers beside the canvas turn on and off, each a lane of its own: the public
  chains attached to this one, by stance, and each chain node's chain, which also
  opens in place in the Timeline, on the revision it was pinned at, read only; a
  chain the reader may not see shows as not available and nothing of it. Which
  are on is in the address, `?layers=`, the attached chains' ids and the chain
  nodes' ids, and changes by patch; with none named, the attached chains counted
  beside the claim are on, and those under Earlier claim and Hidden are off.

  Under the Timeline, Attached shows the public chains attached to it
  (`Chainagent.Research.Attachment`) as tiles, grouped by whether they support
  its claim, dispute it or neither, and how many support and dispute it shows
  beside the claim. Those answering an earlier claim, before its sentence
  changed, are listed apart under Earlier claim, each with its stance, until
  their author confirms it; those the chain's owner hid are listed last, for
  every reader, under Hidden, closed until opened, each with its stance. Neither
  is counted beside the claim. A signed-in reader attaches one of their own
  public chains to a public chain from there (`ChainagentWeb.ChainAttachLive`),
  and on their own tile changes its stance, confirms it against a changed claim
  or detaches it. The chain's owner hides an attached chain on its tile and
  unhides it. Attached to shows the public chains this one is attached to.

  Each source opens its own page (`ChainagentWeb.SourceLive`) and says whether the
  site could read it.

  The chain, its attachments and the attached chains on are read as the reader
  for the page, and again each time the shell says the chain or one of those
  layers changed (`Chainagent.Research.Chain.topic/1`, `ChainagentWeb.ShellLive.hear_layers/2`),
  which an attachment to it or from it does too, or that the site read one of its
  sources (`ChainagentWeb.ShellLive.cites/2`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Chain, Revision}
  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.ChainAttachLive
  alias ChainagentWeb.Components.{Canvas, ChainParts}
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.{Read, ShellLive}
  alias Regent.Primitives

  @load [
    :owner_person,
    :first_on,
    :last_on,
    :source_count,
    :supporting_count,
    :disputing_count
  ]
  @tile [:first_on, :last_on, :source_count, :owner_person]
  @page 50
  @stance_groups [
    {"supporting", "Supporting", :supports},
    {"disputing", "Disputing", :disputes},
    {"other", "Other", :none}
  ]
  @unchanged "That couldn’t be changed. Try again."
  @modes %{reporting: "Reporting", thesis: "Thesis", prediction: "Prediction"}
  @views [%{value: "timeline", label: "Timeline"}, %{value: "canvas", label: "Canvas"}]
  @layer_load [:owner_person, :links, nodes: [citations: :source]]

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
       attached: %Read{},
       attached_to: %Read{},
       layer_chains: %Read{},
       layers: nil,
       editable?: false,
       opened: %{},
       said: %{}
     )}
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
          hide: hide,
          layers: layers
        },
        socket
      ) do
    actor = account && Human.for_account(account)
    moved? = layers != socket.assigns.layers

    socket =
      assign(socket,
        id: id,
        lease: lease,
        account: account,
        actor: actor,
        chain_id: chain_id,
        node_id: node_id,
        hidden: hidden(hide),
        layers: layers
      )

    cond do
      socket.assigns.shown != {actor, chain_id} ->
        {:ok, socket |> assign(shown: {actor, chain_id}, opened: %{}) |> read()}

      moved? ->
        {:ok, layer(socket)}

      true ->
        {:ok, socket}
    end
  end

  # A layer turned on or off, in the address so the same layers open again.
  @impl true
  def handle_event("layer", %{"layer" => key}, socket) do
    %{chain_id: chain_id, node_id: node_id, hidden: hidden} = socket.assigns
    on = Canvas.address(Canvas.toggle(layers_on(socket.assigns), key))
    {:noreply, push_patch(socket, to: chain_path(chain_id, node_id, hidden, on))}
  end

  # A relation's links turned off or on again, in the address so they stay so.
  def handle_event("relation", %{"relation" => name}, socket) do
    %{chain_id: chain_id, node_id: node_id, hidden: hidden} = socket.assigns
    relation = Map.fetch!(Map.new(relation_names()), name)

    hidden =
      if relation in hidden,
        do: List.delete(hidden, relation),
        else: [relation | hidden]

    {:noreply,
     push_patch(socket, to: chain_path(chain_id, node_id, hidden, socket.assigns.layers))}
  end

  # The next page of attachments, under the ones on screen.
  def handle_event("more", %{"list" => list}, socket) do
    name = Map.fetch!(%{"attached" => :attached, "attached-to" => :attached_to}, list)
    {shown, more} = Map.fetch!(socket.assigns, name).value
    {:noreply, socket |> read_page(name, shown, more) |> layer()}
  end

  # The reader's own attachment to this chain with another stance, confirmed or
  # detached, or, by the chain's owner, an attachment hidden or shown again; the
  # page reads it again when the shell hears of the change.
  def handle_event("stance", %{"attachment" => id, "stance" => stance}, socket),
    do:
      {:noreply,
       attachment_change(
         socket,
         id,
         &Research.set_attachment_stance(&1, %{stance: stance}, &2)
       )}

  def handle_event(event, %{"attachment" => id}, socket)
      when event in ~w(confirm detach hide unhide),
      do: {:noreply, attachment_change(socket, id, attachment_action(event))}

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do: assign(socket, account: account, actor: Human.for_account(account))

  @impl true
  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})
    {attached, more_attached} = assigns.attached.value || {[], nil}
    {attached_to, more_attached_to} = assigns.attached_to.value || {[], nil}

    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: nodes,
        selected: assigns.node_id && Map.get(nodes, assigns.node_id),
        groups:
          for(
            {key, title, stance} <- @stance_groups,
            do: {key, title, Enum.filter(attached, &(counted?(&1) and &1.stance == stance))}
          ),
        earlier_attached: Enum.filter(attached, &(not &1.hidden and &1.earlier_claim)),
        hidden_attached: Enum.filter(attached, & &1.hidden),
        attached_shown: attached,
        more_attached: more_attached,
        attached_to_shown: attached_to,
        more_attached_to: more_attached_to,
        attachable?: assigns.actor != nil and chain.visibility == :public,
        standing?: chain.supporting_count > 0 or chain.disputing_count > 0
      )

    assigns =
      assign(assigns,
        picture: picture(assigns),
        layer_groups: layer_groups(assigns, layers_on(assigns))
      )

    ~H"""
    <article id="chain-page" class="chain-page" data-inspecting={to_string(@selected != nil)}>
      <.page_head title={@shown_chain.claim}>
        <:actions :if={@editable? or @standing?}>
          <a
            :if={@shown_chain.supporting_count > 0}
            id="chain-supporting"
            href="#chain-attached-supporting"
            class="rg-button rg-button--quiet"
          >
            <span class="rg-button__label">
              Supporting
              <Primitives.figure value={Integer.to_string(@shown_chain.supporting_count)} />
            </span>
          </a>
          <a
            :if={@shown_chain.disputing_count > 0}
            id="chain-disputing"
            href="#chain-attached-disputing"
            class="rg-button rg-button--quiet"
          >
            <span class="rg-button__label">
              Disputing <Primitives.figure value={Integer.to_string(@shown_chain.disputing_count)} />
            </span>
          </a>
          <ChainParts.link_button
            :if={@editable?}
            id="chain-edit"
            navigate={~p"/app/chains/#{@shown_chain.id}/edit"}
          >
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
      <ChainParts.private_notice :if={@shown_chain.visibility == :private} id="chain-private" />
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
              patch={chain_path(@shown_chain.id, node_id, @hidden, @layers)}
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

          <div :if={@shown_chain.nodes != []} id="chain-canvas-area" class="chain-canvas-area">
            <Canvas.canvas
              id="chain-canvas"
              picture={@picture}
              focus={@selected && "n-#{@selected.id}"}
            />
            <Canvas.layers
              :if={@layer_groups != []}
              id="chain-layers"
              groups={@layer_groups}
              myself={@myself}
            />
          </div>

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
              select={&chain_path(@shown_chain.id, &1, @hidden, @layers)}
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
            close={chain_path(@shown_chain.id, nil, @hidden, @layers)}
          />
        </aside>
      </div>

      <section
        :if={@attachable? or @attached_shown != []}
        id="chain-attached"
        class="chain-section"
        aria-labelledby="chain-attached-title"
      >
        <div class="chain-attached__head">
          <h2 id="chain-attached-title">Attached</h2>
          <.live_component
            :if={@attachable?}
            module={ChainAttachLive}
            id="chain-attach"
            lease={@lease}
            account={@account}
            chain={@shown_chain}
          />
        </div>
        <Primitives.notice :if={@attached.state in [:error, :stale]} tone="error">
          The attached chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>
        <Primitives.empty_state
          :if={@attached.state == :ready and @attached_shown == []}
          id="chain-attached-empty"
          title="No attachments"
        />
        <div
          :for={{key, title, attachments} <- @groups}
          :if={attachments != []}
          id={"chain-attached-#{key}"}
          class="chain-attached__group"
        >
          <h3>{title}</h3>
          <ul class="chain-tiles chain-tiles--row">
            <li :for={attachment <- attachments}>
              <.attached_tile
                id={"attached-#{attachment.id}"}
                attachment={attachment}
                chain={attachment.attached_chain}
                own?={own?(attachment, @actor)}
                owner?={@editable?}
                said={@said[attachment.id]}
                myself={@myself}
              />
            </li>
          </ul>
        </div>
        <div :if={@earlier_attached != []} id="chain-attached-earlier" class="chain-attached__group">
          <h3>Earlier claim</h3>
          <p class="chain-attached__note">
            These answered the claim before it changed, so they aren’t counted until their authors confirm them.
          </p>
          <ul class="chain-tiles chain-tiles--row">
            <li :for={attachment <- @earlier_attached}>
              <.attached_tile
                id={"attached-#{attachment.id}"}
                attachment={attachment}
                chain={attachment.attached_chain}
                own?={own?(attachment, @actor)}
                owner?={@editable?}
                said={@said[attachment.id]}
                myself={@myself}
              >
                <Primitives.status>{ChainParts.stance(attachment.stance)}</Primitives.status>
              </.attached_tile>
            </li>
          </ul>
        </div>
        <Primitives.disclosure
          :if={@hidden_attached != []}
          id="chain-attached-hidden"
          class="chain-attached__hidden"
          summary="Hidden"
        >
          <p class="chain-attached__note">
            The chain’s owner hid these. They aren’t counted.
          </p>
          <ul class="chain-tiles chain-tiles--row">
            <li :for={attachment <- @hidden_attached}>
              <.attached_tile
                id={"attached-#{attachment.id}"}
                attachment={attachment}
                chain={attachment.attached_chain}
                own?={own?(attachment, @actor)}
                owner?={@editable?}
                said={@said[attachment.id]}
                myself={@myself}
              >
                <Primitives.status>{ChainParts.stance(attachment.stance)}</Primitives.status>
              </.attached_tile>
            </li>
          </ul>
        </Primitives.disclosure>
        <.more :if={@more_attached} list="attached" myself={@myself} />
      </section>

      <section
        :if={@attached_to_shown != []}
        id="chain-attached-to"
        class="chain-section"
        aria-labelledby="chain-attached-to-title"
      >
        <h2 id="chain-attached-to-title">Attached to</h2>
        <ul class="chain-tiles chain-tiles--row">
          <li :for={attachment <- @attached_to_shown}>
            <.attached_tile
              id={"attached-to-#{attachment.id}"}
              attachment={attachment}
              chain={attachment.target_chain}
            >
              <Primitives.status :if={attachment.stance != :none}>
                {ChainParts.stance(attachment.stance)}
              </Primitives.status>
            </.attached_tile>
          </li>
        </ul>
        <.more :if={@more_attached_to} list="attached-to" myself={@myself} />
      </section>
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

  # The chain on its canvas, with the layers on.
  defp picture(assigns) do
    by_id = Map.new(assigns.layer_chains.value || [], &{&1.id, &1})

    attached =
      for attachment <- in_groups(assigns),
          layer = by_id[attachment.attached_chain_id],
          do: {attachment, layer}

    ChainPicture.picture(assigns.shown_chain,
      hidden: assigns.hidden,
      opened: assigns.opened,
      attached: attached,
      selected: assigns.node_id,
      select: &{:patch, chain_path(assigns.shown_chain.id, &1, assigns.hidden, assigns.layers)},
      toggle: fn node ->
        %{
          on?: Map.has_key?(assigns.opened, node.id),
          event: "layer",
          value: node.id,
          target: assigns.myself
        }
      end
    )
  end

  # The attached chains in the order Attached lists them: supporting, disputing,
  # neither, then those under Earlier claim, then the hidden.
  defp in_groups(assigns) do
    Enum.flat_map(assigns.groups, &elem(&1, 2)) ++
      assigns.earlier_attached ++ assigns.hidden_attached
  end

  # Layers: the chain nodes' chains, then the attached chains in their groups;
  # those under Earlier claim and Hidden say they start off.
  defp layer_groups(assigns, on) do
    inside =
      for node <- assigns.shown_chain.nodes, node.kind == :chain, node.referenced_chain != nil do
        look = ChainPicture.reference_look()

        Map.merge(look, %{
          key: node.id,
          title: ChainParts.label(node),
          on?: node.id in on
        })
      end

    attached = fn attachments ->
      for attachment <- attachments do
        chain = attachment.attached_chain

        Map.merge(ChainPicture.stance_look(attachment.stance), %{
          key: chain.id,
          title: chain.title,
          owner: chain.owner_person,
          on?: chain.id in on
        })
      end
    end

    ([%{key: "inside", title: "Inside", layers: inside}] ++
       for(
         {key, title, attachments} <- assigns.groups,
         do: %{key: key, title: title, layers: attached.(attachments)}
       ) ++
       [
         %{
           key: "earlier",
           title: "Earlier claim",
           note: "Off at first",
           layers: attached.(assigns.earlier_attached)
         },
         %{
           key: "hidden",
           title: "Hidden",
           note: "Off at first",
           layers: attached.(assigns.hidden_attached)
         }
       ])
    |> Enum.reject(&(&1.layers == []))
  end

  attr :id, :string, required: true
  attr :attachment, :map, required: true
  attr :chain, :map, required: true, doc: "the chain the tile shows, with its tile's fields"
  attr :own?, :boolean, default: false, doc: "whether it is the reader's own attachment"

  attr :owner?, :boolean,
    default: false,
    doc: "whether the reader owns the chain it is attached to"

  attr :said, :string, default: nil, doc: "the answer to the reader's last change of it"
  attr :myself, :any, default: nil
  slot :inner_block, doc: "more of the line under its title"

  # A chain attached to this one, or one this one is attached to, as a tile that
  # opens it; on the reader's own attachment, its stance to change, Confirm while
  # it answers an earlier claim, and Detach; for the owner of the chain it is
  # attached to, Hide, or Unhide once hidden.
  defp attached_tile(assigns) do
    ~H"""
    <ChainParts.tile id={@id} chain={@chain} href={~p"/chains/#{@chain.id}"}>
      <:meta>
        <ChainParts.owner id={"#{@id}-owner"} person={@chain.owner_person} />
        {render_slot(@inner_block)}
      </:meta>
      <:actions :if={@own? or @owner?}>
        <form
          :if={@own?}
          id={"#{@id}-stance"}
          class="chain-attached__stance"
          phx-change="stance"
          phx-target={@myself}
        >
          <input type="hidden" name="attachment" value={@attachment.id} />
          <div id={"#{@id}-stance-#{@attachment.stance}"} phx-update="ignore">
            <Primitives.segmented
              id={"#{@id}-stance-control"}
              label="Stance"
              name="stance"
              phx-hook="MotionTravel"
              options={ChainParts.stances()}
              value={Atom.to_string(@attachment.stance)}
            />
          </div>
        </form>
        <button
          :if={@own? and @attachment.earlier_claim}
          id={"#{@id}-confirm"}
          type="button"
          class="chain-edit__quiet"
          phx-click="confirm"
          phx-value-attachment={@attachment.id}
          phx-target={@myself}
          phx-disable-with="Confirming…"
        >
          Confirm
        </button>
        <button
          :if={@own?}
          id={"#{@id}-detach"}
          type="button"
          class="chain-edit__quiet"
          phx-click="detach"
          phx-value-attachment={@attachment.id}
          phx-target={@myself}
          phx-disable-with="Detaching…"
        >
          Detach
        </button>
        <button
          :if={@owner?}
          id={"#{@id}-#{if @attachment.hidden, do: "unhide", else: "hide"}"}
          type="button"
          class="chain-edit__quiet"
          phx-click={if @attachment.hidden, do: "unhide", else: "hide"}
          phx-value-attachment={@attachment.id}
          phx-target={@myself}
          phx-disable-with={if @attachment.hidden, do: "Unhiding…", else: "Hiding…"}
        >
          {if @attachment.hidden, do: "Unhide", else: "Hide"}
        </button>
        <div id={"#{@id}-said"} class="rg-field-errors" aria-live="polite">
          <p :if={@said}>{@said}</p>
        </div>
      </:actions>
    </ChainParts.tile>
    """
  end

  attr :list, :string, required: true, doc: "attached or attached-to"
  attr :myself, :any, required: true

  defp more(assigns) do
    ~H"""
    <div class="chain-more">
      <Primitives.button
        id={"chain-#{@list}-more"}
        type="button"
        variant="secondary"
        phx-click="more"
        phx-value-list={@list}
        phx-target={@myself}
        phx-disable-with="Loading…"
      >
        More
      </Primitives.button>
    </div>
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
          phx-click="layer"
          phx-value-layer={@node.id}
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
    <ChainParts.sources
      :if={@node.kind == :evidence}
      citations={@node.citations}
      prefix="inspector-"
    />
    <p :if={@node.comment} class="chain-node__comment">{@node.comment}</p>
    <ChainParts.links node={@node} nodes={@nodes} links={@links} hidden={@hidden} />
    """
  end

  # The chain's address with the node open in the inspector, if any, the
  # relations turned off, if any, in the order the page lists them, and the
  # layers on, when the reader chose them.
  defp chain_path(chain_id, node_id, hidden, layers) do
    hide = for {name, relation} <- relation_names(), relation in hidden, do: name
    query = Enum.reject([node: node_id, hide: Enum.join(hide, ",")], &(elem(&1, 1) in [nil, ""]))
    query = if layers, do: query ++ [layers: layers], else: query
    ~p"/chains/#{chain_id}?#{query}"
  end

  # The layers on: those the address names, or with none named, the attached
  # chains counted beside the claim.
  defp layers_on(%{layers: nil, attached: attached}) do
    {shown, _more} = attached.value || {[], nil}
    for attachment <- shown, counted?(attachment), do: attachment.attached_chain_id
  end

  defp layers_on(%{layers: layers}), do: Canvas.named(layers)

  # Reads the layers on that are not read yet: each chain node's chain at its
  # pinned revision, kept while it stays on, and the attached chains on, all in
  # one read as the reader; only chains attached to this one count, so the
  # address never brings in any other. The shell hears each attached chain on.
  defp layer(%{assigns: %{chain: %Read{value: %Chain{} = chain}}} = socket) do
    on = layers_on(socket.assigns)
    {shown, _more} = socket.assigns.attached.value || {[], nil}

    ids =
      for attachment <- shown,
          attachment.attached_chain_id in on,
          do: attachment.attached_chain_id

    opened =
      for node <- chain.nodes,
          node.kind == :chain and node.referenced_chain != nil and node.id in on,
          into: %{},
          do:
            {node.id,
             Map.get_lazy(socket.assigns.opened, node.id, fn ->
               open_reference(socket, node.id)
             end)}

    socket
    |> assign(:opened, opened)
    |> Read.now(:layer_chains, {reader(socket), ids}, fn ->
      read_layers(ids, socket.assigns.actor)
    end)
    |> ShellLive.hear_layers(ids)
  end

  defp layer(socket), do: socket

  defp read_layers([], _actor), do: {:ok, []}

  defp read_layers(ids, actor),
    do: Research.list_public_chains_listed(ids, load: @layer_load, actor: actor)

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
      socket
      |> Read.now(:chain, reader(socket), fn ->
        Research.get_chain_for_display(chain_id, actor: actor, load: @load)
      end)
      |> read_page(:attached, [], nil)
      |> read_page(:attached_to, [], nil)
      |> assign(:said, %{})

    case socket.assigns.chain.value do
      %Chain{} = chain ->
        socket |> assign(:editable?, editable?(actor, chain)) |> ShellLive.cites(chain) |> layer()

      _gone ->
        assign(socket, :editable?, false)
    end
  end

  # The attachments to the chain (`:attached`), or from it (`:attached_to`), on
  # screen, and where the next page starts, nil after the last.
  defp read_page(
         %{assigns: %{chain_id: chain_id, actor: actor}} = socket,
         name,
         shown,
         after_keyset
       ) do
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, name, reader(socket), fn ->
      with {:ok, page} <- list_page(name, chain_id, page: page, actor: actor) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end

  defp list_page(:attached, chain_id, opts),
    do:
      Research.list_chain_attachments(
        chain_id,
        [load: [:earlier_claim, attached_chain: @tile]] ++ opts
      )

  defp list_page(:attached_to, chain_id, opts),
    do: Research.list_attached_to(chain_id, [load: [target_chain: @tile]] ++ opts)

  defp reader(%{assigns: %{chain_id: chain_id, actor: actor}}),
    do: {chain_id, actor && actor.human_account_id}

  defp attachment_change(%{assigns: %{attached: attached, actor: actor}} = socket, id, change) do
    {shown, _more} = attached.value

    case Enum.find(shown, &(&1.id == id)) do
      nil -> socket
      attachment -> said(socket, id, change.(attachment, actor: actor))
    end
  end

  defp said(socket, id, :ok), do: update(socket, :said, &Map.delete(&1, id))
  defp said(socket, id, {:ok, _attachment}), do: said(socket, id, :ok)

  defp said(socket, id, {:error, _refused}),
    do: update(socket, :said, &Map.put(&1, id, @unchanged))

  defp attachment_action("confirm"), do: &Research.confirm_attachment/2
  defp attachment_action("detach"), do: &Research.detach_chain/2
  defp attachment_action("hide"), do: &Research.hide_attachment/2
  defp attachment_action("unhide"), do: &Research.unhide_attachment/2

  # Counted beside the claim: answering it as it stands, and not hidden.
  defp counted?(attachment), do: not attachment.hidden and not attachment.earlier_claim

  # The reader's own attachment, which they may change or detach.
  defp own?(_attachment, nil), do: false

  defp own?(attachment, actor),
    do: attachment.attached_chain.owner_id == actor.human_account_id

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
         {:ok, sources} <-
           Research.list_sources(ChainParts.cited_sources(snapshot), actor: actor) do
      {:ok, ChainParts.from_revision(snapshot, sources)}
    else
      _unavailable -> :unavailable
    end
  end
end
