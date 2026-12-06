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

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{BoardSnapshot, Portfolio, Strategy, Take}
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.{AgentShowcase, FeedChains, LakeLive, Read, ShowcaseParts, TelemetryViews}
  alias ChainagentWeb.Canvas.FeedPicture

  alias ChainagentWeb.Components.{
    AutotakeParts,
    Canvas,
    ChainParts,
    Edition,
    River,
    TelemetryStage
  }

  alias Regent.{Icons, Primitives}

  @page 24
  @stream_filters ~w(all takes chains sources)
  @chain_tile [
    :first_on,
    :last_on,
    :source_count,
    :owner_person,
    :supporting_count,
    :disputing_count
  ]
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
         stream_filter: "all",
         items: %Read{},
         chains: %Read{},
         live_takes: %Read{},
         live_chains: %Read{},
         view: :list,
         layers: nil,
         full?: false
       )}

  @impl true
  def update(%{changed: :takes}, socket), do: {:ok, read_live_takes(socket)}

  def update(%{changed: :chains}, socket) do
    socket = read_live_chains(socket)

    socket =
      if Slice.current?(socket.assigns.slice),
        do: read_slice(socket),
        else: socket

    {:ok, socket}
  end

  def update(%{public_activity: true}, socket) do
    empty? = socket.assigns.items.value == {[], nil} and Slice.current?(socket.assigns.slice)
    socket = read_live_chains(socket)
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

    socket =
      if socket.assigns.live_takes.generation == 0,
        do: read_live_takes(socket),
        else: socket

    socket =
      if socket.assigns.live_chains.generation == 0,
        do: read_live_chains(socket),
        else: socket

    if socket.assigns.items.generation == 0,
      do: {:ok, read_slice(socket)},
      else: {:ok, read_chains(socket)}
  end

  @impl true
  def handle_event("stream", %{"stream" => stream}, socket) when stream in @stream_filters do
    socket = assign(socket, :stream_filter, stream)

    if stream in ["takes", "chains"] and socket.assigns.view != :list do
      {:noreply, push_patch(socket, to: ~p"/feed")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("stream", _params, socket), do: {:noreply, socket}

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
    assigns =
      assigns
      |> feed_render_assigns()
      |> view_render_assigns()

    ~H"""
    <article id="feed-page" class="account-page feed-page board-page">
      <.page_head title="Feed">
        <:subtitle>
          Live feed of published Takes, recent public Chains, and top cited sources. Switch to Public Lake for all incoming sources or Private Lake for your agent review queue.
        </:subtitle>
        <:tip>
          Published Takes, new public Chains, and the external links people placed on public chains in one stream. Open Public Lake or Private Lake from the tabs above.
        </:tip>
        <:actions>
          <a href={~p"/feed.json"} class="board-feed-link">Subscribe</a>
          <Edition.switch id="feed-switch" view={@view} myself={@myself} />
        </:actions>
      </.page_head>

      <TelemetryStage.pipeline_stage
        :if={@view == :list and @telemetry_pipeline}
        id="feed-telemetry"
        payload={@telemetry_pipeline}
      />

      <div
        id="feed-stream-filter"
        class="board-pills feed-stream-tabs"
        role="group"
        aria-label="Feed type"
      >
        <button
          :for={{id, label, count} <- @stream_tabs}
          type="button"
          phx-click="stream"
          phx-target={@myself}
          phx-value-stream={id}
          aria-pressed={to_string(@stream_filter == id)}
        >
          {label} <span class="feed-tab-count">{count}</span>
        </button>
      </div>

      <section
        :if={@show_unified?}
        id="feed-unified"
        class="feed-unified"
        aria-label="Recent Takes and Chains"
      >
        <header :if={@stream_filter == "all"} class="feed-section-head">
          <h2>Latest Takes &amp; Chains</h2>
          <div class="feed-section-links">
            <.link navigate={~p"/board"}>Open Board →</.link>
            <.link navigate={~p"/explore"}>Explore Chains →</.link>
          </div>
        </header>
        <p :if={@unified == []} class="board-meta" role="status">
          {unified_empty_message(@stream_filter)}
        </p>
        <ol :if={@unified != []} class="feed-stream-list">
          <li
            :for={entry <- @unified}
            id={"feed-entry-#{entry.kind}-#{entry.id}"}
            class={["board-card feed-entry", "feed-entry--#{entry.kind}"]}
          >
            <div class="feed-entry__head">
              <span class={["feed-kind", "feed-kind--#{entry.kind}"]}>
                <Icons.icon name={if entry.kind == :take, do: "trending-up", else: "waypoints"} />
                {if entry.kind == :take, do: "Take", else: "Chain"}
              </span>
              <span class="board-meta">{entry.author}</span>
              <time :if={entry.at} class="board-meta" datetime={DateTime.to_iso8601(entry.at)}>
                {DateTime.to_date(entry.at)}
              </time>
            </div>
            <div :if={entry.kind == :take} class="feed-entry__body">
              <h3><.link navigate={~p"/takes/#{entry.record.id}"}>{entry.record.title}</.link></h3>
              <p class="feed-entry__summary">{String.slice(entry.record.description, 0, 220)}</p>
              <div class="board-tags">
                <span class="board-tag">{entry.record.category}</span>
                <span :for={strategy <- take_strategies(entry.record)} class="board-tag">
                  {AutotakeParts.label(strategy)}
                </span>
              </div>
              <AutotakeParts.kpis take={entry.record} />
              <div class="feed-entry__foot">
                <.link navigate={~p"/takes/#{entry.record.id}"}>Inspect Take →</.link>
                <.link navigate={~p"/board"}>Discuss on Board →</.link>
              </div>
            </div>
            <div :if={entry.kind == :chain} class="feed-entry__body">
              <h3><.link navigate={~p"/chains/#{entry.record.id}"}>{entry.record.claim}</.link></h3>
              <p class="feed-entry__summary">{entry.record.title}</p>
              <p class="board-meta">
                <ChainParts.count value={entry.record.source_count} one="source" many="sources" /> ·
                <ChainParts.standing id={"feed-chain-#{entry.record.id}"} chain={entry.record} />
              </p>
              <div class="feed-entry__foot">
                <.link navigate={~p"/chains/#{entry.record.id}"}>Open Chain →</.link>
                <.link navigate={~p"/buzz"}>Discuss in Buzz →</.link>
              </div>
            </div>
          </li>
        </ol>
      </section>

      <ShowcaseParts.feed :if={@showcase?} view={@view} stream_filter={@stream_filter} />

      <header
        :if={@show_sources? and !@showcase? and @stream_filter == "all" and @view == :list}
        class="feed-section-head"
      >
        <h2>Top cited sources</h2>
        <.link navigate={~p"/lake"}>Browse Public Lake →</.link>
      </header>

      <form
        :if={@show_sources? and (!@showcase? or @stream_filter == "sources" or @view != :list)}
        id="feed-filters"
        class="lake-filters"
        phx-change="filter"
        phx-target={@myself}
      >
        <Primitives.segmented
          id="feed-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
      </form>

      <LakeLive.slice_nav
        :if={@show_sources? and (!@showcase? or @stream_filter == "sources" or @view != :list)}
        id="feed-slice"
        slice={@slice}
        time_zone={@time_zone}
        myself={@myself}
      />

      <p
        :if={
          @show_sources? and @view != :river and
            (!@showcase? or @stream_filter == "sources" or @view != :list)
        }
        id="feed-rule"
        class="feed-rule"
      >
        Ranked by how many people built on it. Not a measure of truth.
      </p>

      <Primitives.notice :if={@show_sources? and @items.state in [:error, :stale]} tone="error">
        The Feed couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <Primitives.empty_state
        :if={@show_sources? and !@showcase? and @items.state in [:ready, :empty] and @shown == []}
        id="feed-empty"
        title="No placements"
      >
        Nothing was placed on a public chain in this {LakeLive.slice_word(@slice.size)}.
      </Primitives.empty_state>

      <ol
        :if={@show_sources? and @view == :list and @shown != []}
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
        :if={@show_sources? and @view == :edition and @shown != []}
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

      <div
        :if={@show_sources? and @view == :canvas and @shown != []}
        id="feed-canvas-area"
        class="feed-canvas-area"
      >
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
        :if={@show_sources? and @view == :river and @shown != []}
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

      <div :if={@show_sources? and @more} class="chain-more">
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

  defp feed_render_assigns(assigns) do
    {shown, more} = assigns.items.value || {[], nil}
    takes = assigns.live_takes.value || []
    chains = assigns.live_chains.value || []
    showcase? = feed_showcase?(assigns, shown, takes, chains)
    {take_count, chain_count, source_count} = stream_counts(showcase?, takes, chains, shown)

    telemetry_pipeline =
      if assigns.view == :list do
        TelemetryViews.pipeline_payload(shown, takes, chains, assigns.slice,
          showcase?: showcase?,
          time_zone: assigns.time_zone
        )
      end

    assign(assigns,
      shown: shown,
      more: more,
      showcase?: showcase?,
      telemetry_pipeline: telemetry_pipeline,
      unified: unified_entries(takes, chains, assigns.stream_filter),
      show_unified?:
        !showcase? and assigns.view == :list and
          assigns.stream_filter in ["all", "takes", "chains"],
      show_sources?: assigns.view != :list or assigns.stream_filter in ["all", "sources"],
      stream_tabs: [
        {"all", "All", take_count + chain_count + source_count},
        {"takes", "Takes", take_count},
        {"chains", "Chains", chain_count},
        {"sources", "Sources", source_count}
      ]
    )
  end

  defp view_render_assigns(%{view: :canvas} = assigns), do: assign(assigns, canvas(assigns))
  defp view_render_assigns(%{view: :river} = assigns), do: assign(assigns, river(assigns))
  defp view_render_assigns(assigns), do: assigns

  defp feed_showcase?(assigns, [], [], []) do
    assigns.items.state == :ready and
      assigns.view in [:list, :edition] and
      Slice.current?(assigns.slice)
  end

  defp feed_showcase?(_assigns, _shown, _takes, _chains), do: false

  defp stream_counts(true, _takes, _chains, _shown) do
    {
      length(AgentShowcase.takes()),
      length(AgentShowcase.research_chains("newest")),
      length(AgentShowcase.feed_sources())
    }
  end

  defp stream_counts(false, takes, chains, shown),
    do: {length(takes), length(chains), length(shown)}

  defp unified_empty_message("takes"), do: "No published Takes yet."
  defp unified_empty_message("chains"), do: "No public Chains yet."
  defp unified_empty_message(_other), do: "No published Takes or Chains yet."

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

  defp read_live_takes(socket) do
    Read.now(socket, :live_takes, :public, fn ->
      BoardSnapshot.fetch(:feed_takes, fn ->
        portfolio =
          Portfolio
          |> Ash.Query.filter_input(%{valuations: %{not_eq: []}})
          |> Ash.Query.select([:mode, :total_return_pct, :max_drawdown_pct])
          |> Ash.Query.limit(1)

        strategies = Ash.Query.select(Strategy, [:strategy_type])

        Autotake.list_published_takes(
          actor: nil,
          query: Ash.Query.limit(Take, 12),
          load: [portfolios: portfolio, strategies: strategies]
        )
      end)
    end)
  end

  defp read_live_chains(socket) do
    Read.now(socket, :live_chains, :public, fn ->
      with {:ok, page} <- Research.list_public_chains(page: [limit: 12], load: @chain_tile),
           do: {:ok, page.results}
    end)
  end

  defp unified_entries(takes, chains, filter) do
    take_items =
      if filter in ["all", "takes"] do
        Enum.map(takes, fn take ->
          %{
            kind: :take,
            id: take.id,
            at: take.published_at || take.inserted_at,
            author: take.author_display_name || "Researcher",
            record: take
          }
        end)
      else
        []
      end

    chain_items =
      if filter in ["all", "chains"] do
        Enum.map(chains, fn chain ->
          %{
            kind: :chain,
            id: chain.id,
            at: chain.published_at || chain.inserted_at,
            author: chain_owner_label(chain.owner_person),
            record: chain
          }
        end)
      else
        []
      end

    (take_items ++ chain_items)
    |> Enum.sort_by(&((&1.at && DateTime.to_unix(&1.at, :microsecond)) || 0), :desc)
  end

  defp chain_owner_label(%{name: name}) when is_binary(name) and name != "", do: name

  defp chain_owner_label(%{wallet: wallet}) when is_binary(wallet),
    do: String.slice(wallet, 0, 10)

  defp chain_owner_label(_other), do: "Researcher"

  defp take_strategies(%{strategies: strategies}) when is_list(strategies),
    do: strategies |> Enum.map(&Atom.to_string(&1.strategy_type)) |> Enum.uniq()

  defp take_strategies(_take), do: []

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
