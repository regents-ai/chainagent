defmodule ChainagentWeb.FeedLive do
  @moduledoc """
  The Feed: one newest-first chronological stream (`Chainagent.Research.FeedEntry`
  `:stream`) across Everyone and Following (signed-in readers), backed by keyset
  pagination, LiveView streams and `phx-viewport-bottom` infinite scroll, with
  Follow controls and inline "Your call" (`Supports`, `Disputes`, `Skip`) onto
  one of the reader's own chains; plus the ranked "Top" view (`Source` `:feed`)
  in List, Edition, Canvas and River modes.

  Entries stay stationary once loaded so arriving updates never shift what the
  reader is looking at. Making a chain private, archiving a Take or making a
  data feed private removes its entries at once through resource policies.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.{Autotake, Research}
  alias Chainagent.Autotake.{BoardSnapshot, Portfolio, Strategy, Take}
  alias Chainagent.Research.{Lake, Node, Slice, Source, SourceUrl}
  alias ChainagentWeb.{AgentShowcase, FeedChains, LakeLive, Read, ShowcaseParts, TelemetryViews}
  alias ChainagentWeb.Canvas.FeedPicture
  alias ChainagentWeb.Live.Session

  alias ChainagentWeb.Components.{
    AutotakeParts,
    Canvas,
    ChainParts,
    Edition,
    River,
    TelemetryStage,
    Tour
  }

  @tour [
    %{
      target: "#feed-switch",
      title: "Views",
      text: "Switch between List, Edition, Canvas, and River views of the same evidence."
    },
    %{
      target: "#feed-tabs",
      title: "Streams",
      text: "Switch between Everyone, your Following stream, and Top ranked cited sources."
    },
    %{
      target: "#feed-stream-filter",
      title: "Filters",
      text: "Narrow the stream to Takes, C&E Chains, or newly cited Sources."
    },
    %{
      target: "#feed-search",
      title: "Find by source",
      text: "Paste any source URL to find every public C&E Chain already citing that link."
    }
  ]

  alias Regent.{Icons, Primitives}

  @page 24
  @activity_page 20
  @not_a_link "Paste a full link, such as https://example.com/story."
  @stream_filters ~w(all takes chains sources)
  @chain_tile [
    :first_on,
    :last_on,
    :source_count,
    :owner_person,
    :supporting_count,
    :disputing_count
  ]
  @activity_loads [
    :actor_person,
    :source,
    :stream,
    :user_feed,
    :take,
    chain: [:owner_person, :supporting_count, :disputing_count, :source_count]
  ]
  @sizes [
    %{value: "hour", label: "Hour"},
    %{value: "day", label: "Day"},
    %{value: "week", label: "Week"}
  ]
  @size_names %{"hour" => :hour, "day" => :day, "week" => :week}
  @tab_names %{"everyone" => :everyone, "following" => :following, "top" => :top}

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       tab: :everyone,
       slice: Slice.at(:day, DateTime.utc_now()),
       stream_filter: "all",
       items: %Read{},
       chains: %Read{},
       live_takes: %Read{},
       live_chains: %Read{},
       found: %Read{},
       link: nil,
       typed: "",
       chain_sort: "newest",
       link_error: nil,
       activity_loaded?: false,
       activity_count: 0,
       activity_more: nil,
       activity_by_id: %{},
       followed_people: MapSet.new(),
       followed_chains: MapSet.new(),
       follow_ids: %{},
       my_chains: [],
       call_chain_id: nil,
       called_entries: %{},
       view: :list,
       layers: nil,
       full?: false
     )
     |> stream(:activity, [])}
  end

  @impl true
  def update(%{changed: :takes}, socket) do
    socket = read_live_takes(socket)
    {:ok, if(socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket)}
  end

  def update(%{changed: :chains}, socket) do
    socket = read_live_chains(socket)

    socket =
      if Slice.current?(socket.assigns.slice),
        do: read_slice(socket),
        else: socket

    {:ok, if(socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket)}
  end

  def update(%{public_activity: true}, socket) do
    empty? = socket.assigns.items.value == {[], nil} and Slice.current?(socket.assigns.slice)
    socket = read_live_chains(socket)
    socket = if socket.assigns.activity_count == 0, do: reset_activity(socket), else: socket
    {:ok, if(empty?, do: read_slice(socket), else: socket)}
  end

  def update(%{labelled: %{id: id} = labelled}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    shown =
      Enum.map(shown, fn
        %{item: %{id: ^id} = item} = placed -> %{placed | item: Map.merge(item, labelled)}
        placed -> placed
      end)

    {:ok, assign(socket, :items, %{socket.assigns.items | value: {shown, more}})}
  end

  def update(
        %{id: id, view: view, layers: layers, full?: full?, time_zone: zone} = assigns,
        socket
      ) do
    actor = assigns[:account] && Human.for_account(assigns[:account])
    actor_changed? = socket.assigns.actor != actor

    socket =
      assign(socket,
        id: id,
        lease: assigns[:lease],
        view: view,
        layers: Canvas.named(layers),
        full?: full?,
        time_zone: zone
      )

    socket = if actor_changed?, do: take_actor(socket, actor), else: socket

    socket =
      if socket.assigns.live_takes.generation == 0,
        do: read_live_takes(socket),
        else: socket

    socket =
      if socket.assigns.live_chains.generation == 0,
        do: read_live_chains(socket),
        else: socket

    socket =
      if socket.assigns.activity_loaded?,
        do: socket,
        else: reset_activity(socket)

    if socket.assigns.items.generation == 0,
      do: {:ok, read_slice(socket)},
      else: {:ok, read_chains(socket)}
  end

  defp take_account(socket, account), do: take_actor(socket, Human.for_account(account))

  defp take_actor(socket, nil) do
    tab = if socket.assigns.tab == :following, do: :everyone, else: socket.assigns.tab

    socket
    |> assign(
      actor: nil,
      tab: tab,
      followed_people: MapSet.new(),
      followed_chains: MapSet.new(),
      follow_ids: %{},
      my_chains: [],
      call_chain_id: nil
    )
    |> then(&if(socket.assigns.tab == :following, do: reset_activity(&1), else: &1))
  end

  defp take_actor(socket, actor) do
    socket
    |> assign(:actor, actor)
    |> load_follows()
    |> load_my_chains()
  end

  @impl true
  def handle_event("tab", %{"tab" => tab_name}, socket) do
    tab = Map.get(@tab_names, tab_name, :everyone)
    tab = if tab == :following and is_nil(socket.assigns.actor), do: :everyone, else: tab

    socket = assign(socket, :tab, tab)

    socket =
      if tab in [:everyone, :following] do
        reset_activity(socket)
      else
        socket
      end

    if tab in [:everyone, :following] and socket.assigns.view != :list do
      {:noreply, push_patch(socket, to: ~p"/feed")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("load_more_activity", _params, socket) do
    if socket.assigns.activity_more do
      {:noreply, load_activity_page(socket, socket.assigns.activity_more, false)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("toggle_follow", %{"kind" => kind, "target" => target}, socket) do
    case socket.assigns.actor do
      nil -> {:noreply, socket}
      actor -> {:noreply, toggle_follow(socket, actor, kind, target)}
    end
  end

  def handle_event("pick_call_chain", %{"chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply, assign(socket, :call_chain_id, chain_id)}
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "your_call",
        %{"entry" => entry_id, "source" => source_id, "bearing" => bearing},
        socket
      ) do
    {:noreply, apply_your_call(socket, entry_id, source_id, bearing)}
  end

  def handle_event("stream", %{"stream" => stream}, socket) when stream in @stream_filters do
    socket = assign(socket, :stream_filter, stream)

    if stream in ["takes", "chains"] and socket.assigns.view != :list do
      {:noreply, push_patch(socket, to: ~p"/feed")}
    else
      {:noreply, socket}
    end
  end

  def handle_event("stream", _params, socket), do: {:noreply, socket}

  def handle_event("typed_source", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} -> {:noreply, look_up_source(socket, typed, url)}
      :error -> {:noreply, clear_or_type_source(socket, typed)}
    end
  end

  def handle_event("look_up_source", %{"link" => typed}, socket) do
    case SourceUrl.normalize(String.trim(typed)) do
      {:ok, url} ->
        {:noreply, look_up_source(socket, typed, url)}

      :error ->
        {:noreply, socket |> clear_or_type_source(typed) |> assign(:link_error, @not_a_link)}
    end
  end

  def handle_event("sort_chains", %{"sort" => sort}, socket) when sort in ["newest", "sources"] do
    socket = socket |> assign(:chain_sort, sort) |> Read.clear(:live_chains) |> read_live_chains()

    if socket.assigns.link,
      do: {:noreply, socket |> Read.clear(:found) |> find_source_chains(nil)},
      else: {:noreply, socket}
  end

  def handle_event("sort_chains", _params, socket), do: {:noreply, socket}

  def handle_event("more_found", _params, %{assigns: %{link: url}} = socket)
      when is_binary(url) do
    {_source, _shown, more} = socket.assigns.found.value || {nil, [], nil}
    {:noreply, if(more, do: find_source_chains(socket, more), else: socket)}
  end

  def handle_event("more_found", _params, socket), do: {:noreply, socket}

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
      |> assign(:tour, @tour)

    ~H"""
    <article id="feed-page" class="account-page feed-page board-page">
      <.page_head title="Feed">
        <:subtitle>
          Live feed of published Takes, recent public Cause &amp; Effect Chains, C&amp;E Chain moves, and public Data feeds. Switch to Top for ranked cited sources, or Public Lake and Private Lake above.
        </:subtitle>
        <:tip>
          Follow people or public C&amp;E Chains for a focused stream, place Lake items directly onto your C&amp;E Chain with Your call, or browse Top cited sources.
        </:tip>
        <:actions>
          <Tour.start_button for="feed-tour" />
          <a href={~p"/feed.json"} class="board-feed-link">Subscribe</a>
          <Edition.switch id="feed-switch" view={@view} myself={@myself} />
        </:actions>
      </.page_head>

      <TelemetryStage.pipeline_stage
        :if={@view == :list and @telemetry_pipeline}
        id="feed-telemetry"
        payload={@telemetry_pipeline}
      />

      <div id="feed-tabs" class="board-pills feed-tabs" role="tablist" aria-label="Feed tabs">
        <button
          id="feed-tab-everyone"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :everyone and @view == :list)}
          aria-pressed={to_string(@tab == :everyone and @view == :list)}
          phx-click="tab"
          phx-value-tab="everyone"
          phx-target={@myself}
        >
          Everyone
        </button>
        <button
          :if={@actor}
          id="feed-tab-following"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :following and @view == :list)}
          aria-pressed={to_string(@tab == :following and @view == :list)}
          phx-click="tab"
          phx-value-tab="following"
          phx-target={@myself}
        >
          Following
        </button>
        <button
          id="feed-tab-top"
          type="button"
          role="tab"
          aria-selected={to_string(@tab == :top or @view != :list)}
          aria-pressed={to_string(@tab == :top or @view != :list)}
          phx-click="tab"
          phx-value-tab="top"
          phx-target={@myself}
        >
          Top
        </button>
      </div>

      <section
        :if={@show_activity?}
        id="feed-activity-section"
        class="feed-unified"
        aria-label={if @tab == :following, do: "Following stream", else: "Activity stream"}
      >
        <div :if={@actor && length(@my_chains) > 1} class="feed-call-picker">
          <label for="feed-call-chain" class="board-meta">Your call places on</label>
          <form id="feed-call-chain-form" phx-change="pick_call_chain" phx-target={@myself}>
            <select id="feed-call-chain" name="chain_id">
              <option
                :for={chain <- @my_chains}
                value={chain.id}
                selected={chain.id == @call_chain_id}
              >
                {chain.title}
              </option>
            </select>
          </form>
        </div>

        <Primitives.empty_state
          :if={@tab == :following and @activity_count == 0}
          id="feed-following-empty"
          title="Nothing in Following yet"
        >
          Follow a person or public C&amp;E Chain from Everyone to see their updates here.
        </Primitives.empty_state>

        <ol
          :if={@activity_count > 0}
          id="feed-activity"
          class="feed-stream-list"
          phx-update="stream"
          phx-viewport-bottom={@activity_more && "load_more_activity"}
          phx-target={@myself}
        >
          <li
            :for={{dom_id, entry} <- @streams.activity}
            id={dom_id}
            class={["board-card feed-entry", "feed-entry--#{entry.kind}"]}
            data-entry-kind={entry.kind}
          >
            <.activity_card
              entry={entry}
              actor={@actor}
              followed_people={@followed_people}
              followed_chains={@followed_chains}
              my_chains={@my_chains}
              called={Map.get(@called_entries, entry.id)}
              myself={@myself}
            />
          </li>
        </ol>

        <div :if={@activity_more} class="chain-more">
          <Primitives.button
            id="feed-activity-more"
            type="button"
            variant="secondary"
            phx-click="load_more_activity"
            phx-target={@myself}
            phx-disable-with="Loading…"
          >
            More
          </Primitives.button>
        </div>
      </section>

      <div :if={@view == :list} class="explore-controls feed-source-controls">
        <form
          id="feed-search"
          class="explore-search"
          role="search"
          phx-change="typed_source"
          phx-submit="look_up_source"
          phx-target={@myself}
        >
          <Primitives.field
            :let={field}
            id="feed-link"
            label="Find by source"
            errors={List.wrap(@link_error)}
          >
            <input
              id={field.id}
              type="search"
              name="link"
              value={@typed}
              placeholder="Paste a source URL to find citing C&E Chains"
              inputmode="url"
              autocomplete="off"
              spellcheck="false"
              phx-debounce="300"
              aria-invalid={field.aria_invalid}
              aria-describedby={field.described_by}
            />
          </Primitives.field>
        </form>
        <form
          :if={@link || @stream_filter == "chains"}
          id="feed-order"
          phx-change="sort_chains"
          phx-target={@myself}
        >
          <Primitives.field :let={field} id="feed-sort" label="Sort C&E Chains">
            <select id={field.id} name="sort">
              <option value="newest" selected={@chain_sort == "newest"}>Newest</option>
              <option value="sources" selected={@chain_sort == "sources"}>Most sources</option>
            </select>
          </Primitives.field>
        </form>
      </div>

      <section
        :if={@link}
        id="feed-found"
        class="chain-section"
        aria-labelledby="feed-found-title"
      >
        <h2 id="feed-found-title">Citing C&amp;E Chains</h2>
        <Primitives.notice :if={@found.state in [:error, :stale]} tone="error">
          That link couldn’t be looked up. Try again.
        </Primitives.notice>
        <p :if={@found_source} id="feed-found-source" class="chain-meta">
          <.link navigate={~p"/sources/#{@found_source.id}"} class="chain-meta__title">
            {@found_source.title}
          </.link>
          <span>{ChainParts.publisher(@found_source)}</span>
          <ChainParts.source_state source={@found_source} />
          <ChainParts.lake_label id="feed-found-label" source={@found_source} />
        </p>
        <Primitives.empty_state
          :if={@found.state == :ready and @found_shown == []}
          id="feed-found-empty"
          title="No C&E Chains"
        >
          {if @found_source,
            do: "No public C&E Chain cites this link yet.",
            else: "Nobody has cited this link yet."}
          <:action>
            <ChainParts.link_button id="feed-found-start" navigate={~p"/app/chains"}>
              New Claim
            </ChainParts.link_button>
          </:action>
        </Primitives.empty_state>
        <ChainParts.citing_tiles
          :if={@found_shown != []}
          id="feed-found-chains"
          chains={@found_shown}
        />
        <div :if={@more_found} class="chain-more">
          <Primitives.button
            id="feed-found-more"
            type="button"
            variant="secondary"
            phx-click="more_found"
            phx-target={@myself}
            phx-disable-with="Loading…"
          >
            More
          </Primitives.button>
        </div>
      </section>

      <div
        :if={is_nil(@link) and @show_top_chrome? and @view == :list}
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
        aria-label="Recent Takes and C&E Chains"
      >
        <header :if={@stream_filter == "all"} id="feed-latest-head" class="feed-section-head">
          <h2>Latest Takes &amp; C&amp;E Chains</h2>
          <div class="feed-section-links">
            <.link navigate={~p"/board"}>Open Board →</.link>
            <.link navigate={~p"/app/chains"}>New Claim →</.link>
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
                {if entry.kind == :take, do: "Take", else: "C&E Chain"}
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
                <.link navigate={~p"/chains/#{entry.record.id}"}>Open C&amp;E Chain →</.link>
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
        Nothing was placed on a public C&amp;E Chain in this {LakeLive.slice_word(@slice.size)}.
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
              <ChainParts.count
                value={placed.chain_count}
                one="public C&E chain"
                many="public C&E chains"
              />
            </span>
          </p>
          <span class="chain-cited">
            <span class="chain-cited__label">C&amp;E Chains</span>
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
                  one="public C&E chain"
                  many="public C&E chains"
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
      <Tour.tour id="feed-tour" name="feed" steps={@tour} />
    </article>
    """
  end

  defp activity_card(assigns) do
    ~H"""
    <div class="feed-entry__head">
      <span class={["feed-kind", "feed-kind--#{@entry.kind}"]}>
        <Icons.icon name={kind_icon(@entry.kind)} />
        {kind_label(@entry.kind)}
      </span>
      <span class="board-meta">{entry_actor_label(@entry)}</span>
      <time
        :if={@entry.inserted_at}
        class="board-meta"
        datetime={DateTime.to_iso8601(@entry.inserted_at)}
      >
        {DateTime.to_date(@entry.inserted_at)}
      </time>
      <button
        :if={@actor && @entry.actor_id && @entry.actor_id != @actor.human_account_id}
        id={"follow-person-#{@entry.id}"}
        type="button"
        class="feed-follow-btn"
        aria-pressed={to_string(MapSet.member?(@followed_people, @entry.actor_id))}
        phx-click="toggle_follow"
        phx-value-kind="person"
        phx-value-target={@entry.actor_id}
        phx-target={@myself}
      >
        {if MapSet.member?(@followed_people, @entry.actor_id), do: "Following", else: "Follow"}
      </button>
    </div>

    <div :if={@entry.kind == :chain and @entry.chain} class="feed-entry__body">
      <h3><.link navigate={~p"/chains/#{@entry.chain.id}"}>{@entry.chain.claim}</.link></h3>
      <p class="feed-entry__summary">{@entry.chain.title}</p>
      <p class="board-meta">
        <ChainParts.count value={@entry.chain.source_count} one="source" many="sources" /> ·
        <ChainParts.standing id={"act-chain-#{@entry.id}"} chain={@entry.chain} />
      </p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/chains/#{@entry.chain.id}"}>Open C&amp;E Chain →</.link>
        <button
          :if={@actor}
          id={"follow-chain-#{@entry.id}"}
          type="button"
          class="feed-follow-btn"
          aria-pressed={to_string(MapSet.member?(@followed_chains, @entry.chain.id))}
          phx-click="toggle_follow"
          phx-value-kind="chain"
          phx-value-target={@entry.chain.id}
          phx-target={@myself}
        >
          {if MapSet.member?(@followed_chains, @entry.chain.id),
            do: "Following C&E chain",
            else: "Follow C&E chain"}
        </button>
      </div>
    </div>

    <div :if={@entry.kind == :move and @entry.chain} class="feed-entry__body">
      <h3><.link navigate={~p"/chains/#{@entry.chain.id}"}>{@entry.chain.title}</.link></h3>
      <p :if={@entry.summary} class="feed-entry__summary">{@entry.summary}</p>
      <p class="board-meta feed-move-counts">
        Supporting {@entry.before_supporting || 0} → {@entry.after_supporting || 0} ·
        Disputing {@entry.before_disputing || 0} → {@entry.after_disputing || 0}
      </p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/chains/#{@entry.chain.id}"}>Inspect move →</.link>
      </div>
    </div>

    <div :if={@entry.kind == :take and @entry.take} class="feed-entry__body">
      <h3><.link navigate={~p"/takes/#{@entry.take.id}"}>{@entry.take.title}</.link></h3>
      <p class="feed-entry__summary">{String.slice(@entry.take.description, 0, 220)}</p>
      <div class="board-tags">
        <span class="board-tag">{@entry.take.category}</span>
      </div>
      <div class="feed-entry__foot">
        <.link navigate={~p"/takes/#{@entry.take.id}"}>Inspect Take →</.link>
      </div>
    </div>

    <div :if={@entry.kind == :data_feed} class="feed-entry__body">
      <h3>{feed_entry_name(@entry)}</h3>
      <p class="board-meta">{feed_entry_url(@entry)}</p>
      <div class="feed-entry__foot">
        <.link navigate={~p"/lake"}>Open Public Lake →</.link>
      </div>
    </div>

    <div :if={@actor && @my_chains != [] && @entry.source} class="feed-call">
      <span class="feed-call__source">
        <.link navigate={~p"/sources/#{@entry.source.id}"}>{@entry.source.title}</.link>
      </span>
      <div :if={is_nil(@called)} class="feed-call__actions" role="group" aria-label="Your call">
        <button
          id={"call-supports-#{@entry.id}"}
          type="button"
          class="feed-call__btn"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="supports"
          phx-target={@myself}
        >
          Supports
        </button>
        <button
          id={"call-disputes-#{@entry.id}"}
          type="button"
          class="feed-call__btn"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="contradicts"
          phx-target={@myself}
        >
          Disputes
        </button>
        <button
          id={"call-skip-#{@entry.id}"}
          type="button"
          class="feed-call__btn feed-call__btn--quiet"
          phx-click="your_call"
          phx-value-entry={@entry.id}
          phx-value-source={@entry.source.id}
          phx-value-bearing="skip"
          phx-target={@myself}
        >
          Skip
        </button>
      </div>
      <span :if={@called} id={"call-result-#{@entry.id}"} class="board-meta">
        {call_result_label(@called)}
      </span>
    </div>
    """
  end

  defp kind_icon(:chain), do: "waypoints"
  defp kind_icon(:move), do: "git-commit-horizontal"
  defp kind_icon(:take), do: "trending-up"
  defp kind_icon(:data_feed), do: "rss"

  defp kind_label(:chain), do: "C&E Chain"
  defp kind_label(:move), do: "C&E Move"
  defp kind_label(:take), do: "Take"
  defp kind_label(:data_feed), do: "Data feed"

  defp entry_actor_label(%{actor_person: person}) when is_map(person),
    do: chain_owner_label(person)

  defp entry_actor_label(%{kind: :data_feed, stream: %{}}), do: "Chainagent"
  defp entry_actor_label(_entry), do: "Researcher"

  defp feed_entry_name(%{user_feed: %{name: name}}), do: name
  defp feed_entry_name(%{stream: %{name: name}}), do: name
  defp feed_entry_name(_entry), do: "Public data feed"

  defp feed_entry_url(%{user_feed: %{url: url}}), do: url
  defp feed_entry_url(%{stream: %{url: url}}), do: url
  defp feed_entry_url(_entry), do: ""

  defp call_result_label(:supports), do: "Placed as supporting"
  defp call_result_label(:contradicts), do: "Placed as disputing"
  defp call_result_label(:skipped), do: "Skipped"

  defp sizes, do: @sizes

  defp feed_render_assigns(assigns) do
    {shown, more} = assigns.items.value || {[], nil}
    {found_source, found_shown, more_found} = assigns.found.value || {nil, [], nil}
    takes = assigns.live_takes.value || []
    chains = assigns.live_chains.value || []
    showcase? = feed_showcase?(assigns, shown, takes, chains)
    {take_count, chain_count, source_count} = stream_counts(showcase?, takes, chains, shown)
    flags = feed_section_flags(assigns, showcase?)

    telemetry_pipeline =
      if assigns.view == :list do
        TelemetryViews.pipeline_payload(shown, takes, chains, assigns.slice,
          showcase?: showcase?,
          time_zone: assigns.time_zone
        )
      end

    assign(
      assigns,
      Keyword.merge(
        [
          shown: shown,
          more: more,
          found_source: found_source,
          found_shown: found_shown,
          more_found: more_found,
          telemetry_pipeline: telemetry_pipeline,
          unified: unified_entries(takes, chains, assigns.stream_filter, assigns.chain_sort),
          stream_tabs: [
            {"all", "All", take_count + chain_count + source_count},
            {"takes", "Takes", take_count},
            {"chains", "C&E Chains", chain_count},
            {"sources", "Sources", source_count}
          ]
        ],
        flags
      )
    )
  end

  defp feed_section_flags(assigns, showcase?) do
    searching? = not is_nil(assigns.link)
    list? = assigns.view == :list
    following? = assigns.tab == :following and list?
    has_activity? = assigns.activity_count > 0

    [
      showcase?: not searching? and showcase? and not following?,
      show_activity?:
        not searching? and
          show_activity?(list?, following?, assigns.tab, has_activity?, assigns.stream_filter),
      show_top_chrome?: not following?,
      show_unified?:
        not searching? and
          show_unified?(
            showcase?,
            following?,
            assigns.tab,
            list?,
            has_activity?,
            assigns.stream_filter
          ),
      show_sources?:
        not searching? and show_sources?(following?, assigns.tab, list?, assigns.stream_filter)
    ]
  end

  defp show_activity?(false, _following?, _tab, _has_activity?, _filter), do: false
  defp show_activity?(true, true, _tab, _has_activity?, _filter), do: true
  defp show_activity?(true, false, :everyone, has_activity?, "all"), do: has_activity?
  defp show_activity?(_list?, _following?, _tab, _has_activity?, _filter), do: false

  defp show_unified?(false, false, :everyone, true, false, filter),
    do: filter in ["all", "takes", "chains"]

  defp show_unified?(false, false, :everyone, true, true, filter),
    do: filter in ["takes", "chains"]

  defp show_unified?(_showcase?, _following?, _tab, _list?, _has_activity?, _filter), do: false

  defp show_sources?(true, _tab, _list?, _filter), do: false
  defp show_sources?(false, :top, _list?, _filter), do: true
  defp show_sources?(false, _tab, false, _filter), do: true
  defp show_sources?(false, _tab, true, filter), do: filter in ["all", "sources"]

  defp view_render_assigns(%{view: :canvas} = assigns), do: assign(assigns, canvas(assigns))
  defp view_render_assigns(%{view: :river} = assigns), do: assign(assigns, river(assigns))
  defp view_render_assigns(assigns), do: assigns

  defp feed_showcase?(assigns, [], [], []) do
    assigns.items.state == :ready and
      assigns.activity_count == 0 and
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
  defp unified_empty_message("chains"), do: "No public C&E Chains yet."
  defp unified_empty_message(_other), do: "No published Takes or C&E Chains yet."

  defp reset_activity(socket), do: load_activity_page(socket, nil, true)

  defp load_activity_page(socket, after_keyset, reset?) do
    scope = if socket.assigns.tab == :following, do: :following, else: :everyone

    page_opts =
      if after_keyset,
        do: [limit: @activity_page, after: after_keyset],
        else: [limit: @activity_page]

    case Research.list_feed_stream(%{scope: scope},
           page: page_opts,
           load: @activity_loads,
           actor: socket.assigns.actor
         ) do
      {:ok, page} ->
        more = if page.more?, do: List.last(page.results).__metadata__.keyset

        count =
          if reset?,
            do: length(page.results),
            else: socket.assigns.activity_count + length(page.results)

        by_id = if reset?, do: %{}, else: socket.assigns.activity_by_id
        by_id = Map.merge(by_id, Map.new(page.results, &{&1.id, &1}))

        socket
        |> assign(
          activity_loaded?: true,
          activity_more: more,
          activity_count: count,
          activity_by_id: by_id
        )
        |> stream(:activity, page.results, reset: reset?)

      {:error, _error} ->
        assign(socket, activity_loaded?: true, activity_more: nil)
    end
  end

  defp load_follows(%{assigns: %{actor: nil}} = socket), do: socket

  defp load_follows(%{assigns: %{actor: actor}} = socket) do
    case Research.list_my_follows_all(actor: actor) do
      {:ok, follows} ->
        people =
          for %{subject_kind: :person, subject_person_id: id} <- follows,
              into: MapSet.new(),
              do: id

        chains =
          for %{subject_kind: :chain, subject_chain_id: id} <- follows, into: MapSet.new(), do: id

        ids =
          Map.new(follows, fn
            %{id: id, subject_kind: :person, subject_person_id: target} -> {{:person, target}, id}
            %{id: id, subject_kind: :chain, subject_chain_id: target} -> {{:chain, target}, id}
          end)

        assign(socket, followed_people: people, followed_chains: chains, follow_ids: ids)

      {:error, _error} ->
        socket
    end
  end

  defp load_my_chains(%{assigns: %{actor: nil}} = socket), do: socket

  defp load_my_chains(%{assigns: %{actor: actor}} = socket) do
    case Research.list_chains_by_owner(actor.human_account_id, page: [limit: 20], actor: actor) do
      {:ok, %{results: chains}} ->
        selected =
          if Enum.any?(chains, &(&1.id == socket.assigns.call_chain_id)),
            do: socket.assigns.call_chain_id,
            else: chains |> List.first() |> then(&(&1 && &1.id))

        assign(socket, my_chains: chains, call_chain_id: selected)

      {:error, _error} ->
        socket
    end
  end

  defp toggle_follow(socket, actor, "person", target_str) do
    case Integer.parse(target_str) do
      {person_id, ""} -> toggle_follow_key(socket, actor, {:person, person_id})
      _other -> socket
    end
  end

  defp toggle_follow(socket, actor, "chain", chain_id),
    do: toggle_follow_key(socket, actor, {:chain, chain_id})

  defp toggle_follow(socket, _actor, _kind, _target), do: socket

  defp toggle_follow_key(socket, actor, key) do
    case Map.get(socket.assigns.follow_ids, key) do
      nil -> create_follow_key(socket, actor, key)
      follow_id -> delete_follow_key(socket, actor, follow_id)
    end
  end

  defp create_follow_key(socket, actor, {:person, person_id}) do
    case Research.follow_person(%{subject_person_id: person_id}, actor: actor) do
      {:ok, _follow} ->
        socket |> load_follows() |> refresh_stream_entries(&(&1.actor_id == person_id))

      {:error, _error} ->
        socket
    end
  end

  defp create_follow_key(socket, actor, {:chain, chain_id}) do
    case Research.follow_chain(%{subject_chain_id: chain_id}, actor: actor) do
      {:ok, _follow} ->
        socket |> load_follows() |> refresh_stream_entries(&(&1.chain_id == chain_id))

      {:error, _error} ->
        socket
    end
  end

  defp delete_follow_key(socket, actor, follow_id) do
    with {:ok, follow} when not is_nil(follow) <- Research.get_follow(follow_id, actor: actor),
         :ok <- Research.unfollow(follow, actor: actor) do
      socket |> load_follows() |> refresh_after_unfollow()
    else
      _other -> socket
    end
  end

  defp refresh_after_unfollow(%{assigns: %{tab: :following}} = socket), do: reset_activity(socket)
  defp refresh_after_unfollow(socket), do: refresh_stream_entries(socket, &is_map/1)

  defp apply_your_call(socket, entry_id, _source_id, "skip") do
    socket
    |> assign(:called_entries, Map.put(socket.assigns.called_entries, entry_id, :skipped))
    |> refresh_stream_entry(entry_id)
  end

  defp apply_your_call(
         %{assigns: %{actor: actor, call_chain_id: chain_id}} = socket,
         entry_id,
         source_id,
         bearing
       )
       when not is_nil(actor) and not is_nil(chain_id) and bearing in ["supports", "contradicts"] do
    bearing_atom = String.to_existing_atom(bearing)

    with {:ok, chain} when not is_nil(chain) <- Research.get_chain(chain_id, actor: actor),
         {:ok, keep} <-
           Research.keep_item(
             %{
               source_id: source_id,
               chain_id: chain.id,
               bearing: bearing_atom,
               reason: "Placed from Feed"
             },
             actor: actor
           ),
         {:ok, _placed} <- maybe_place_keep(keep, chain, actor) do
      socket
      |> assign(:called_entries, Map.put(socket.assigns.called_entries, entry_id, bearing_atom))
      |> load_my_chains()
      |> refresh_stream_entry(entry_id)
    else
      _other -> socket
    end
  end

  defp apply_your_call(socket, _entry_id, _source_id, _bearing), do: socket

  defp refresh_stream_entry(socket, entry_id) do
    case Map.get(socket.assigns.activity_by_id, entry_id) do
      nil -> socket
      entry -> stream_insert(socket, :activity, entry)
    end
  end

  defp refresh_stream_entries(socket, pred) do
    socket.assigns.activity_by_id
    |> Map.values()
    |> Enum.filter(pred)
    |> Enum.reduce(socket, &stream_insert(&2, :activity, &1))
  end

  defp maybe_place_keep(%{node_id: nil} = keep, chain, actor),
    do: Research.place_keep(keep, %{expected_revision: chain.revision}, actor: actor)

  defp maybe_place_keep(keep, _chain, _actor), do: {:ok, keep}

  defp canvas(assigns) do
    items =
      for placed <- assigns.shown, do: %{source: placed.item, at: placed.item.last_placed_at}

    chains = chains(assigns)

    %{
      picture: FeedPicture.picture(items, chains, assigns.slice, assigns.time_zone),
      layer_groups: FeedChains.groups(chains)
    }
  end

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

  defp chains(assigns), do: FeedChains.list(ordered(assigns), assigns.layers)

  defp ordered(assigns) do
    {shown, _more} = assigns.items.value || {[], nil}

    placing = fn chain ->
      for placed <- shown, chain.id in placed.item.placing_chain_ids, do: placed.item.id
    end

    (assigns.chains.value || [])
    |> Enum.map(&%{chain: &1, sources: placing.(&1)})
    |> Enum.sort_by(&{-length(&1.sources), &1.chain.title})
  end

  defp layers_path(assigns, on),
    do: Edition.address(~p"/feed", assigns.view, Canvas.address(on), assigns.full?)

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
    sort = socket.assigns.chain_sort
    opts = chain_page_options(sort, nil, 50)

    Read.now(socket, :live_chains, sort, fn ->
      with {:ok, page} <- Research.list_public_chains(Keyword.put(opts, :load, @chain_tile)),
           do: {:ok, page.results}
    end)
  end

  defp clear_or_type_source(socket, typed) do
    socket = assign(socket, typed: typed, link_error: nil)

    if String.trim(typed) == "",
      do: socket |> assign(:link, nil) |> Read.clear(:found),
      else: socket
  end

  defp look_up_source(%{assigns: %{link: url}} = socket, typed, url),
    do: assign(socket, typed: typed, link_error: nil)

  defp look_up_source(socket, typed, url) do
    socket
    |> assign(typed: typed, link: url, link_error: nil)
    |> Read.clear(:found)
    |> find_source_chains(nil)
  end

  defp find_source_chains(%{assigns: %{link: url, actor: actor}} = socket, after_keyset) do
    {_source, shown, _more} = socket.assigns.found.value || {nil, [], nil}
    options = chain_page_options(socket.assigns.chain_sort, after_keyset, @page)

    Read.now(socket, :found, url, fn ->
      with {:ok, source} <- Research.get_source_by_url(url, actor: actor),
           {:ok, chains, more} <- citing_chains(source, options),
           do: {:ok, {source, shown ++ chains, more}}
    end)
  end

  defp citing_chains(nil, _options), do: {:ok, [], nil}

  defp citing_chains(%Source{id: id}, options) do
    with {:ok, page} <-
           Research.list_public_chains_citing(
             id,
             Keyword.put(options, :load, @chain_tile ++ [nodes: Node.citing(id)])
           ),
         do: {:ok, page.results, next_keyset(page)}
  end

  defp chain_page_options("sources", keyset, limit),
    do: [query: [sort: [source_count: :desc]], page: keyset_page(keyset, limit)]

  defp chain_page_options(_newest, keyset, limit), do: [page: keyset_page(keyset, limit)]

  defp keyset_page(nil, limit), do: [limit: limit]
  defp keyset_page(after_keyset, limit), do: [limit: limit, after: after_keyset]

  defp next_keyset(%{more?: true, results: results}), do: List.last(results).__metadata__.keyset
  defp next_keyset(_page), do: nil

  defp unified_entries(takes, chains, filter, chain_sort) do
    take_items = if filter in ["all", "takes"], do: Enum.map(takes, &take_entry/1), else: []
    chain_items = if filter in ["all", "chains"], do: Enum.map(chains, &chain_entry/1), else: []

    if filter == "chains" and chain_sort == "sources" do
      chain_items
    else
      (take_items ++ chain_items)
      |> Enum.sort_by(&entry_sort_key/1, :desc)
    end
  end

  defp take_entry(take) do
    %{
      kind: :take,
      id: take.id,
      at: take.published_at || take.inserted_at,
      author: take.author_display_name || "Researcher",
      record: take
    }
  end

  defp chain_entry(chain) do
    %{
      kind: :chain,
      id: chain.id,
      at: chain.published_at || chain.inserted_at,
      author: chain_owner_label(chain.owner_person),
      record: chain
    }
  end

  defp entry_sort_key(%{at: nil}), do: 0
  defp entry_sort_key(%{at: at}), do: DateTime.to_unix(at, :microsecond)

  defp chain_owner_label(%{name: name}) when is_binary(name) and name != "", do: name

  defp chain_owner_label(%{wallet: wallet}) when is_binary(wallet),
    do: String.slice(wallet, 0, 10)

  defp chain_owner_label(_other), do: "Researcher"

  defp take_strategies(%{strategies: strategies}) when is_list(strategies),
    do: strategies |> Enum.map(&Atom.to_string(&1.strategy_type)) |> Enum.uniq()

  defp take_strategies(_take), do: []

  defp read_slice(socket), do: socket |> Read.clear(:items) |> read_items(nil) |> read_chains()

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
