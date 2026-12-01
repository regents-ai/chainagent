defmodule ChainagentWeb.FeedLive do
  @moduledoc """
  The Feed: for a slice of time, an hour, a day or a week in UTC shown in the
  reader's own zone (`ChainagentWeb.TimeZone`), the items
  people placed on public chains then (`Chainagent.Research.Source` `:feed`),
  ranked by how many people placed each, one person counted once however many
  chains or agents they have, then by the most recent placement. A line under the
  slice says so, and that the rank is not a measure of truth. Each shows Jev's
  label (its reason opens from it), where it came from (the Stream that brought
  it, or a person or agent saving it), how many people and how many public chains
  placed it in the slice, and up to three of those chains. A chain made public
  later counts from when it was published; a private chain is never counted or
  shown.

  It shows as a list, as the Edition (`ChainagentWeb.Components.Edition`):
  the same items in columns by Jev's label, each with the label's reason
  beside it, or as the Canvas (`ChainagentWeb.Canvas.FeedPicture`): the same
  items down the page by when they were last placed, marked by Jev's label,
  with the public chains that placed them as layers to turn on, each showing
  where its items sit; or as the River (`ChainagentWeb.Components.River`): the
  same items newest placed first, as a column beside the chains on, each line
  joining an item to its place on a chain. The Canvas and the River share
  their chains, colours and Layers (`ChainagentWeb.FeedChains`). The Canvas
  draws the items on screen and no more, and says so while there are more to
  add. The view and the layers on are in the address and change by patch, so
  the slice on screen stays.

  Anyone reads it, as nobody in particular. A page is read at a time, and "More"
  adds the next under the ones on screen. An item Jev labels while the page is
  open takes its label in place, as the shell hears it
  (`Chainagent.Research.Source.lake_topic/0`).
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Canvas.FeedPicture
  alias ChainagentWeb.Components.{Canvas, ChainParts, Edition, River}
  alias ChainagentWeb.{FeedChains, LakeLive, Read, ShowcaseParts}
  alias Regent.{Icons, Primitives}

  @page 24
  @sizes [
    %{value: "hour", label: "Hour"},
    %{value: "day", label: "Day"},
    %{value: "week", label: "Week"}
  ]
  @size_names %{"hour" => :hour, "day" => :day, "week" => :week}

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         slice: Slice.at(:day, DateTime.utc_now()),
         items: %Read{},
         chains: %Read{},
         view: :list,
         layers: nil,
         full?: false
       )}

  @impl true
  def update(%{public_activity: true}, socket) do
    empty? = socket.assigns.items.value == {[], nil} and Slice.current?(socket.assigns.slice)
    {:ok, if(empty?, do: read_slice(socket), else: socket)}
  end

  # An item Jev was asked about takes its label, or its state, in place if it
  # is on screen.
  def update(%{labelled: %{id: id} = labelled}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    shown =
      Enum.map(shown, fn
        %{item: %{id: ^id} = item} = placed -> %{placed | item: Map.merge(item, labelled)}
        placed -> placed
      end)

    {:ok, assign(socket, :items, %{socket.assigns.items | value: {shown, more}})}
  end

  # The shell renders this with every update of its own; the page is read once.
  def update(%{id: id, view: view, layers: layers, full?: full?, time_zone: zone}, socket) do
    socket =
      assign(socket,
        id: id,
        view: view,
        layers: Canvas.named(layers),
        full?: full?,
        time_zone: zone
      )

    if socket.assigns.items.generation == 0,
      do: {:ok, read_slice(socket)},
      else: {:ok, read_chains(socket)}
  end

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
    do: {:noreply, Edition.choose(socket, view, ~p"/feed")}

  def handle_event("layer", %{"layer" => key}, socket) do
    on = Canvas.toggle(FeedChains.on_ids(chains(socket.assigns)), key)
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("layers", %{"to" => to}, socket) do
    on = if to == "all", do: Enum.map(ordered(socket.assigns), & &1.chain.id), else: []
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  def handle_event("earlier", _params, socket),
    do: {:noreply, socket |> assign(:slice, Slice.previous(socket.assigns.slice)) |> read_slice()}

  def handle_event("later", _params, socket) do
    if Slice.current?(socket.assigns.slice),
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:slice, Slice.next(socket.assigns.slice)) |> read_slice()}
  end

  def handle_event("more", _params, socket) do
    {_shown, more} = socket.assigns.items.value
    {:noreply, socket |> read_items(more) |> read_chains()}
  end

  @impl true
  def render(assigns) do
    {shown, more} = assigns.items.value || {[], nil}

    showcase? =
      shown == [] and assigns.items.state == :ready and
        assigns.view in [:list, :edition] and Slice.current?(assigns.slice)

    assigns = assign(assigns, shown: shown, more: more, showcase?: showcase?)

    assigns =
      case assigns.view do
        :canvas -> assign(assigns, canvas(assigns))
        :river -> assign(assigns, river(assigns))
        _other -> assigns
      end

    ~H"""
    <article id="feed-page" class="account-page feed-page board-page">
      <.page_head title="Feed">
        <:subtitle>
          Public citation feed. Incoming links that people placed onto public chains in this time slice, ranked by distinct people citing each source.
        </:subtitle>
        <:tip>
          The links people placed on public chains, ranked by how many people placed each. Switch between Public Feed, Private keeps, and the raw Input Lake from the top menu.
        </:tip>
        <:actions>
          <a href={~p"/feed.json"} class="board-feed-link">Subscribe</a>
          <Edition.switch id="feed-switch" view={@view} myself={@myself} />
        </:actions>
      </.page_head>

      <form id="feed-filters" class="lake-filters" phx-change="filter" phx-target={@myself}>
        <Primitives.segmented
          id="feed-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
      </form>

      <LakeLive.slice_nav id="feed-slice" slice={@slice} time_zone={@time_zone} myself={@myself} />

      <p :if={@view != :river} id="feed-rule" class="feed-rule">
        Ranked by how many people built on it. Not a measure of truth.
      </p>

      <Primitives.notice :if={@items.state in [:error, :stale]} tone="error">
        The Feed couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <ShowcaseParts.feed :if={@showcase?} view={@view} />

      <Primitives.empty_state
        :if={!@showcase? and @items.state in [:ready, :empty] and @shown == []}
        id="feed-empty"
        title="No placements"
      >
        Nothing was placed on a public chain in this {LakeLive.slice_word(@slice.size)}.
      </Primitives.empty_state>

      <ol
        :if={@view == :list and @shown != []}
        id="feed-items"
        class="lake-items feed-items"
        phx-hook="MotionSwap"
        data-part=".lake-label"
      >
        <li
          :for={{placed, rank} <- Enum.with_index(@shown, 1)}
          id={"feed-#{placed.item.id}"}
          class="lake-item feed-item"
          data-swap={placed.item.label || placed.item.label_state}
        >
          <div class="lake-item__head">
            <span class="feed-rank" aria-hidden="true">{rank
            |> Integer.to_string()
            |> String.pad_leading(2, "0")}</span>
            <.link navigate={~p"/sources/#{placed.item.id}"} class="lake-item__title">
              {placed.item.title}
            </.link>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
            />
          </div>
          <p :if={placed.item.summary} class="lake-item__summary">{placed.item.summary}</p>
          <p class="lake-item__meta">
            <span>{ChainParts.publisher(placed.item)}</span>
            <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
              <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(placed.item)}
            </span>
            <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
              <ChainParts.count value={placed.people_count} one="person" many="people" />
            </span>
            <span id={"feed-#{placed.item.id}-chains"}>
              <ChainParts.count value={placed.chain_count} one="public chain" many="public chains" />
            </span>
          </p>
          <span class="chain-cited">
            <span class="chain-cited__label">Chains</span>
            <.link
              :for={chain <- placed.chains}
              id={"feed-#{placed.item.id}-chain-#{chain.id}"}
              navigate={~p"/chains/#{chain.id}"}
            >
              {chain.title}
            </.link>
          </span>
          <ChainagentWeb.Components.AgentCopy.controls
            id={"feed-copy-#{placed.item.id}"}
            kind={:source}
            record={placed.item}
          />
        </li>
      </ol>

      <Edition.columns
        :if={@view == :edition and @shown != []}
        id="feed-edition"
        columns={Edition.by_label(@shown, & &1.item.label)}
      >
        <:card :let={placed}>
          <li id={"feed-#{placed.item.id}"} class="edition-card" data-label={placed.item.label}>
            <ChainParts.lake_label
              id={"feed-#{placed.item.id}-label"}
              source={placed.item}
              states
              reason
            />
            <.link navigate={~p"/sources/#{placed.item.id}"} class="edition-card__title">
              {placed.item.title}
            </.link>
            <p class="lake-item__meta">
              <span>{ChainParts.publisher(placed.item)}</span>
              <span id={"feed-#{placed.item.id}-origin"} class="lake-item__origin">
                <Icons.icon name={ChainParts.origin_icon(placed.item)} />{ChainParts.origin(
                  placed.item
                )}
              </span>
            </p>
            <p class="lake-item__meta">
              <span id={"feed-#{placed.item.id}-people"} class="feed-item__placements">
                <ChainParts.count value={placed.people_count} one="person" many="people" />
              </span>
              <span id={"feed-#{placed.item.id}-chains"}>
                <ChainParts.count
                  value={placed.chain_count}
                  one="public chain"
                  many="public chains"
                />
              </span>
            </p>
            <span class="edition-card__chains">
              <.link
                :for={chain <- placed.chains}
                id={"feed-#{placed.item.id}-chain-#{chain.id}"}
                class="edition-chip"
                navigate={~p"/chains/#{chain.id}"}
              >
                {chain.title}
              </.link>
            </span>
            <ChainagentWeb.Components.AgentCopy.controls
              id={"feed-copy-#{placed.item.id}"}
              kind={:source}
              record={placed.item}
            />
          </li>
        </:card>
      </Edition.columns>

      <div :if={@view == :canvas and @shown != []} id="feed-canvas-area" class="feed-canvas-area">
        <Canvas.canvas
          id="feed-canvas"
          picture={@picture}
          full={@full?}
          expand={Edition.address(~p"/feed", :canvas, @layers && Canvas.address(@layers), true)}
          close={Edition.address(~p"/feed", :canvas, @layers && Canvas.address(@layers))}
        >
          <:layers>
            <Canvas.layers id="feed-layers" groups={@layer_groups} myself={@myself} />
          </:layers>
          <:note :if={@more}>
            Showing the first
            <Primitives.figure value={Integer.to_string(length(@shown))} />. More adds the next.
          </:note>
        </Canvas.canvas>
      </div>

      <River.river
        :if={@view == :river and @shown != []}
        id="feed-river"
        rows={@river_rows}
        chains={@river_chains}
      >
        <:row :let={row}>
          <p id={"feed-river-row-#{row.source.id}-line"} class="river-row__line">
            {if row.source.label,
              do: ChainParts.label_reason(row.source.label_reason),
              else: ChainParts.publisher(row.source)}
          </p>
        </:row>
        <:layers>
          <Canvas.layers
            id="feed-river-layers-panel"
            groups={FeedChains.groups(@river_chains)}
            popover="feed-river-layers"
            myself={@myself}
          />
        </:layers>
      </River.river>

      <div :if={@more} class="chain-more">
        <Primitives.button
          id="feed-more"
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

  defp sizes, do: @sizes

  # The items on screen on the Canvas, at when they were last placed, with the
  # public chains that placed them as layers.
  defp canvas(assigns) do
    items =
      for placed <- assigns.shown, do: %{source: placed.item, at: placed.item.last_placed_at}

    chains = chains(assigns)

    %{
      picture: FeedPicture.picture(items, chains, assigns.slice, assigns.time_zone),
      layer_groups: FeedChains.groups(chains)
    }
  end

  # The items on screen on the River, the newest placed first, each with every
  # public chain that placed it, beside the chains on.
  defp river(assigns) do
    chains = chains(assigns)

    rows =
      assigns.shown
      |> Enum.sort_by(&{&1.item.last_placed_at, &1.item.id}, :desc)
      |> Enum.map(fn %{item: item} ->
        %{
          source: item,
          places:
            for(
              %{chain: chain, tone: tone} <- chains,
              chain.id in item.placing_chain_ids,
              do: %{chain: chain, tone: tone, waiting?: false, href: ~p"/chains/#{chain.id}"}
            )
        }
      end)

    %{river_rows: rows, river_chains: chains}
  end

  # The public chains that placed the items on screen, in their colours, those
  # the address names on, or with none named, the first few.
  defp chains(assigns), do: FeedChains.list(ordered(assigns), assigns.layers)

  # The public chains that placed the items on screen, each with those items,
  # those that placed the most first: the Layers list's order.
  defp ordered(assigns) do
    {shown, _more} = assigns.items.value || {[], nil}

    placing = fn chain ->
      for placed <- shown, chain.id in placed.item.placing_chain_ids, do: placed.item.id
    end

    (assigns.chains.value || [])
    |> Enum.map(&%{chain: &1, sources: placing.(&1)})
    |> Enum.sort_by(&{-length(&1.sources), &1.chain.title})
  end

  # The page in the view on screen with the layers `on`.
  defp layers_path(assigns, on),
    do: Edition.address(~p"/feed", assigns.view, Canvas.address(on), assigns.full?)

  # The public chains that placed the items on screen, read once for those
  # items while the Canvas or the River is on screen.
  defp read_chains(%{assigns: %{view: view, items: %Read{value: {shown, _more}}}} = socket)
       when view in [:canvas, :river] do
    ids = shown |> Enum.flat_map(& &1.item.placing_chain_ids) |> Enum.uniq() |> Enum.sort()

    if socket.assigns.chains.owner == ids,
      do: socket,
      else: Read.now(socket, :chains, ids, fn -> list_chains(ids) end)
  end

  defp read_chains(socket), do: socket

  defp list_chains([]), do: {:ok, []}
  defp list_chains(ids), do: Research.list_public_chains_listed(ids)

  defp read_slice(socket), do: socket |> Read.clear(:items) |> read_items(nil) |> read_chains()

  # The items on screen, each with the public chains shown for it, and where the
  # next page starts, nil after the last.
  defp read_items(%{assigns: %{slice: slice}} = socket, after_keyset) do
    {shown, _more} = socket.assigns.items.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]

    Read.now(socket, :items, slice, fn ->
      with {:ok, page} <-
             Research.list_feed(slice.starts_at, slice.ends_at,
               page: page,
               load: [:public_chain_count, :stream]
             ),
           {:ok, chains} <- Lake.placing_chains(page.results) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ Enum.map(page.results, &placed(&1, chains)), more}}
      end
    end)
  end

  defp placed(item, chains),
    do: %{
      item: item,
      people_count: item.people_count,
      chain_count: item.chain_count,
      chains: Map.fetch!(chains, item.id)
    }
end
