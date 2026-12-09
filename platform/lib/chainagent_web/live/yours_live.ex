defmodule ChainagentWeb.YoursLive do
  @moduledoc """
  Yours: what the signed-in person's agents kept from the Lake
  (`Chainagent.Research.Keep`), for a slice of time, an hour, a day or a week in
  UTC, as the Feed slices it, named in the reader's own zone
  (`ChainagentWeb.TimeZone`). Above them, how many items arrived in the Lake in
  the slice and how many of those kept are kept, placed and loose
  (`Chainagent.Research.Lake.kept/2`); then when each paired agent last read its
  changes. The keeps come grouped by Jev's label, Hype, Fact and Signal, then
  the ones with no label, each saying Waiting, Unlabelled or Private, each with its title,
  where it came from, its private reason, the agent that kept it and the chain it
  is on, waiting for, or Loose.

  Each keep is steered with one press: Approve, its bearing on its chain's
  claim (For, Against or Neither), Move to another chain or Loose, and Remove
  (`Chainagent.Research` `review_keep`, `set_keep_bearing`, `move_keep`,
  `remove_keep`). Moving to another chain asks its bearing on that chain's claim
  first, one press of For, Against or Neither, or Cancel; Loose takes none. Each
  offers Undo while the page is open, which does the opposite: back to the state
  or bearing before, and back on the chain it was placed on, with the bearing it
  had, placed again at the chain's revision now. A removed keep stays listed as Removed, and Approve
  takes it back.

  A keep changed anywhere, and an item Jev labels, read the slice again as the
  shell hears it (`Chainagent.Research.Keep.topic/1`,
  `Chainagent.Research.Source.lake_topic/0`); a chain the person makes or
  changes, here or by their agent, reads Move's chains again
  (`Chainagent.Research.Chain.owner_topic/1`). The feeds' words and the reasons
  are shown as text, never as markup.

  It shows as a list, or as the Edition (`ChainagentWeb.Components.Edition`):
  the items in columns by Jev's label, one card per item, holding a row for
  each of its keeps with its chain, state and private reason, steered as in
  the list; and the
  person's chains in a row above, each folding open in place to show its items
  on their dated planes, the ones placed from this slice marked New; Loose
  folds open to the slice's loose keeps. Fold hides the placed keeps, which are
  on their chains, and a card whose keeps are all placed. Or it shows as the
  Canvas (`ChainagentWeb.Canvas.FeedPicture`): the items kept down the page by
  when they were first kept, marked by Jev's label, with the person's chains as
  layers to turn on, each showing where the items kept for it sit; steering
  stays in the list, the Edition and the River, and no reason reaches the
  Canvas. Or it shows as the River (`ChainagentWeb.Components.River`): the items
  newest kept first, each once, with its first reason and whether it is loose,
  beside the person's chains on as columns, each line joining an item to its
  chain, dotted while it waits; Steer opens a row's keeps, steered as in the
  list. The Canvas and the River share their chains, colours and Layers
  (`ChainagentWeb.FeedChains`). The view and the layers on are in the address
  and change by patch, so the slice on screen stays; the chain open is read
  again with the slice.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.{Agents, Research}
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Canvas.FeedPicture
  alias ChainagentWeb.Components.{Canvas, ChainParts, Edition, River}
  alias ChainagentWeb.{FeedChains, LakeLive, Read, TimeZone}
  alias ChainagentWeb.Live.Session
  alias Phoenix.LiveView.JS
  alias Regent.{Icons, Primitives}
  alias RegentAgents.Person

  @page 50
  @sizes [
    %{value: "hour", label: "Hour"},
    %{value: "day", label: "Day"},
    %{value: "week", label: "Week"}
  ]
  @size_names %{"hour" => :hour, "day" => :day, "week" => :week}
  @groups [hype: "Hype", fact: "Fact", signal: "Signal", none: "No label"]
  @failed "That didn’t go through. Refresh the page and try again."

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       account: nil,
       shown: :nobody,
       slice: Slice.at(:day, DateTime.utc_now()),
       counts: %Read{},
       keeps: %Read{},
       agents: %Read{},
       chains: %Read{},
       undo: %{},
       moving: %{},
       notice: nil,
       view: :list,
       layers: nil,
       full?: false,
       folded: false,
       open: nil,
       open_chain: %Read{}
     )}
  end

  # A keep changed, or an item was labelled: the slice is read again.
  @impl true
  def update(%{changed: true}, socket), do: {:ok, socket |> read_slice() |> read_open()}

  # The person made a chain, or changed one: Move offers their chains as they read now.
  def update(%{chains_changed: true}, socket),
    do: {:ok, socket |> read_chains() |> read_open()}

  # The shell renders this with every update of its own, so the page is read
  # again only for a different person.
  def update(
        %{
          id: id,
          lease: lease,
          account: account,
          view: view,
          layers: layers,
          full?: full?,
          time_zone: zone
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
        view: view,
        layers: Canvas.named(layers),
        full?: full?,
        time_zone: zone
      )

    if socket.assigns.shown == actor,
      do: {:ok, socket},
      else:
        {:ok,
         socket
         |> assign(shown: actor, undo: %{}, moving: %{}, notice: nil, folded: false, open: nil)
         |> read_people()
         |> read_slice()
         |> read_open()}
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do: assign(socket, account: account, actor: Human.for_account(account))

  @impl true
  def handle_event("filter", %{"size" => size}, socket) do
    size = Map.get(@size_names, size, socket.assigns.slice.size)

    if size == socket.assigns.slice.size,
      do: {:noreply, socket},
      else:
        {:noreply,
         socket
         |> assign(:slice, Slice.at(size, LakeLive.latest(socket.assigns.slice)))
         |> read_slice()}
  end

  def handle_event("view", %{"view" => view}, socket),
    do: {:noreply, Edition.choose(socket, view, ~p"/yours")}

  def handle_event("layer", %{"layer" => key}, socket) do
    on = Canvas.toggle(FeedChains.on_ids(chains(socket.assigns)), key)
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("layers", %{"to" => to}, socket) do
    on = if to == "all", do: Enum.map(socket.assigns.chains.value || [], & &1.id), else: []
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("fold", _params, socket),
    do: {:noreply, assign(socket, :folded, !socket.assigns.folded)}

  # A chain's tile, or Loose, folds open under the row; pressing it again, or
  # Close, folds it away. Only the person's own chains open.
  def handle_event("open", %{"chain" => chain}, socket) do
    open =
      case chain do
        "loose" -> :loose
        id -> Enum.find_value(socket.assigns.chains.value || [], &(&1.id == id && id))
      end

    open = if open == socket.assigns.open, do: nil, else: open
    {:noreply, socket |> assign(:open, open) |> read_open()}
  end

  def handle_event("earlier", _params, socket),
    do: {:noreply, socket |> assign(:slice, Slice.previous(socket.assigns.slice)) |> read_slice()}

  def handle_event("later", _params, socket) do
    if Slice.current?(socket.assigns.slice),
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:slice, Slice.next(socket.assigns.slice)) |> read_slice()}
  end

  def handle_event("more", _params, socket) do
    {_shown, more} = socket.assigns.keeps.value
    {:noreply, socket |> update(:shown_limit, &(&1 + 48)) |> read_keeps(more)}
  end

  def handle_event("approve", %{"id" => id}, socket) do
    steer(socket, id, fn keep, actor ->
      with {:ok, _approved} <- Research.review_keep(keep, :approved, actor: actor),
           do: {:ok, back_to(keep.state)}
    end)
  end

  def handle_event("bearing", %{"keep" => id, "bearing" => bearing}, socket) do
    steer(socket, id, fn keep, actor ->
      with {:ok, _set} <- Research.set_keep_bearing(keep, bearing, actor: actor),
           do: {:ok, {:bearing, keep.bearing}}
    end)
  end

  # Loose moves at once; another chain first asks the keep's bearing on its
  # claim, and moves with the one pressed.
  def handle_event("move", %{"keep" => id, "chain" => chain, "bearing" => bearing}, socket),
    do: move(socket, id, chain, bearing)

  def handle_event("move", %{"keep" => id, "chain" => ""}, socket),
    do: move(socket, id, nil, nil)

  def handle_event("move", %{"keep" => id, "chain" => chain}, socket) do
    {shown, _more} = socket.assigns.keeps.value || {[], nil}

    moving =
      case Enum.find(shown, &(&1.id == id)) do
        %{chain_id: ^chain} -> Map.delete(socket.assigns.moving, id)
        _elsewhere -> Map.put(socket.assigns.moving, id, chain)
      end

    {:noreply, assign(socket, :moving, moving)}
  end

  def handle_event("cancel_move", %{"id" => id}, socket),
    do: {:noreply, update(socket, :moving, &Map.delete(&1, id))}

  def handle_event("remove", %{"id" => id}, socket) do
    steer(socket, id, fn keep, actor ->
      with {:ok, _removed} <- Research.remove_keep(keep, actor: actor),
           do: {:ok, {:restore, keep.state, placed?(keep)}}
    end)
  end

  def handle_event("undo", %{"id" => id}, socket) do
    with {inverse, undo} when inverse != nil <- Map.pop(socket.assigns.undo, id),
         {:ok, keep} <- keep(socket, id),
         :ok <- undo(inverse, keep, socket.assigns.actor) do
      {:noreply, socket |> assign(undo: undo, notice: nil) |> read_slice()}
    else
      _failed -> {:noreply, socket |> assign(:notice, @failed) |> read_slice()}
    end
  end

  defp move(socket, id, chain, bearing) do
    steer(socket, id, fn keep, actor ->
      with {:ok, _moved} <- Research.move_keep(keep, chain, bearing, actor: actor),
           do: {:ok, {:move, keep.chain_id, keep.bearing, placed?(keep)}}
    end)
  end

  # One press on a keep: the change, and its opposite kept for Undo.
  defp steer(socket, id, change) do
    socket = update(socket, :moving, &Map.delete(&1, id))

    with {:ok, keep} <- keep(socket, id),
         {:ok, inverse} <- change.(keep, socket.assigns.actor) do
      {:noreply,
       socket
       |> assign(undo: Map.put(socket.assigns.undo, id, inverse), notice: nil)
       |> read_slice()}
    else
      _failed -> {:noreply, socket |> assign(:notice, @failed) |> read_slice()}
    end
  end

  # Approving takes a removed keep back, so its Undo removes it again.
  defp back_to(:removed), do: :remove_again
  defp back_to(state), do: {:review, state}

  defp undo({:review, state}, keep, actor),
    do: done(Research.review_keep(keep, state, actor: actor))

  defp undo(:remove_again, keep, actor), do: done(Research.remove_keep(keep, actor: actor))

  defp undo({:bearing, bearing}, keep, actor),
    do: done(Research.set_keep_bearing(keep, bearing, actor: actor))

  defp undo({:restore, state, placed?}, keep, actor) do
    with {:ok, keep} <- Research.review_keep(keep, state, actor: actor),
         do: place_again(keep, placed?, actor)
  end

  defp undo({:move, chain_id, bearing, placed?}, keep, actor) do
    with {:ok, keep} <- Research.move_keep(keep, chain_id, bearing, actor: actor),
         do: place_again(keep, placed?, actor)
  end

  # A keep that was placed goes back on its chain at the chain's revision now.
  defp place_again(_keep, false, _actor), do: :ok

  defp place_again(keep, true, actor) do
    with {:ok, chain} <- Research.get_chain(keep.chain_id, actor: actor),
         do: done(Research.place_keep(keep, %{expected_revision: chain.revision}, actor: actor))
  end

  defp done({:ok, _keep}), do: :ok
  defp done(error), do: error

  defp placed?(keep), do: keep.placement == :on

  # The keep on screen with this id, read again as the person.
  defp keep(socket, id) do
    case Research.get_keep(id, load: [:placement], actor: socket.assigns.actor) do
      {:ok, nil} -> {:error, :gone}
      found -> found
    end
  end

  @impl true
  def render(assigns) do
    {all_shown, more} = assigns.keeps.value || {[], nil}
    shown_limit = Map.get(assigns, :shown_limit, 48)
    shown = Enum.take(all_shown, shown_limit)
    agents = assigns.agents.value || []

    assigns =
      assign(assigns,
        shown: shown,
        shown_more: max(length(all_shown) - shown_limit, 0),
        more: more,
        groups: groups(shown),
        paired: agents,
        names: Map.new(agents, &{&1.wallet, &1.name}),
        chain_list: assigns.chains.value || [],
        edition:
          Edition.by_label(items(shown, assigns.folded), & &1.source.label, &(&1.rows != [])),
        placed: for(%{node_id: id, placement: :on} <- shown, into: MapSet.new(), do: id),
        loose: Enum.filter(shown, &(&1.placement == :loose))
      )

    assigns = assign(assigns, view_assigns(assigns))

    ~H"""
    <article id="yours-page" class="account-page board-page lake-page yours-page">
      <.page_head title="Private Lake">
        <:subtitle>
          Your private data sources and paired agent review queue. Approve, move, or remove links your agents kept from the Public Lake before they reach a public Cause &amp; Effect Chain.
        </:subtitle>
        <:tip>
          Review the evidence your paired agents kept for each C&amp;E Chain. Their reasons stay private.
        </:tip>
        <:actions>
          <.link patch={~p"/inventory?add=1"} class="explore-cta explore-cta--secondary">
            <Icons.icon name="rss" />Data Inventory
          </.link>
          <Edition.switch :if={@actor} id="yours-switch" view={@view} myself={@myself} />
        </:actions>
      </.page_head>

      <section :if={is_nil(@actor)} id="yours-signed-out" class="private-preview">
        <Regent.Icons.icon name="inbox" />
        <div>
          <h2>Private review queue</h2>
          <p>
            Your paired agents filter the <.link patch={~p"/lake"}>Input Lake</.link>
            for evidence that bears on each Cause &amp; Effect Chain. Review why they kept a link, then
            approve it, move it to another C&amp;E Chain, or remove it.
          </p>
          <div class="private-preview__actions">
            <Primitives.button type="button" data-account-target="sign-in">Sign in</Primitives.button>
            <.link patch={~p"/feed"}>Public feed</.link>
          </div>
        </div>
      </section>

      <form
        :if={@actor}
        id="yours-filters"
        class="lake-filters"
        phx-change="filter"
        phx-target={@myself}
      >
        <Primitives.segmented
          id="yours-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
      </form>

      <LakeLive.slice_nav
        :if={@actor}
        id="yours-slice"
        slice={@slice}
        time_zone={@time_zone}
        myself={@myself}
      />

      <Primitives.notice :if={@actor && @counts.state in [:error, :stale]} tone="error">
        The counts couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <dl
        :if={@actor && @counts.value}
        id="yours-counts"
        class="lake-counts"
      >
        <div
          :for={{name, label} <- [arrived: "Arrived", kept: "Kept", placed: "Placed", loose: "Loose"]}
          class="lake-count"
        >
          <dt>{label}</dt>
          <dd>
            <Primitives.figure
              id={"yours-count-#{name}"}
              value={ChainagentWeb.Format.int(Map.fetch!(@counts.value, name))}
            />
          </dd>
        </div>
      </dl>

      <section
        :if={@actor && @paired != []}
        id="yours-agents"
        class="yours-agents"
        aria-labelledby="yours-agents-title"
      >
        <h2 id="yours-agents-title" class="yours-agents__title">Agents</h2>
        <ul class="yours-agents__list">
          <li :for={agent <- @paired} id={"yours-agent-#{agent.id}"} class="yours-agent">
            <Icons.icon name="bot" />
            <span class="yours-agent__name">{agent.name}</span>
            <span id={"yours-agent-#{agent.id}-synced"} class="yours-agent__synced">
              <time :if={agent.synced_at} datetime={DateTime.to_iso8601(agent.synced_at)}>
                Last synced {TimeZone.moment(agent.synced_at, @time_zone)}
              </time>
              <span :if={is_nil(agent.synced_at)}>Not synced yet</span>
            </span>
          </li>
        </ul>
      </section>

      <Primitives.notice
        :if={@notice}
        id="yours-notice"
        tone="error"
        phx-hook="MotionRefusal"
        data-refused
      >
        {@notice}
      </Primitives.notice>
      <Primitives.notice :if={@actor && @keeps.state in [:error, :stale]} tone="error">
        Your keeps couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <Primitives.empty_state
        :if={@actor != nil and @keeps.state in [:ready, :empty] and @shown == [] and @paired == []}
        id="yours-empty"
        title="Nothing kept"
      >
        Pair an agent to collect Input Lake items for review here.
        <:action>
          <ChainParts.link_button id="yours-pair" navigate={~p"/account/agents"}>
            Agents
          </ChainParts.link_button>
        </:action>
      </Primitives.empty_state>

      <Primitives.empty_state
        :if={@actor != nil and @keeps.state in [:ready, :empty] and @shown == [] and @paired != []}
        id="yours-empty"
        title="Nothing kept"
      >
        Your agents kept nothing in this {LakeLive.slice_word(@slice.size)}.
      </Primitives.empty_state>

      <div :if={@actor && @view == :edition && @counts.value} id="yours-status" class="edition-status">
        <p
          id="yours-status-counts"
          class="edition-status__counts"
        >
          <span>
            <Primitives.figure
              id="yours-status-placed"
              value={Integer.to_string(@counts.value.placed)}
            /> placed
          </span>
          <span>
            <Primitives.figure
              id="yours-status-waiting"
              value={
                Integer.to_string(@counts.value.kept - @counts.value.placed - @counts.value.loose)
              }
            /> waiting
          </span>
          <span>
            <Primitives.figure id="yours-status-loose" value={Integer.to_string(@counts.value.loose)} />
            loose
          </span>
        </p>
        <Primitives.button
          id="yours-fold"
          type="button"
          variant="secondary"
          arrow={false}
          aria-pressed={to_string(@folded)}
          phx-click="fold"
          phx-target={@myself}
        >
          {if @folded, do: "Unfold", else: "Fold"}
        </Primitives.button>
      </div>

      <Edition.chain_row
        :if={@actor && @view == :edition}
        id="yours-chains"
        chains={@chain_list}
        keeps={@shown}
        open={@open}
        myself={@myself}
      />
      <Primitives.notice
        :if={@view == :edition and is_binary(@open) and @open_chain.state in [:error, :stale]}
        tone="error"
      >
        That C&amp;E Chain couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Edition.open_chain
        :if={@view == :edition and is_binary(@open) and @open_chain.value != nil}
        id="yours-chains-open"
        chain={@open_chain.value}
        placed={@placed}
        myself={@myself}
      />
      <Edition.open_loose
        :if={@view == :edition and @open == :loose}
        id="yours-chains-open"
        keeps={@loose}
        time_zone={@time_zone}
        myself={@myself}
      />

      <Edition.columns
        :if={@actor && @view == :edition && @shown != []}
        id="yours-edition"
        columns={@edition}
      >
        <:card :let={item}>
          <li
            id={"yours-item-#{item.source.id}"}
            class="edition-card yours-item"
            data-label={item.source.label}
          >
            <ChainParts.lake_label
              id={"yours-item-#{item.source.id}-label"}
              source={item.source}
              states
            />
            <.link navigate={~p"/sources/#{item.source.id}"} class="edition-card__title">
              {item.source.title}
            </.link>
            <p class="lake-item__meta">
              <span>{ChainParts.publisher(item.source)}</span>
              <span id={"yours-item-#{item.source.id}-origin"} class="lake-item__origin">
                <Icons.icon name={ChainParts.origin_icon(item.source)} />{ChainParts.origin(
                  item.source
                )}
              </span>
            </p>
            <ul class="yours-keeps" aria-label="C&E Chains">
              <li
                :for={keep <- item.rows}
                id={"keep-#{keep.id}"}
                class="yours-keep"
                data-state={keep.state}
              >
                <p class="yours-keep__head">
                  <span id={"keep-#{keep.id}-place"} class="yours-item__place">
                    <.placement keep={keep} />
                  </span>
                  <.keep_state keep={keep} />
                </p>
                <p id={"keep-#{keep.id}-reason"} class="yours-item__reason">
                  <Icons.icon name="lock" />
                  <span>{keep.reason}</span>
                </p>
                <p class="lake-item__meta">
                  <span id={"keep-#{keep.id}-by"} class="lake-item__origin">
                    <Icons.icon name="bot" />{kept_by(keep, @names)}
                  </span>
                </p>
                <.steering
                  keep={keep}
                  chains={@chain_list}
                  undo={@undo}
                  moving={@moving[keep.id]}
                  myself={@myself}
                />
              </li>
            </ul>
          </li>
        </:card>
      </Edition.columns>

      <section
        :for={{label, name, keeps} <- if(@view == :list, do: @groups, else: [])}
        id={"yours-group-#{label}"}
        class="yours-group"
        aria-labelledby={"yours-group-#{label}-title"}
      >
        <h2
          id={"yours-group-#{label}-title"}
          class="yours-group__title"
        >
          {name} <Primitives.figure value={Integer.to_string(length(keeps))} />
        </h2>
        <ol
          id={"yours-group-#{label}-items"}
          class="lake-items"
          phx-hook="MotionSwap"
          data-part=".yours-item__state"
        >
          <li
            :for={keep <- keeps}
            id={"keep-#{keep.id}"}
            class="lake-item yours-item"
            data-state={keep.state}
            data-swap={keep.state}
          >
            <div class="lake-item__head">
              <.link navigate={~p"/sources/#{keep.source.id}"} class="lake-item__title">
                {keep.source.title}
              </.link>
              <ChainParts.lake_label id={"keep-#{keep.id}-label"} source={keep.source} states />
            </div>
            <p id={"keep-#{keep.id}-reason"} class="yours-item__reason">
              <Icons.icon name="lock" />
              <span>{keep.reason}</span>
            </p>
            <p class="lake-item__meta">
              <span>{ChainParts.publisher(keep.source)}</span>
              <span id={"keep-#{keep.id}-origin"} class="lake-item__origin">
                <Icons.icon name={ChainParts.origin_icon(keep.source)} />{ChainParts.origin(
                  keep.source
                )}
              </span>
              <span id={"keep-#{keep.id}-by"} class="lake-item__origin">
                <Icons.icon name="bot" />{kept_by(keep, @names)}
              </span>
              <span id={"keep-#{keep.id}-place"} class="yours-item__place">
                <.placement keep={keep} />
              </span>
              <.keep_state keep={keep} />
            </p>
            <.steering
              keep={keep}
              chains={@chain_list}
              undo={@undo}
              moving={@moving[keep.id]}
              myself={@myself}
            />
          </li>
        </ol>
      </section>

      <div
        :if={@actor && @view == :canvas && @canvas_items?}
        id="yours-canvas-area"
        class="feed-canvas-area"
      >
        <Canvas.canvas
          id="yours-canvas"
          picture={@picture}
          full={@full?}
          expand={Edition.address(~p"/yours", :canvas, @layers && Canvas.address(@layers), true)}
          close={Edition.address(~p"/yours", :canvas, @layers && Canvas.address(@layers))}
        >
          <:layers>
            <Canvas.layers id="yours-layers" groups={@layer_groups} myself={@myself} />
          </:layers>
          <:note :if={@more}>
            Showing the first
            <Primitives.figure value={Integer.to_string(length(@shown))} />. More adds the next.
          </:note>
        </Canvas.canvas>
      </div>

      <River.river
        :if={@actor && @view == :river && @shown != []}
        id="yours-river"
        rows={@river_rows}
        chains={@river_chains}
      >
        <:row :let={row}>
          <p id={"yours-river-row-#{row.source.id}-line"} class="river-row__line">
            <Primitives.status :if={row.mark} id={"yours-river-row-#{row.source.id}-mark"}>
              {row.mark}
            </Primitives.status>
            <span class="yours-item__reason">
              <Icons.icon name="lock" /><span>{hd(row.keeps).reason}</span>
            </span>
          </p>
          <button
            id={"yours-river-row-#{row.source.id}-steer"}
            type="button"
            class="river-row__steer"
            aria-expanded="false"
            aria-controls={"yours-river-row-#{row.source.id}-keeps"}
            phx-click={
              JS.toggle_attribute({"aria-expanded", "true", "false"})
              |> JS.toggle_attribute({"data-open", "true", "false"},
                to: "#yours-river-row-#{row.source.id}-keeps"
              )
            }
            phx-mounted={JS.ignore_attributes(["aria-expanded"])}
          >
            Steer <Icons.icon name="chevron-down" />
          </button>
          <ul
            id={"yours-river-row-#{row.source.id}-keeps"}
            class="yours-keeps river-row__keeps"
            aria-label="C&E Chains"
            data-open="false"
            phx-mounted={JS.ignore_attributes(["data-open"])}
          >
            <li
              :for={keep <- row.keeps}
              id={"keep-#{keep.id}"}
              class="yours-keep"
              data-state={keep.state}
            >
              <p class="yours-keep__head">
                <span id={"keep-#{keep.id}-place"} class="yours-item__place">
                  <.placement keep={keep} />
                </span>
                <.keep_state keep={keep} />
              </p>
              <p id={"keep-#{keep.id}-reason"} class="yours-item__reason">
                <Icons.icon name="lock" /><span>{keep.reason}</span>
              </p>
              <p class="lake-item__meta">
                <span id={"keep-#{keep.id}-by"} class="lake-item__origin">
                  <Icons.icon name="bot" />{kept_by(keep, @names)}
                </span>
              </p>
              <.steering
                keep={keep}
                chains={@chain_list}
                undo={@undo}
                moving={@moving[keep.id]}
                myself={@myself}
              />
            </li>
          </ul>
        </:row>
        <:layers>
          <Canvas.layers
            id="yours-river-layers-panel"
            groups={FeedChains.groups(@river_chains)}
            popover="yours-river-layers"
            myself={@myself}
          />
        </:layers>
      </River.river>

      <div :if={@more} class="chain-more">
        <Primitives.button
          id="yours-more"
          type="button"
          variant="secondary"
          phx-click="more"
          phx-target={@myself}
          phx-disable-with="Loading…"
        >
          More
        </Primitives.button>
      </div>
    </article>
    """
  end

  attr :keep, :map, required: true

  # Whether the person approved a keep or removed it; nothing while it is only kept.
  defp keep_state(assigns) do
    ~H"""
    <Primitives.status
      :if={@keep.state == :approved}
      id={"keep-#{@keep.id}-state"}
      class="yours-item__state"
      tone="success"
    >
      Approved
    </Primitives.status>
    <Primitives.status
      :if={@keep.state == :removed}
      id={"keep-#{@keep.id}-state"}
      class="yours-item__state"
    >
      Removed
    </Primitives.status>
    """
  end

  attr :keep, :map, required: true
  attr :chains, :list, required: true
  attr :undo, :map, required: true

  attr :moving, :string,
    default: nil,
    doc: "the chain it is being moved to, until its bearing there"

  attr :myself, :any, required: true

  # Its bearing on its chain's claim, Approve, the chain it moves to, asking its
  # bearing there before it moves, Remove, and Undo while the page is open.
  defp steering(assigns) do
    assigns =
      assign(
        assigns,
        :moving_to,
        assigns.moving && Enum.find(assigns.chains, &(&1.id == assigns.moving))
      )

    ~H"""
    <form
      :if={@keep.chain_id != nil and @keep.state != :removed and is_nil(@moving)}
      id={"keep-#{@keep.id}-bearing"}
      class="yours-item__bearing"
      phx-change="bearing"
      phx-target={@myself}
    >
      <input type="hidden" name="keep" value={@keep.id} />
      <div id={"keep-#{@keep.id}-bearing-#{@keep.bearing}"} phx-update="ignore">
        <Primitives.segmented
          id={"keep-#{@keep.id}-bearing-control"}
          label="Bearing"
          name="bearing"
          phx-hook="MotionTravel"
          options={ChainParts.bearings()}
          value={Atom.to_string(@keep.bearing)}
        />
      </div>
    </form>
    <div
      :if={@moving_to}
      id={"keep-#{@keep.id}-moving"}
      class="yours-item__moving"
      role="group"
      aria-labelledby={"keep-#{@keep.id}-moving-title"}
    >
      <p id={"keep-#{@keep.id}-moving-title"} class="yours-item__ask">
        Bearing on <strong>{@moving_to.title}</strong>
      </p>
      <div class="yours-item__choices">
        <Primitives.button
          :for={%{value: value, label: label} <- ChainParts.bearings()}
          id={"keep-#{@keep.id}-move-#{value}"}
          type="button"
          variant="secondary"
          arrow={false}
          phx-click="move"
          phx-value-keep={@keep.id}
          phx-value-chain={@moving_to.id}
          phx-value-bearing={value}
          phx-target={@myself}
        >
          {label}
        </Primitives.button>
        <Primitives.button
          id={"keep-#{@keep.id}-move-cancel"}
          type="button"
          variant="quiet"
          arrow={false}
          phx-click="cancel_move"
          phx-value-id={@keep.id}
          phx-target={@myself}
        >
          Cancel
        </Primitives.button>
      </div>
    </div>
    <div class="yours-item__actions">
      <Primitives.button
        :if={@keep.state != :approved}
        id={"keep-#{@keep.id}-approve"}
        type="button"
        variant="secondary"
        arrow={false}
        phx-click="approve"
        phx-value-id={@keep.id}
        phx-target={@myself}
      >
        <Icons.icon name="check" />Approve
      </Primitives.button>
      <form
        :if={@keep.state != :removed}
        id={"keep-#{@keep.id}-move"}
        class="yours-item__move"
        phx-change="move"
        phx-target={@myself}
      >
        <input type="hidden" name="keep" value={@keep.id} />
        <span class="rg-pill-select yours-item__chain">
          <select id={"keep-#{@keep.id}-chain"} name="chain" aria-label="C&E Chain">
            <option value="" selected={is_nil(@moving || @keep.chain_id)}>Loose</option>
            <option
              :for={chain <- choices(@keep, @chains)}
              value={chain.id}
              selected={(@moving || @keep.chain_id) == chain.id}
            >
              {chain.title}
            </option>
          </select>
        </span>
      </form>
      <Primitives.button
        :if={@keep.state != :removed}
        id={"keep-#{@keep.id}-remove"}
        type="button"
        variant="quiet"
        arrow={false}
        phx-click="remove"
        phx-value-id={@keep.id}
        phx-target={@myself}
      >
        <Icons.icon name="trash-2" />Remove
      </Primitives.button>
      <Primitives.button
        :if={Map.has_key?(@undo, @keep.id)}
        id={"keep-#{@keep.id}-undo"}
        type="button"
        variant="quiet"
        arrow={false}
        phx-click="undo"
        phx-value-id={@keep.id}
        phx-target={@myself}
      >
        <Icons.icon name="undo-2" />Undo
      </Primitives.button>
    </div>
    """
  end

  attr :keep, :map, required: true

  # Where a keep is (`Chainagent.Research.Keep` `placement`): on its chain once
  # placed, waiting for it until then, or Loose; a removed one names the chain it
  # was for.
  defp placement(%{keep: %{placement: :removed, chain: %{}}} = assigns) do
    ~H"""
    For <.link navigate={~p"/chains/#{@keep.chain.id}"}>{@keep.chain.title}</.link>
    """
  end

  defp placement(%{keep: %{chain: nil}} = assigns), do: ~H"Loose"

  defp placement(%{keep: %{placement: :waiting}} = assigns) do
    ~H"""
    Waiting for <.link navigate={~p"/chains/#{@keep.chain.id}"}>{@keep.chain.title}</.link>
    """
  end

  defp placement(%{keep: %{placement: :on}} = assigns) do
    ~H"""
    On
    <.link navigate={~p"/chains/#{@keep.chain.id}?#{[node: @keep.node_id]}"}>
      {@keep.chain.title}
    </.link>
    """
  end

  defp sizes, do: @sizes

  # What the Canvas or the River draws, for the person while it is on screen.
  defp view_assigns(%{actor: nil}), do: %{}
  defp view_assigns(%{view: :canvas} = assigns), do: canvas(assigns)
  defp view_assigns(%{view: :river} = assigns), do: river(assigns)
  defp view_assigns(_assigns), do: %{}

  # The items kept on screen on the Canvas, each once, at when it was first
  # kept, with the person's chains as layers. No keep's reason is drawn.
  defp canvas(assigns) do
    items =
      assigns.shown
      |> Enum.reject(&(&1.placement == :removed))
      |> Enum.group_by(& &1.source.id)
      |> Enum.map(fn {_id, keeps} ->
        %{source: hd(keeps).source, at: keeps |> Enum.map(& &1.inserted_at) |> Enum.min(DateTime)}
      end)

    chains = chains(assigns)

    %{
      canvas_items?: items != [],
      picture: FeedPicture.picture(items, chains, assigns.slice, assigns.time_zone),
      layer_groups: FeedChains.groups(chains)
    }
  end

  # The items kept on screen on the River, each once, newest kept first, with
  # its keeps, whether it is all removed or loose, and each chain it is kept for:
  # placed there, or waiting.
  defp river(assigns) do
    chains = chains(assigns)
    tones = Map.new(chains, &{&1.chain.id, &1.tone})

    rows =
      for %{source: source, rows: keeps} <- items(assigns.shown, false) do
        %{
          source: source,
          keeps: keeps,
          mark: mark(keeps),
          places:
            for(
              %{chain: %{id: id} = chain} = keep <- keeps,
              keep.placement != :removed,
              Map.has_key?(tones, id),
              uniq: true,
              do: place(keep, chain, tones[id])
            )
        }
      end

    %{river_rows: rows, river_chains: chains}
  end

  defp place(%{placement: :waiting}, chain, tone),
    do: %{chain: chain, tone: tone, waiting?: true, href: ~p"/chains/#{chain.id}"}

  defp place(%{placement: :on, node_id: node}, chain, tone),
    do: %{
      chain: chain,
      tone: tone,
      waiting?: false,
      href: ~p"/chains/#{chain.id}?#{[node: node]}"
    }

  # A row's marking: Removed when every keep is, Loose when one is on no chain.
  defp mark(keeps) do
    cond do
      Enum.all?(keeps, &(&1.placement == :removed)) -> "Removed"
      Enum.any?(keeps, &(&1.placement == :loose)) -> "Loose"
      true -> nil
    end
  end

  # The person's chains, each with the items on screen kept for it, in their
  # colours, those the address names on, or with none named, the first few.
  defp chains(assigns) do
    {shown, _more} = assigns.keeps.value || {[], nil}
    kept = Enum.reject(shown, &(&1.placement == :removed))

    (assigns.chains.value || [])
    |> Enum.map(fn chain ->
      %{
        chain: chain,
        sources: for(keep <- kept, keep.chain_id == chain.id, uniq: true, do: keep.source.id)
      }
    end)
    |> FeedChains.list(assigns.layers)
  end

  # The page in the view on screen with the layers `on`.
  defp layers_path(assigns, on),
    do: Edition.address(~p"/yours", assigns.view, Canvas.address(on), assigns.full?)

  # The Edition's cards: one per item, in the order its first keep is on screen,
  # with a row for each of its keeps; folded, only the rows not yet on a chain.
  defp items(keeps, folded) do
    by_source = Enum.group_by(keeps, & &1.source.id)

    for %{source: source} <- Enum.uniq_by(keeps, & &1.source.id) do
      rows = Map.fetch!(by_source, source.id)

      %{
        source: source,
        rows: if(folded, do: Enum.reject(rows, &(&1.placement == :on)), else: rows)
      }
    end
  end

  # The keeps on screen by Jev's label, in the labels' order, then the unlabelled.
  defp groups(keeps) do
    by_label = Enum.group_by(keeps, &(&1.source.label || :none))

    for {label, name} <- @groups,
        Map.has_key?(by_label, label),
        do: {label, name, Map.fetch!(by_label, label)}
  end

  # The person's chains a keep may move to, its own chain among them.
  defp choices(%{chain: nil}, chains), do: chains
  defp choices(%{chain: chain}, chains), do: Enum.uniq_by([chain | chains], & &1.id)

  # Who kept it: the person, or their agent by the name they gave it.
  defp kept_by(%{kept_by_agent: nil}, _names), do: "You"

  defp kept_by(%{kept_by_agent: agent}, names),
    do: Map.get(names, agent.wallet_address, "Unpaired agent")

  # The person's paired agents with when each last read its changes, and their
  # chains for Move; read once for the person, the chains again each time the
  # shell hears one made or changed (`Chainagent.Research.Chain.owner_topic/1`).
  defp read_people(%{assigns: %{actor: nil}} = socket),
    do: socket |> Read.clear(:agents) |> Read.clear(:chains)

  defp read_people(%{assigns: %{actor: actor, account: account}} = socket) do
    socket
    |> Read.now(:agents, actor, fn -> paired(account) end)
    |> read_chains()
  end

  defp read_chains(%{assigns: %{actor: actor}} = socket) do
    Read.now(socket, :chains, actor, fn ->
      with {:ok, page} <-
             Research.list_chains_by_owner(actor.human_account_id,
               page: [limit: @page],
               load: [:first_on, :last_on],
               actor: actor
             ),
           do: {:ok, page.results}
    end)
  end

  # The chain folded open, with its items on their dated planes, read as the person.
  defp read_open(%{assigns: %{open: id, actor: actor}} = socket) when is_binary(id) do
    Read.now(socket, :open_chain, {actor, id}, fn ->
      case Research.get_chain(id, load: [:planes, :nodes], actor: actor) do
        {:ok, nil} -> {:error, :gone}
        found -> found
      end
    end)
  end

  defp read_open(socket), do: Read.clear(socket, :open_chain)

  defp paired(account) do
    with {:ok, paired} <-
           RegentAgents.list_my_agents(actor: %Person{privy_user_id: account.privy_user_id}),
         {:ok, here} <- Agents.list_agents_with_wallets(Enum.map(paired, & &1.wallet)) do
      synced = Map.new(here, &{&1.wallet_address, &1.synced_at})

      {:ok,
       Enum.map(
         paired,
         &%{id: &1.id, name: &1.name, wallet: &1.wallet, synced_at: synced[&1.wallet]}
       )}
    end
  end

  defp read_slice(%{assigns: %{actor: nil}} = socket),
    do: socket |> Read.clear(:counts) |> Read.clear(:keeps)

  defp read_slice(%{assigns: %{slice: slice, actor: actor}} = socket) do
    socket
    |> Read.clear(:keeps)
    |> Read.now(:counts, {actor, slice}, fn ->
      with {:ok, %{arrived: arrived}} <- Lake.counts(slice, nil),
           {:ok, kept} <- Lake.kept(slice, actor),
           do: {:ok, Map.put(kept, :arrived, arrived)}
    end)
    |> read_keeps(nil)
  end

  # The keeps on screen and where the next page starts, nil after the last.
  defp read_keeps(%{assigns: %{slice: slice, actor: actor}} = socket, after_keyset) do
    {shown, _more} = socket.assigns.keeps.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :keeps, {actor, slice}, fn ->
      with {:ok, page} <-
             Research.list_keeps_in_slice(slice.starts_at, slice.ends_at,
               page: page,
               load: [:placement, :chain, :kept_by_agent, source: [:stream]],
               actor: actor
             ) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end
end
