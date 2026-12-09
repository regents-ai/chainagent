defmodule ChainagentWeb.LakeLive do
  @moduledoc """
  The Lake: every link in it (`Chainagent.Research.Source` `:lake`, `in_lake`),
  brought by a Stream, a person or an agent, or cited by a public chain, by slice
  of time, an hour or a day in UTC shown in the reader's own zone
  (`ChainagentWeb.TimeZone`), newest first. Above them, how many arrived in
  the slice and how many Jev labelled Hype, Fact and Signal; a reader narrows the
  list to one label or one Stream. Each item opens its Source page and says how
  many public chains cite it. A link cited only on private chains, or only kept,
  is never in it.

  A signed-in person brings a link with Bring (`Chainagent.Research` `bring_link`),
  which says first that it publishes the link; the slice is read again.

  Anyone reads it, as nobody in particular. A page is read at a time, and "More"
  adds the next under the ones on screen. An item Jev labels while the page is
  open takes its label in place, with the counts read again, as the shell hears
  it (`Chainagent.Research.Source.lake_topic/0`). The feeds' words are shown as
  text, never as markup.
  """

  use ChainagentWeb, :live_component

  import ChainagentWeb.Components.PageHead

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Lake, SignalRouter, Slice, Source, WatchlistMatcher}

  alias ChainagentWeb.{
    AgentShowcase,
    Format,
    FormErrors,
    Read,
    ShowcaseParts,
    TelemetryViews,
    TimeZone
  }

  alias ChainagentWeb.Components.{ChainParts, SignalParts, TelemetryStage}
  alias ChainagentWeb.Live.Session
  alias Regent.{Icons, Primitives}

  @page 24
  @sizes [%{value: "hour", label: "Hour"}, %{value: "day", label: "Day"}]
  @size_names %{"hour" => :hour, "day" => :day}
  @label_names %{"all" => nil, "hype" => :hype, "fact" => :fact, "signal" => :signal}

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       actor: nil,
       bring: nil,
       brought: nil,
       slice: Slice.at(:hour, DateTime.utc_now()),
       label: nil,
       route_label: nil,
       stream_id: nil,
       query: "",
       sample_stream: nil,
       stream_list: %Read{},
       counts: %Read{},
       items: %Read{},
       my_chains: [],
       watchlist: [],
       signal_chains: %{},
       routed_signals: %{},
       default_signal_chain_id: nil,
       target_chain_query: "",
       shown_limit: 24
     )}
  end

  @impl true
  def update(%{refresh_watchlist: true}, socket) do
    {:ok, load_actor_context(socket)}
  end

  def update(%{public_activity: true}, socket) do
    empty? = socket.assigns.items.value == {[], nil} and Slice.current?(socket.assigns.slice)
    {:ok, if(empty?, do: read_slice(socket), else: socket)}
  end

  # An item Jev labelled: shown in place if it is on screen, and the counts read again.
  def update(%{labelled: %{id: id} = labelled}, socket) do
    {shown, more} = socket.assigns.items.value || {[], nil}

    if Enum.any?(shown, &(&1.id == id)) do
      shown = Enum.map(shown, &if(&1.id == id, do: Map.merge(&1, labelled), else: &1))
      items = %{socket.assigns.items | value: {shown, more}}
      {:ok, socket |> assign(:items, items) |> read_counts()}
    else
      {:ok, read_counts(socket)}
    end
  end

  # The shell renders this with every update of its own; the page is read once,
  # and Bring is made again only for a different person.
  def update(%{id: id, lease: lease, account: account, time_zone: zone} = assigns, socket) do
    actor = account && Human.for_account(account)
    socket = assign(socket, id: id, lease: lease, time_zone: zone)
    socket = if socket.assigns.actor == actor, do: socket, else: take_actor(socket, actor)

    label = Map.get(@label_names, assigns[:route_label])

    cond do
      socket.assigns.items.generation == 0 ->
        {:ok, socket |> select_route_label(label) |> read_streams() |> read_slice()}

      label != socket.assigns.route_label ->
        {:ok, socket |> select_route_label(label) |> read_slice()}

      true ->
        {:ok, socket}
    end
  end

  # The home intake links to today's UTC slice. Remember the link independently so
  # later updates from the shell preserve a filter the visitor picked in the form.
  defp select_route_label(socket, label) do
    size = if label, do: :day, else: :hour
    assign(socket, route_label: label, label: label, slice: Slice.at(size, DateTime.utc_now()))
  end

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account), do: assign(socket, :actor, Human.for_account(account))

  defp take_actor(socket, actor),
    do: socket |> assign(actor: actor, brought: nil) |> new_bring() |> load_actor_context()

  defp new_bring(%{assigns: %{actor: nil}} = socket), do: assign(socket, :bring, nil)

  defp new_bring(%{assigns: %{actor: actor}} = socket),
    do:
      assign(
        socket,
        :bring,
        Source |> AshPhoenix.Form.for_action(:bring, actor: actor, as: "bring") |> to_form()
      )

  @impl true
  def handle_event("filter", params, socket) do
    size = Map.get(@size_names, params["size"], socket.assigns.slice.size)
    label = Map.get(@label_names, params["label"], socket.assigns.label)
    stream_id = stream_id(params["stream"], socket.assigns.stream_list.value || [])
    query = params |> Map.get("q", socket.assigns.query) |> String.slice(0, 100)

    slice =
      if size == socket.assigns.slice.size,
        do: socket.assigns.slice,
        else: Slice.at(size, latest(socket.assigns.slice))

    sample_stream = Enum.find(AgentShowcase.streams(), &(&1 == params["stream"]))

    {:noreply,
     socket
     |> assign(
       slice: slice,
       label: label,
       stream_id: stream_id,
       query: query,
       sample_stream: sample_stream
     )
     |> read_slice()}
  end

  def handle_event("clear_search", _params, socket),
    do: {:noreply, socket |> assign(:query, "") |> read_slice()}

  def handle_event("earlier", _params, socket),
    do: {:noreply, socket |> assign(:slice, Slice.previous(socket.assigns.slice)) |> read_slice()}

  def handle_event("later", _params, socket) do
    if Slice.current?(socket.assigns.slice),
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(:slice, Slice.next(socket.assigns.slice)) |> read_slice()}
  end

  def handle_event("more", _params, socket) do
    {_shown, more} = socket.assigns.items.value
    {:noreply, socket |> update(:shown_limit, &(&1 + @page)) |> read_items(more)}
  end

  def handle_event("pick_signal_chain", %{"source_id" => src_id, "chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply,
       assign(socket, :signal_chains, Map.put(socket.assigns.signal_chains, src_id, chain_id))}
    else
      {:noreply, socket}
    end
  end

  def handle_event("route_signal", %{"source" => src_id, "stance" => "skip"}, socket) do
    routed =
      Map.put(socket.assigns.routed_signals, src_id, %{
        bearing: :skipped,
        chain_id: nil,
        chain_title: nil
      })

    {:noreply, assign(socket, :routed_signals, routed)}
  end

  def handle_event(
        "route_signal",
        %{"source" => src_id, "chain" => chain_id, "stance" => stance},
        %{assigns: %{actor: actor}} = socket
      )
      when not is_nil(actor) and stance in ["agree", "disagree"] do
    case SignalRouter.route(actor, chain_id, src_id, stance) do
      {:ok, %{chain: chain, bearing: bearing}} ->
        routed =
          Map.put(socket.assigns.routed_signals, src_id, %{
            bearing: bearing,
            chain_id: chain.id,
            chain_title: chain.title
          })

        {:noreply, socket |> assign(:routed_signals, routed) |> load_actor_context()}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("bring_typed", %{"bring" => params}, socket),
    do:
      {:noreply,
       assign(socket,
         bring: AshPhoenix.Form.validate(socket.assigns.bring, params),
         brought: nil
       )}

  # A link brought, or one already in the Lake by being brought, says so; the
  # slice on screen is read again.
  def handle_event("bring", %{"bring" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.bring, params: params) do
      {:ok, source} ->
        {:noreply, socket |> assign(:brought, source) |> new_bring() |> read_slice()}

      {:error, form} ->
        {:noreply, assign(socket, bring: form, brought: nil)}
    end
  end

  def handle_event("filter_target_chains", %{"q" => q}, socket),
    do: {:noreply, assign(socket, :target_chain_query, String.slice(q, 0, 80))}

  def handle_event("pick_default_signal_chain", %{"chain_id" => chain_id}, socket) do
    if Enum.any?(socket.assigns.my_chains, &(&1.id == chain_id)) do
      {:noreply, assign(socket, :default_signal_chain_id, chain_id)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("show_more_lake", _params, socket),
    do: {:noreply, update(socket, :shown_limit, &(&1 + 24))}

  @impl true
  def render(assigns) do
    assigns = prepare_render_assigns(assigns)

    ~H"""
    <article id="lake-page" class="account-page lake-page board-page">
      <.page_head title="Public Lake">
        <:subtitle>
          All incoming public data sources (the Input Lake) from feeds, people, and agents, labelled Fact, Signal, or Hype before anyone places them on a Cause &amp; Effect Chain.
        </:subtitle>
        <:tip>
          A shared inbox for public links from news feeds, people and agents. Jev labels incoming links as Fact, Signal or Hype.
        </:tip>
        <:actions>
          <.link patch={~p"/inventory"} class="explore-cta explore-cta--secondary">
            <Icons.icon name="rss" />Data Inventory
          </.link>
        </:actions>
      </.page_head>

      <TelemetryStage.lake_stage id="lake-telemetry" payload={@telemetry_lake} />

      <.form
        :if={@bring}
        for={@bring}
        id="lake-bring"
        class="lake-bring"
        phx-change="bring_typed"
        phx-submit="bring"
        phx-target={@myself}
      >
        <Primitives.field
          :let={field}
          id="lake-bring-url"
          label="Link"
          errors={FormErrors.messages(@bring[:url])}
        >
          <input
            id={field.id}
            type="url"
            name={@bring[:url].name}
            value={@bring[:url].value}
            maxlength="2048"
            placeholder="https://"
            autocomplete="off"
            inputmode="url"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          />
          <:hint>Bringing a link publishes it in the Input Lake, where anyone can read it.</:hint>
        </Primitives.field>
        <div class="lake-bring__submit">
          <Primitives.button type="submit" phx-disable-with="Bringing…">Bring</Primitives.button>
        </div>
      </.form>
      <Primitives.notice :if={@brought} id="lake-brought" tone="success">
        <.link navigate={~p"/sources/#{@brought.id}"}>{@brought.title}</.link>
        {if @brought.__metadata__.brought,
          do: "is in the Input Lake now.",
          else: "was already in the Input Lake."}
      </Primitives.notice>

      <form
        id="lake-filters"
        class="lake-filters"
        phx-change="filter"
        phx-submit="filter"
        phx-target={@myself}
      >
        <Primitives.segmented
          id="lake-size"
          label="Slice"
          name="size"
          phx-hook="MotionTravel"
          options={sizes()}
          value={Atom.to_string(@slice.size)}
        />
        <Primitives.segmented
          id="lake-label"
          label="Label"
          name="label"
          phx-hook="MotionTravel"
          options={ChainParts.lake_label_options()}
          value={if @label, do: Atom.to_string(@label), else: "all"}
        />
        <Primitives.field :let={field} id="lake-stream" label="Stream">
          <select id={field.id} name="stream" aria-describedby={field.described_by}>
            <option value="" selected={is_nil(@stream_id) and (!@showcase? or is_nil(@sample_stream))}>
              All
            </option>
            <option
              :for={stream <- @streams_shown}
              value={stream.id}
              selected={@stream_id == stream.id}
            >
              {Format.truncate(stream.name, 60)}
            </option>
            <optgroup :if={@showcase?} label="Sample streams">
              <option
                :for={name <- AgentShowcase.streams()}
                value={name}
                selected={@sample_stream == name}
              >
                {name}
              </option>
            </optgroup>
          </select>
        </Primitives.field>
        <Primitives.field :let={field} id="lake-search" label="Search">
          <input
            id={field.id}
            type="search"
            name="q"
            value={@query}
            maxlength="100"
            placeholder="Title, publisher, or excerpt"
            autocomplete="off"
            phx-debounce="250"
            aria-describedby={field.described_by}
          />
        </Primitives.field>
      </form>

      <.slice_nav id="lake-slice" slice={@slice} time_zone={@time_zone} myself={@myself} />

      <Primitives.notice :if={@counts.state in [:error, :stale]} tone="error">
        The counts couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <dl
        :if={@counts.value && !@showcase?}
        id="lake-counts"
        class="lake-counts board-stats"
      >
        <div class="lake-count">
          <dt>Arrived</dt>
          <dd>
            <Primitives.figure
              id="lake-count-arrived"
              value={Format.int(@counts.value.arrived)}
            />
          </dd>
        </div>
        <div
          :for={{label, name} <- [hype: "Hype", fact: "Fact", signal: "Signal"]}
          class="lake-count"
          data-label={label}
        >
          <dt>{name}</dt>
          <dd>
            <Primitives.figure
              id={"lake-count-#{label}"}
              value={Format.int(Map.fetch!(@counts.value, label))}
            />
          </dd>
        </div>
      </dl>

      <Primitives.notice :if={@items.state in [:error, :stale]} tone="error">
        The Input Lake couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>

      <ShowcaseParts.lake :if={@showcase?} stream={@sample_stream} label={@label} />

      <Primitives.empty_state
        :if={!@showcase? and @items.state in [:ready, :empty] and @shown == []}
        id="lake-empty"
        title={if @trimmed_query != "", do: "No matches", else: "No items"}
      >
        <p :if={@trimmed_query != ""}>
          Nothing in this {slice_word(@slice.size)} matches “{@trimmed_query}”.
        </p>
        <p :if={@trimmed_query == ""}>
          Nothing arrived in this {slice_word(@slice.size)}.
        </p>
        <div :if={@trimmed_query != ""} class="chain-more">
          <Primitives.button
            id="lake-clear-search"
            type="button"
            variant="secondary"
            phx-click="clear_search"
            phx-target={@myself}
          >
            Clear search
          </Primitives.button>
        </div>
      </Primitives.empty_state>

      <SignalParts.chain_target_bar
        :if={@actor && @shown != []}
        id="lake-signal-chain-bar"
        my_chains={@my_chains}
        selected_chain_id={@default_chain_id}
        query={Map.get(assigns, :target_chain_query, "")}
        myself={@myself}
      />

      <ol
        :if={@shown != []}
        id="lake-items"
        class="lake-items"
        phx-hook="MotionSwap"
        data-part=".lake-label"
      >
        <li
          :for={item <- @shown}
          id={"lake-#{item.id}"}
          class="lake-item"
          data-swap={item.label || item.label_state}
        >
          <div class="lake-item__head">
            <.link navigate={~p"/sources/#{item.id}"} class="lake-item__title">{item.title}</.link>
            <ChainParts.lake_label id={"lake-#{item.id}-label"} source={item} states />
          </div>
          <p :if={item.summary} class="lake-item__summary" title={item.summary}>{item.summary}</p>
          <p class="lake-item__meta">
            <span>{ChainParts.publisher(item)}</span>
            <span>{arrived(item.inserted_at, @slice.size, @time_zone)}</span>
            <span :if={item.stream} class="lake-item__origin">
              <Icons.icon name="rss" />{item.stream.name}
            </span>
            <span id={"lake-#{item.id}-chains"}>
              <ChainParts.count value={item.public_chain_count} one="C&E chain" many="C&E chains" />
            </span>
          </p>
          <ChainagentWeb.Components.AgentCopy.controls
            id={"lake-copy-#{item.id}"}
            kind={:source}
            record={item}
          />
          <SignalParts.thesis_router
            :if={@actor && @my_chains != []}
            id={"lake-router-#{item.id}"}
            source_id={item.id}
            actor={@actor}
            my_chains={@my_chains}
            selected_chain_id={
              Map.get(@signal_chains, item.id) ||
                Map.get(assigns, :default_signal_chain_id) ||
                WatchlistMatcher.suggest_chain(item, @my_chains, @default_chain_id)
            }
            routed={Map.get(@routed_signals, item.id)}
            myself={@myself}
          />
        </li>
      </ol>

      <div :if={not is_nil(@more) or @shown_more > 0} class="chain-more">
        <Primitives.button
          :if={@shown_more > 0}
          id="lake-shown-more"
          type="button"
          variant="secondary"
          phx-click="show_more_lake"
          phx-target={@myself}
        >
          Show more ({Format.int(@shown_more)} remaining)
        </Primitives.button>
        <Primitives.button
          :if={not is_nil(@more) and @shown_more == 0}
          id="lake-more"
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

  attr :id, :string, required: true
  attr :slice, Slice, required: true
  attr :time_zone, :string, required: true
  attr :myself, :any, required: true

  @doc "The slice on screen, in the reader's zone, with steps to the one before and the one after."
  def slice_nav(assigns) do
    ~H"""
    <nav id={@id} class="lake-slice" aria-label="Slice">
      <Primitives.button
        id={"#{@id}-earlier"}
        type="button"
        variant="secondary"
        arrow={false}
        phx-click="earlier"
        phx-target={@myself}
      >
        <Icons.icon name="chevron-left" />Earlier
      </Primitives.button>
      <p id={"#{@id}-name"} class="lake-slice__name">{TimeZone.slice_name(@slice, @time_zone)}</p>
      <Primitives.button
        id={"#{@id}-later"}
        type="button"
        variant="secondary"
        phx-click="later"
        phx-target={@myself}
        disabled={Slice.current?(@slice)}
      >
        Later
      </Primitives.button>
    </nav>
    """
  end

  @doc "What a slice of `size` is called in a sentence."
  def slice_word(:hour), do: "hour"
  def slice_word(:day), do: "day"
  def slice_word(:week), do: "week"

  @doc "The moment of a slice to show at a new size: now for the current slice, its start otherwise."
  def latest(slice),
    do: if(Slice.current?(slice), do: DateTime.utc_now(), else: slice.starts_at)

  defp sizes, do: @sizes

  defp arrived(at, :hour, zone), do: TimeZone.clock(at, zone)
  defp arrived(at, _size, zone), do: "#{TimeZone.date(at, zone)}, #{TimeZone.clock(at, zone)}"

  # Only a Stream the page listed is taken; anything else shows them all.
  defp stream_id(id, streams) do
    if Enum.any?(streams, &(&1.id == id)), do: id
  end

  defp read_slice(socket) do
    socket
    |> Read.clear(:items)
    |> read_counts()
    |> read_items(nil)
  end

  defp read_streams(socket),
    do: Read.now(socket, :stream_list, :everyone, fn -> Research.list_streams() end)

  defp read_counts(%{assigns: %{slice: slice, stream_id: stream_id, query: query}} = socket) do
    q = blank_to_nil(query)
    Read.now(socket, :counts, {slice, stream_id, q}, fn -> Lake.counts(slice, stream_id, q) end)
  end

  # The items on screen and where the next page starts, nil after the last.
  defp read_items(%{assigns: assigns} = socket, after_keyset) do
    {shown, _more} = assigns.items.value || {[], nil}
    page = if after_keyset, do: [limit: @page, after: after_keyset], else: [limit: @page]
    only = %{label: assigns.label, stream_id: assigns.stream_id, q: blank_to_nil(assigns.query)}

    Read.now(socket, :items, {assigns.slice, only}, fn ->
      with {:ok, page} <-
             Research.list_lake(assigns.slice.starts_at, assigns.slice.ends_at, only,
               page: page,
               load: [:public_chain_count, :stream]
             ) do
        more = if page.more?, do: List.last(page.results).__metadata__.keyset
        {:ok, {shown ++ page.results, more}}
      end
    end)
  end

  defp load_actor_context(%{assigns: %{actor: nil}} = socket),
    do: assign(socket, my_chains: [], watchlist: [])

  defp load_actor_context(%{assigns: %{actor: actor}} = socket) do
    chains =
      case Research.list_chains_by_owner(actor.human_account_id, page: [limit: 100], actor: actor) do
        {:ok, %{results: list}} -> list
        _ -> []
      end

    watchlist =
      case Research.list_my_watchlist(actor: actor) do
        {:ok, list} -> list
        _ -> []
      end

    assign(socket, my_chains: chains, watchlist: watchlist)
  end

  defp blank_to_nil(query) when is_binary(query) do
    case String.trim(query) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_query), do: nil

  defp prepare_render_assigns(assigns) do
    {all_shown, more} = assigns.items.value || {[], nil}
    shown_limit = Map.get(assigns, :shown_limit, 24)
    shown = Enum.take(all_shown, shown_limit)
    shown_more = max(length(all_shown) - shown_limit, 0)
    trimmed_query = String.trim(assigns.query)
    showcase? = lake_showcase?(all_shown, trimmed_query, assigns)
    streams_shown = assigns.stream_list.value || []

    telemetry_lake =
      TelemetryViews.lake_payload(shown, streams_shown, assigns.counts.value, assigns.slice,
        showcase?: showcase?,
        sample_stream: assigns.sample_stream,
        label: assigns.label,
        time_zone: assigns.time_zone
      )

    default_chain_id =
      Map.get(assigns, :default_signal_chain_id) ||
        case assigns.my_chains do
          [first | _] -> first.id
          _ -> nil
        end

    assign(assigns,
      shown: shown,
      shown_more: shown_more,
      more: more,
      showcase?: showcase?,
      trimmed_query: trimmed_query,
      streams_shown: streams_shown,
      telemetry_lake: telemetry_lake,
      default_chain_id: default_chain_id
    )
  end

  defp lake_showcase?([], "", assigns) do
    assigns.items.state == :ready and assigns.stream_id == nil and
      match?(%Read{state: :ready, value: %{arrived: 0}}, assigns.counts) and
      Slice.current?(assigns.slice)
  end

  defp lake_showcase?(_shown, _query, _assigns), do: false
end
