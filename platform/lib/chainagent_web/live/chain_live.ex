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

  Layers over the canvas turn on and off, each a lane of its own in its chain
  colour, by its place in the list: each chain node's chain, which also opens in
  place in the Timeline, on the revision it was pinned at, read only; then the
  public chains attached to this one, by stance; a chain the reader may not see
  shows as not available and nothing of it. Last, the Lake: the Lake's items of
  the chain's dates that no lane on cites, as dots beneath the lanes, a few
  hundred at most, and the canvas says so when there were more. Which are on is
  in the address, `?layers=`, the chain nodes' ids, the attached chains' ids and
  `lake`, and changes by patch; with none named, the attached chains counted
  beside the claim are on, and the rest are off. `?full=1` has the canvas fill
  the window.

  Under the Timeline, For and Against list the chain's newest items that
  support and that contradict its claim, as its owner's agent judged them and
  its owner corrected them (`Chainagent.Research.Keep` `:bearing_on`), each with
  Jev's label, its publisher and when it was kept, five at a time with More for
  the rest: those placed on it while it is public for every reader, and for its
  owner those kept for it and not placed yet too, marked Private. A list, never
  a score: nothing counts or weighs one side against the other.

  Then Attached shows the public chains attached to it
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

  A chain tied to a market (`Chainagent.Research.Market`) shows it under Market:
  its name, opening the market's own page, its outcome's latest price and hour,
  and its venue, a link to the market there. The market's last price each day
  over the chain's dates (`Chainagent.Research.MarketPrice.closes_between/3`)
  heads the Timeline as a line, stands beside each dated plane it has a price
  for, and runs down the canvas as a quiet line beside the dates; an undated
  node has none. A price is context, never advice, and is drawn in no colour of
  its own.

  A Series says its reading wherever it shows, as it reads now
  (`Chainagent.Research.Series`); in a chain node's chain, as it read when that
  revision was made. On the canvas each of the chain's own Series runs as a
  line from its start day to its latest price's: its start and latest price
  come with the chain, and its market's close on each day between is read once
  the page connects, filling the line in where it stands.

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

  alias Chainagent.Research.{
    Chain,
    Conflict,
    FeaturedReports,
    Forecasts,
    LiveQuotes,
    Market,
    MarketPrice,
    NodeLibrary,
    Refused,
    Revision,
    Series,
    TakeScaffold,
    WatchlistMatcher
  }

  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.ChainAttachLive

  alias ChainagentWeb.Components.{
    Canvas,
    ChainMonitor,
    ChainParts,
    ForecastPanel,
    MarketTrail,
    PrivateView,
    ResearchDesk,
    SemanticChain,
    SignalParts,
    TakeWorkbench,
    TelemetryStage
  }

  alias ChainagentWeb.{Format, Motion, Read, ShellLive, TelemetryViews}
  alias ChainagentWeb.Live.Session
  alias Regent.{Icons, Primitives}

  @load [
    :owner_person,
    :first_on,
    :last_on,
    :source_count,
    :supporting_count,
    :disputing_count,
    market: [:latest_price, :latest_hour]
  ]
  @tile [:first_on, :last_on, :source_count, :owner_person]
  @page 50
  # Items each of For and Against shows at a time.
  @bearings 5
  @bearing_lists [
    {"for", "For", :supporting},
    {"against", "Against", :contradicting}
  ]
  @stance_groups [
    {"supporting", "Supporting", :supports},
    {"disputing", "Disputing", :disputes},
    {"other", "Other", :none}
  ]
  @unchanged "That couldn’t be changed. Try again."
  @recon_relations %{
    "led_to" => :led_to,
    "supports" => :supports,
    "contradicts" => :contradicts,
    "related" => :related,
    "bears_on" => :bears_on
  }
  @modes %{reporting: "Reporting", thesis: "Thesis", prediction: "Prediction"}
  @views [%{value: "timeline", label: "Timeline"}, %{value: "canvas", label: "Canvas"}]
  @layer_load [:owner_person, :links, nodes: [:reading, citations: :source]]
  @lake_most 300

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
       personal: %Read{},
       personal?: false,
       editing: nil,
       input_error: nil,
       series: nil,
       arrivals: %Read{},
       reports: %Read{},
       forecasts: %Read{},
       resolution_error: nil,
       quotes: %Read{},
       market_pending?: false,
       attached: %Read{},
       attached_to: %Read{},
       supporting: %Read{},
       contradicting: %Read{},
       layer_chains: %Read{},
       lake: %Read{},
       closes: %Read{},
       series_closes: %Read{},
       layers: nil,
       full?: false,
       editable?: false,
       library: NodeLibrary.list_for_actor(nil),
       watchlist: [],
       recon_notice: nil,
       opened: %{},
       said: %{}
     )}
  end

  # The chain changed: read again, keeping the references open as they are, since
  # each is pinned to its revision.
  @impl true
  def update(%{changed: true}, socket), do: {:ok, socket |> read() |> PrivateView.refresh()}

  def update(%{pulls: true}, socket), do: {:ok, PrivateView.refresh(socket)}

  def update(%{market_changed: true}, socket) do
    if (socket.assigns.series || FeaturedReports.topic(socket.assigns.chain_id)) &&
         !socket.assigns.market_pending? do
      send_update_after(socket.assigns.myself, [market_arrivals: true], 750)
      {:ok, assign(socket, market_pending?: true)}
    else
      {:ok, socket}
    end
  end

  def update(%{market_arrivals: true}, socket), do: {:ok, read_arrivals(socket)}

  def update(%{prices_for: slug}, socket) do
    case socket.assigns.series do
      %{slug: ^slug} -> {:ok, quote_series(socket)}
      _ -> {:ok, socket}
    end
  end

  # The shell renders this with every update of its own, so the chain is read
  # again only for a different reader or chain.
  def update(
        %{
          id: id,
          lease: lease,
          account: account,
          chain_id: chain_id,
          monitor?: monitor?,
          workbench?: workbench?,
          node_id: node_id,
          hide: hide,
          layers: layers,
          full?: full?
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
        monitor?: monitor?,
        workbench?: workbench?,
        node_id: node_id,
        hidden: hidden(hide),
        layers: layers,
        full?: full?
      )

    cond do
      socket.assigns.shown != {actor, chain_id} ->
        {:ok,
         socket
         |> PrivateView.reset()
         |> assign(resolution_error: nil, shown: {actor, chain_id}, opened: %{})
         |> read()}

      moved? ->
        {:ok, layer(socket)}

      true ->
        {:ok, socket}
    end
  end

  # A layer turned on or off, in the address so the same layers open again.
  @impl true
  def handle_event("resolve_question", params, socket) do
    chain = socket.assigns.chain.value

    with %Chain{} <- chain,
         true <- params["revision"] == to_string(chain.claim_revision),
         {:ok, at} <- utc_result_time(params["known_at"]),
         {:ok, _} <-
           Research.resolve_question(
             %{
               chain_id: chain.id,
               claim_revision: chain.claim_revision,
               url: params["url"],
               outcome: params["outcome"],
               known_at: at
             },
             actor: socket.assigns.actor
           ) do
      {:noreply, socket |> assign(resolution_error: nil) |> read_reports()}
    else
      _ ->
        {:noreply,
         assign(socket,
           resolution_error:
             "Could not record the result. Check the question, UTC time and public HTTPS source."
         )}
    end
  end

  def handle_event("input:" <> action, params, socket) do
    {:noreply, PrivateView.event(action, params, socket)}
  end

  def handle_event("layer", %{"layer" => key}, socket) do
    on = Canvas.toggle(layers_on(socket.assigns), key)
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  # Every layer on, or none.
  def handle_event("layers", %{"to" => to}, socket) do
    on = if to == "all", do: Enum.map(layer_list(socket.assigns), & &1.key), else: []
    {:noreply, push_patch(socket, to: layers_path(socket.assigns, on))}
  end

  # A relation's links turned off or on again, in the address so they stay so.
  def handle_event("relation", %{"relation" => name}, socket) do
    %{hidden: hidden} = socket.assigns
    relation = Map.fetch!(Map.new(relation_names()), name)

    hidden =
      if relation in hidden,
        do: List.delete(hidden, relation),
        else: [relation | hidden]

    {:noreply, push_patch(socket, to: chain_path(socket.assigns, hidden: hidden))}
  end

  # The next page of attachments, under the ones on screen.
  def handle_event("more", %{"list" => list}, socket) do
    name =
      Map.fetch!(
        %{
          "attached" => :attached,
          "attached-to" => :attached_to,
          "for" => :supporting,
          "against" => :contradicting
        },
        list
      )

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

  def handle_event("recon_create_node", params, socket) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       attrs = %{
         kind: :point,
         title: params |> Map.get("title", "") |> to_string() |> String.trim(),
         comment: blank_to_nil(params["comment"]),
         event_on: parse_iso_date(params["event_on"]),
         importance: parse_importance(params["importance"]),
         expected_revision: chain.revision,
         reason: "Added on causal graph"
       }

       case Research.add_node(chain.id, attrs, actor: actor) do
         {:ok, node} ->
           socket |> read() |> assign(:recon_notice, {"ok", ~s(Added "#{node.title}".)})

         {:error, error} ->
           recon_failure(socket, error)
       end
     end)}
  end

  def handle_event("recon_agent_node", %{"prompt" => prompt} = params, socket) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       event_on = parse_iso_date(params["event_on"])

       with {:ok, attrs} <-
              NodeLibrary.synthesize_node_from_prompt(to_string(prompt), chain,
                event_on: event_on
              ),
            {:ok, node} <-
              Research.add_node(
                chain.id,
                Map.merge(attrs, %{
                  expected_revision: chain.revision,
                  reason: "Created via voice or agent prompt"
                }),
                actor: actor
              ) do
         socket |> read() |> assign(:recon_notice, {"ok", ~s(Agent created "#{node.title}".)})
       else
         {:error, :empty_prompt} ->
           assign(socket, :recon_notice, {"error", "Speak or type what the node should say."})

         {:error, error} ->
           recon_failure(socket, error)
       end
     end)}
  end

  def handle_event(
        "recon_create_link",
        %{"from_node_id" => from_id, "to_node_id" => to_id, "relation" => rel_str},
        socket
      ) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       case Map.fetch(@recon_relations, rel_str) do
         {:ok, relation} ->
           attrs = %{
             from_node_id: from_id,
             to_node_id: to_id,
             relation: relation,
             expected_revision: chain.revision,
             reason: "Linked on causal graph"
           }

           case Research.add_link(chain.id, attrs, actor: actor) do
             {:ok, _link} ->
               socket |> read() |> assign(:recon_notice, {"ok", "Line added."})

             {:error, error} ->
               recon_failure(socket, error)
           end

         :error ->
           assign(socket, :recon_notice, {"error", "Choose a valid line type."})
       end
     end)}
  end

  def handle_event("recon_delete_link", %{"link_id" => link_id}, socket) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       case Enum.find(chain.links || [], &(&1.id == link_id)) do
         nil ->
           socket |> read() |> assign(:recon_notice, {"error", "That line is already gone."})

         link ->
           case Research.remove_link(
                  link,
                  %{expected_revision: chain.revision, reason: "Removed on causal graph"},
                  actor: actor
                ) do
             :ok ->
               socket |> read() |> assign(:recon_notice, {"ok", "Line deleted."})

             {:error, error} ->
               recon_failure(socket, error)
           end
       end
     end)}
  end

  def handle_event("recon_archive_node", %{"node_id" => node_id}, socket) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       case NodeLibrary.archive_chain_node(chain, node_id, actor) do
         {:ok, saved} ->
           socket
           |> read()
           |> assign(:recon_notice, {"ok", ~s(Archived "#{saved.title}" to your Node Library.)})

         {:error, :not_found} ->
           socket |> read() |> assign(:recon_notice, {"error", "That node is already gone."})

         {:error, error} ->
           recon_failure(socket, error)
       end
     end)}
  end

  def handle_event(
        "recon_restore_library_node",
        %{"source" => source, "id" => id} = params,
        socket
      ) do
    {:noreply,
     with_editable_chain(socket, fn chain, actor ->
       event_on = parse_iso_date(params["event_on"])

       case NodeLibrary.restore_node(chain, source, id, event_on, actor) do
         {:ok, node} ->
           socket
           |> read()
           |> assign(:recon_notice, {"ok", ~s(Added "#{node.title}" from your Node Library.)})

         {:error, :not_found} ->
           assign(socket, :recon_notice, {"error", "Library node not found."})

         {:error, error} ->
           recon_failure(socket, error)
       end
     end)}
  end

  def handle_event("recon_remove_library_node", %{"library_node_id" => id}, socket) do
    {:noreply,
     with_editable_chain(socket, fn _chain, actor ->
       case Research.get_library_node(id, actor: actor) do
         {:ok, nil} ->
           assign(socket, :library, NodeLibrary.list_for_actor(actor))

         {:ok, entry} ->
           case Research.remove_library_node(entry, actor: actor) do
             :ok ->
               socket
               |> assign(:library, NodeLibrary.list_for_actor(actor))
               |> assign(:recon_notice, {"ok", "Removed from your Node Library."})

             {:error, error} ->
               recon_failure(socket, error)
           end

         {:error, error} ->
           recon_failure(socket, error)
       end
     end)}
  end

  @impl true
  def handle_async({Read, _name, _generation} = name, result, socket),
    do: {:noreply, Read.settle(socket, name, result)}

  # The account as it reads now, before each event (`Session.check_component_lease/2`).
  defp take_account(socket, account),
    do: assign(socket, account: account, actor: Human.for_account(account))

  defp load_actor_watchlist(nil), do: []

  defp load_actor_watchlist(actor) do
    case Research.list_my_watchlist(actor: actor) do
      {:ok, list} -> list
      _ -> []
    end
  end

  @impl true
  def render(%{monitor?: true, chain: %Read{value: %Chain{} = chain}} = assigns) do
    {attached, _} = assigns.attached.value || {[], nil}
    to = &chain_path(assigns, &1)

    assigns =
      assign(assigns,
        shown_chain: chain,
        graph: TelemetryViews.chain_payload(chain, attached, assigns.node_id, [], to_path: to),
        attachments: attached,
        back: to.([])
      )

    ~H"""
    <article id="chain-monitor-page">
      <ChainMonitor.monitor
        chain={@shown_chain}
        graph={@graph}
        attachments={@attachments}
        back={@back}
        stale={@chain.state == :stale}
        closes={@closes.value || %{}}
        series={@series}
        arrivals={@arrivals}
        reports={@reports.value || []}
        forecasts={
          if @forecasts.value, do: Forecasts.history(@forecasts.value, @shown_chain), else: []
        }
        quotes={@quotes}
      />
    </article>
    """
  end

  def render(%{workbench?: false, chain: %Read{value: %Chain{} = chain}} = assigns) do
    {attached, _} = assigns.attached.value || {[], nil}

    result = assigns.forecasts.value && Forecasts.result(assigns.forecasts.value, chain)

    reports =
      case result do
        %{known_at: %DateTime{} = known_at} ->
          Enum.reject(assigns.reports.value || [], fn r ->
            r.published_at && DateTime.after?(r.published_at, known_at)
          end)

        _ ->
          assigns.reports.value || []
      end

    graph =
      chain
      |> SemanticChain.graph(
        attached,
        reports,
        assigns.forecasts.value,
        MarketTrail.stream(assigns.series, assigns.arrivals.value, assigns.quotes.value)
      )
      |> PrivateView.overlay(assigns.personal.value)

    assigns = assign(assigns, shown_chain: chain, graph: graph, shown_reports: reports)

    ~H"""
    <div id="semantic-chain">
      <SemanticChain.page
        chain={@shown_chain}
        graph={@graph}
        node_id={@node_id}
        editable?={@editable?}
        stale?={@chain.state == :stale}
      >
        <:drivers :if={
          @graph[:forecast] && FeaturedReports.topic(@shown_chain.id) == :bitcoin && !@personal?
        }>
          <.live_component
            module={ChainagentWeb.BitcoinDriversLive}
            id={"bitcoin-drivers-#{@shown_chain.claim_revision}"}
            lease={@lease}
            actor={@actor}
            claim={@shown_chain.claim}
            forecast={@graph.forecast}
            points={@graph.points}
            closed?={FeaturedReports.closed?(@shown_chain.id) || !is_nil(@graph.forecast.result)}
          />
        </:drivers>
        <:forecast :if={
          @graph[:forecast] ||
            (@shown_chain.visibility == :public && @shown_chain.mode == :prediction)
        }>
          <ForecastPanel.panel
            :if={@forecasts.value}
            data={@forecasts.value}
            chain={@shown_chain}
            reports={@shown_reports}
            owner?={@actor && @actor.human_account_id == @shown_chain.owner_id}
            target={@myself}
            error={@resolution_error}
          />
          <p :if={@forecasts.state in [:error, :stale]} role="status">
            The latest forecasts are unavailable.
          </p>
        </:forecast>
        <:context>
          <MarketTrail.panel :if={@series} series={@series} quotes={@quotes} arrivals={@arrivals} />
          <PrivateView.panel
            :if={@personal?}
            data={@personal.value}
            target={@myself}
            error={@input_error}
            edit={@editing}
          />
        </:context>
        <:watch :if={@shown_chain.visibility == :public}>
          <button
            :if={@actor}
            type="button"
            id="private-toggle"
            class="rd-action"
            phx-click="input:toggle"
            phx-target={@myself}
            aria-pressed={to_string(@personal?)}
          >
            {if @personal?, do: "Back to public", else: "My private view"}
          </button>
          <button :if={!@actor} type="button" class="rd-action" data-account-target="sign-in">My private view</button>
        </:watch>
        <:watch :if={@shown_chain.visibility == :public && !@editable?}>
          <.live_component
            :if={@actor}
            module={ChainagentWeb.WatchChainLive}
            id={"follow-#{@shown_chain.id}"}
            account={@account}
            lease={@lease}
            chain_id={@shown_chain.id}
          />
          <ResearchDesk.watch :if={!@actor} id={"watch-#{@shown_chain.id}"} chain={@shown_chain.id} />
        </:watch>
      </SemanticChain.page>
    </div>
    """
  end

  def render(%{chain: %Read{value: %Chain{} = chain}} = assigns) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})
    {attached, more_attached} = assigns.attached.value || {[], nil}
    {attached_to, more_attached_to} = assigns.attached_to.value || {[], nil}

    {groups, [{_earlier, _title, earlier}, {_hidden, _name, hidden}]} =
      Enum.split(attachment_groups(attached), length(@stance_groups))

    assigns =
      assign(assigns,
        shown_chain: chain,
        nodes: nodes,
        selected: assigns.node_id && Map.get(nodes, assigns.node_id),
        groups: groups,
        earlier_attached: earlier,
        hidden_attached: hidden,
        attached_shown: attached,
        more_attached: more_attached,
        attached_to_shown: attached_to,
        more_attached_to: more_attached_to,
        attachable?: assigns.actor != nil and chain.visibility == :public,
        bearing_reads:
          for({key, title, name} <- @bearing_lists, do: {key, title, Map.fetch!(assigns, name)}),
        standing?: chain.supporting_count > 0 or chain.disputing_count > 0
      )

    on = layers_on(assigns)
    list = Enum.map(layer_list(assigns), &Map.put(&1, :on?, &1.key in on))
    {lake, lake_more?} = lake(assigns, on)
    closes = market_days(chain, assigns.closes)

    telemetry_chain = build_telemetry_chain(chain, attached, assigns)
    impact = TakeScaffold.analyze_chain(chain)
    live_markers = LiveQuotes.markers_for_chain(chain, impact)
    watchlist_matches = WatchlistMatcher.match_chain(chain, assigns[:watchlist] || [], impact)

    assigns =
      assign(assigns,
        to: &chain_path(assigns, &1),
        market: chain.market,
        market_days: closes,
        marked: for(plane <- chain.planes, plane.on, do: plane.on),
        picture: picture(assigns, list, lake, price(chain.market, closes)),
        layer_groups: layer_groups(list),
        lake_more?: lake_more?,
        telemetry_chain: telemetry_chain,
        impact: impact,
        live_markers: live_markers,
        watchlist_matches: watchlist_matches
      )

    ~H"""
    <article id="chain-page" class="chain-page" data-inspecting={to_string(@selected != nil)}>
      <.page_head title={@shown_chain.claim}>
        <:actions>
          <.link patch={~p"/chains/#{@shown_chain.id}"} class="rg-button rg-button--quiet">Map</.link>
          <.link
            id="chain-monitor-open"
            patch={@to.(monitor?: true)}
            class="rg-button rg-button--quiet"
          >
            <Icons.icon name="activity" /> Monitor
          </.link>
          <a
            :if={@shown_chain.supporting_count > 0}
            id="chain-supporting"
            href="#chain-attached-supporting"
            class="rg-button rg-button--quiet"
            phx-hook="MotionCount"
            data-variant={Motion.standard("count")}
          >
            <span class="rg-button__label">
              Supporting <Primitives.figure value={Format.int(@shown_chain.supporting_count)} />
            </span>
          </a>
          <a
            :if={@shown_chain.disputing_count > 0}
            id="chain-disputing"
            href="#chain-attached-disputing"
            class="rg-button rg-button--quiet"
            phx-hook="MotionCount"
            data-variant={Motion.standard("count")}
          >
            <span class="rg-button__label">
              Disputing <Primitives.figure value={Format.int(@shown_chain.disputing_count)} />
            </span>
          </a>
          <ChainParts.link_button
            :if={@shown_chain.visibility == :public and (@editable? or @standing?)}
            id="chain-new-autotake"
            navigate={~p"/board?new=1"}
          >
            New Autotake
          </ChainParts.link_button>
          <ChainParts.link_button
            :if={@editable?}
            id="chain-edit"
            navigate={
              if @shown_chain.nodes != [],
                do: ~p"/app/chains/#{@shown_chain.id}/edit?show=timeline",
                else: ~p"/app/chains/#{@shown_chain.id}/edit"
            }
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
        <Primitives.status :if={@shown_chain.visibility == :private}>Draft</Primitives.status>
        <span>{ChainParts.span(@shown_chain.first_on, @shown_chain.last_on)}</span>
        <span>
          <ChainParts.count value={@shown_chain.source_count} one="source" many="sources" />
        </span>
        <ChainParts.owner id="chain-owner" person={@shown_chain.owner_person} />
      </p>
      <ChainParts.private_notice :if={@shown_chain.visibility == :private} id="chain-private" />
      <p :if={@shown_chain.description} class="chain-description">{@shown_chain.description}</p>

      <SignalParts.live_markers_strip
        id="chain-live-markers"
        markers={@live_markers}
        watchlist_matches={@watchlist_matches}
      />

      <.live_component
        :if={@actor && @lease}
        module={ChainagentWeb.WatchlistAlertsLive}
        id="chain-alerts"
        mode={:chain}
        lease={@lease}
        account={@account}
        chain={@shown_chain}
        live_markers={@live_markers}
      />

      <section
        :if={@market}
        id="chain-market"
        class="chain-section"
        aria-labelledby="chain-market-title"
      >
        <h2 id="chain-market-title">Market</h2>
        <ChainParts.market id="chain-market-card" market={@market} />
      </section>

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
              patch={@to.(node_id: node_id)}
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
          :for={{name, relation} <- ChainParts.toggles()}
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

      <TelemetryStage.chain_stage
        :if={@telemetry_chain}
        id="chain-telemetry"
        payload={@telemetry_chain}
        editable?={@editable?}
        library={@library}
        recon_notice={@recon_notice}
        target={@myself}
      />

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
              full={@full?}
              expand={@to.(full?: true)}
              close={@to.(full?: false)}
            >
              <:layers :if={@layer_groups != []}>
                <Canvas.layers id="chain-layers" groups={@layer_groups} myself={@myself} />
              </:layers>
              <:note :if={@lake_more?}>
                The Input Lake shows its newest <Primitives.figure value={Format.int(lake_most())} />
                items of these dates.
              </:note>
            </Canvas.canvas>
          </div>

          <section id="chain-timeline" class="chain-panel" aria-labelledby="chain-timeline-title">
            <h2 id="chain-timeline-title">Timeline</h2>
            <Primitives.empty_state
              :if={@shown_chain.nodes == []}
              id="chain-timeline-empty"
              title="No nodes"
            />
            <ChainParts.sparkline
              :if={map_size(@market_days) > 1}
              id="chain-price"
              market={@market}
              days={@market_days}
              marked={@marked}
            />
            <ChainParts.timeline
              id="chain-planes"
              planes={@shown_chain.planes}
              nodes={@nodes}
              links={@shown_chain.links}
              select={&@to.(node_id: &1)}
              selected={@node_id}
              hidden={@hidden}
              prices={
                @market &&
                  %{outcome: @market.outcome, unit: @market.unit || :percent, days: @market_days}
              }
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
            close={@to.(node_id: nil)}
          />
        </aside>
      </div>

      <TakeWorkbench.chain_impact id="chain-impact" impact={@impact} />

      <div id="chain-bearings" class="chain-bearings">
        <section
          :for={{key, title, read} <- @bearing_reads}
          id={"chain-#{key}"}
          class="chain-section chain-bearing"
          aria-labelledby={"chain-#{key}-title"}
        >
          <h2 id={"chain-#{key}-title"}>{title}</h2>
          <Primitives.notice :if={read.state in [:error, :stale]} tone="error">
            These items couldn’t be loaded. Refresh the page to try again.
          </Primitives.notice>
          <.bearing_items id={"chain-#{key}"} read={read} empty={empty_words(key, @editable?)} />
          <.more :if={next_page(read)} list={key} myself={@myself} />
        </section>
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
          The attached C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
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
            The C&amp;E Chain’s owner hid these. They aren’t counted.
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
      <.page_head title="Cause & Effect Chain" />
      <Primitives.notice :if={@chain.state == :error} tone="error">
        This C&amp;E Chain couldn’t be loaded. Refresh the page to try again.
      </Primitives.notice>
      <Primitives.empty_state :if={@chain.state == :empty} id="chain-gone" title="Not available" />
    </article>
    """
  end

  defp modes, do: @modes

  # What an empty For or Against says: to the chain's owner, how items get
  # there; to everyone else, that none are placed.
  defp empty_words("for", true), do: "Your agent hasn’t kept anything that supports this claim."

  defp empty_words("against", true),
    do: "Your agent hasn’t kept anything that contradicts this claim."

  defp empty_words("for", false), do: "Nothing placed on this C&E Chain supports its claim yet."

  defp empty_words("against", false),
    do: "Nothing placed on this C&E Chain contradicts its claim yet."

  # Where the next page of a list starts, nil after the last or while it loads.
  defp next_page(%Read{value: {_shown, more}}), do: more
  defp next_page(_read), do: nil
  defp views, do: @views

  defp lake_most, do: @lake_most

  # The tied market's price at the end of each dated day, once read.
  defp market_days(%Chain{market: nil}, _closes), do: %{}
  defp market_days(%Chain{}, %Read{value: closes}), do: closes || %{}

  # The tied market's price beside the canvas's dated rows, by day.
  defp price(nil, _closes), do: nil

  defp price(%Market{} = market, closes),
    do: %{
      days: Map.new(closes, fn {day, close} -> {day, close.price} end),
      unit: market.unit || :percent,
      venue: Market.venue_name(market.venue),
      url: market.url
    }

  # The chain on its canvas, with the layers in `list` that are on, the Lake's
  # items beneath them while the Lake is on, and the tied market's `price`.
  defp picture(assigns, list, lake, price) do
    by_id = Map.new(assigns.layer_chains.value || [], &{&1.id, &1})

    layers =
      for layer <- list, layer.kind != :lake do
        case layer do
          %{kind: :reference, node: node} ->
            Map.put(layer, :shape, layer.on? && assigns.opened[node.id])

          %{kind: :attached, attachment: attachment} ->
            Map.put(layer, :chain, by_id[attachment.attached_chain_id])
        end
      end
      |> Enum.reject(&(&1.kind == :attached and &1.chain == nil))

    ChainPicture.picture(assigns.shown_chain,
      hidden: assigns.hidden,
      layers: layers,
      lake: lake,
      price: price,
      closes: assigns.series_closes.value || %{},
      selected: assigns.node_id,
      select: &{:patch, chain_path(assigns, node_id: &1)},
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

  # The Lake's items beneath the canvas while the Lake is on, and whether there
  # were more than it shows.
  defp lake(%{lake: %Read{value: {items, more?}}}, on),
    do: if("lake" in on, do: {items, more?}, else: {nil, false})

  defp lake(_assigns, _on), do: {nil, false}

  # The Layers list in its order, each layer with the colour of its place: the
  # chain nodes' chains, then the attached chains in the order Attached lists
  # them (supporting, disputing, neither, those under Earlier claim, the
  # hidden), then the Lake, quiet, when the chain has dates for it.
  defp layer_list(%{chain: %Read{value: chain}, attached: attached}) do
    {shown, _more} = attached.value || {[], nil}

    references =
      for node <- chain.nodes, node.kind == :chain, node.referenced_chain != nil do
        %{key: node.id, kind: :reference, group: {"inside", "Inside"}, node: node}
      end

    attached =
      for {key, title, attachments} <- attachment_groups(shown),
          attachment <- attachments,
          do: %{
            key: attachment.attached_chain_id,
            kind: :attached,
            group: {key, title},
            attachment: attachment
          }

    lake =
      if ChainPicture.dates(chain),
        do: [%{key: "lake", kind: :lake, group: {"lake", "Input Lake"}, tone: :quiet}],
        else: []

    (references ++ attached)
    |> Enum.uniq_by(& &1.key)
    |> Enum.with_index(&Map.put(&1, :tone, ChainagentWeb.Canvas.tone(&2)))
    |> Kernel.++(lake)
  end

  # The attached chains in the groups Attached lists them in: supporting,
  # disputing and neither, counted beside the claim; then those answering an
  # earlier claim, then the hidden.
  defp attachment_groups(attached) do
    for(
      {key, title, stance} <- @stance_groups,
      do: {key, title, Enum.filter(attached, &(&1.counted and &1.stance == stance))}
    ) ++
      [
        {"earlier", "Earlier claim",
         Enum.filter(attached, &(not &1.hidden and &1.earlier_claim))},
        {"hidden", "Hidden", Enum.filter(attached, & &1.hidden)}
      ]
  end

  # The Layers panel's groups, in the list's order, each layer with its mark and
  # its line.
  defp layer_groups(list) do
    list
    |> Enum.chunk_by(& &1.group)
    |> Enum.map(fn [%{group: {key, title}} | _rest] = layers ->
      %{key: key, title: title, layers: Enum.map(layers, &panel_row/1)}
    end)
  end

  defp panel_row(%{kind: :reference, node: node} = layer) do
    look = ChainPicture.reference_look()

    %{
      key: layer.key,
      title: ChainParts.label(node),
      mark: look.mark,
      line: look.line,
      tone: layer.tone,
      on?: layer.on?
    }
  end

  defp panel_row(%{kind: :attached, attachment: attachment} = layer) do
    look = ChainPicture.stance_look(attachment.stance)
    chain = attachment.attached_chain

    %{
      key: layer.key,
      title: chain.title,
      owner: chain.owner_person,
      mark: look.mark,
      line: look.line,
      tone: layer.tone,
      on?: layer.on?
    }
  end

  defp panel_row(%{kind: :lake} = layer),
    do: %{
      key: layer.key,
      title: "Input Lake items",
      sub: "Of these dates",
      mark: "dot",
      line: :dotted,
      tone: :quiet,
      on?: layer.on?
    }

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
        <div
          id={"#{@id}-said"}
          class="rg-field-errors"
          aria-live="polite"
          phx-hook="MotionRefusal"
          data-refused={@said != nil}
        >
          <p :if={@said}>{@said}</p>
        </div>
      </:actions>
    </ChainParts.tile>
    """
  end

  attr :id, :string, required: true

  attr :read, Read,
    required: true,
    doc: "the list's keeps on screen and where the next page starts"

  attr :empty, :string, required: true, doc: "what the list says while it has none"

  # For's or Against's items, newest kept first: each item's label, title,
  # publisher and when it was kept, and Private on one its owner kept for the
  # chain and has not placed, which only they see.
  defp bearing_items(%{read: %Read{value: {[], _more}}} = assigns) do
    ~H"""
    <p id={"#{@id}-empty"} class="chain-bearing__empty">{@empty}</p>
    """
  end

  defp bearing_items(%{read: %Read{value: {_keeps, _more}}} = assigns) do
    ~H"""
    <ol
      id={"#{@id}-items"}
      class="chain-bearing__items"
    >
      <li
        :for={keep <- elem(@read.value, 0)}
        id={"#{@id}-bearing-#{keep.id}"}
        class="chain-bearing__item"
      >
        <div class="chain-bearing__head">
          <.link navigate={~p"/sources/#{keep.source.id}"} class="chain-bearing__title">
            {keep.source.title}
          </.link>
          <ChainParts.lake_label
            id={"#{@id}-bearing-#{keep.id}-label"}
            source={keep.source}
            states
          />
        </div>
        <p class="chain-bearing__meta">
          <span>{ChainParts.publisher(keep.source)}</span>
          <time datetime={DateTime.to_iso8601(keep.inserted_at)}>
            Kept {ChainParts.date(DateTime.to_date(keep.inserted_at))}
          </time>
          <Primitives.status :if={is_nil(keep.node_id)} id={"#{@id}-bearing-#{keep.id}-private"}>
            <Icons.icon name="lock" />Private
          </Primitives.status>
        </p>
      </li>
    </ol>
    """
  end

  defp bearing_items(assigns), do: ~H""

  attr :list, :string, required: true, doc: "attached, attached-to, for or against"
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
          Revision <Primitives.figure value={Format.int(@node.referenced_revision)} />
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
      <div :if={@node.kind != :series}>
        <dt>Date</dt>
        <dd>{ChainParts.plane_name(@node.event_on)}</dd>
      </div>
      <%= if @node.kind == :series do %>
        <div>
          <dt>Market</dt>
          <dd>
            <.link id="chain-inspector-market" navigate={~p"/markets/#{@node.market_id}"}>
              {@node.market.name} · {@node.market.outcome}
            </.link>
          </dd>
        </div>
        <div>
          <dt>Start</dt>
          <dd>{ChainParts.date(@node.event_on)}</dd>
        </div>
        <div>
          <dt>Rise</dt>
          <dd>{ChainParts.rise(@node.rise)}</dd>
        </div>
        <div>
          <dt>Reading</dt>
          <dd
            id="chain-inspector-reading"
            class="chain-series__reading"
            data-reading={ChainParts.side(@node)}
          >
            <span class="chain-series__side">{ChainParts.reading(@node)}</span>
            <span :if={@node.reading && @node.reading.strength > 0}>
              {@node.reading.strength} of 5
            </span>
          </dd>
        </div>
        <div>
          <dt>Price</dt>
          <dd id="chain-inspector-price">{ChainParts.sentence(@node)}</dd>
        </div>
      <% end %>
      <div>
        <dt>Importance</dt>
        <dd>{@node.importance} of 5</dd>
      </div>
      <div>
        <dt>Added</dt>
        <dd>{ChainParts.date(DateTime.to_date(@node.inserted_at))}</dd>
      </div>
      <div :if={@node.kind == :chain and @node.referenced_chain != nil}>
        <dt>Revision</dt>
        <dd><Primitives.figure value={Format.int(@node.referenced_revision)} /></dd>
      </div>
    </dl>
    <p :if={@node.kind == :chain and @node.referenced_chain != nil} class="chain-inspector__claim">
      <.link navigate={~p"/chains/#{@node.referenced_chain_id}"}>
        {@node.referenced_chain.claim}
      </.link>
    </p>
    <ChainagentWeb.Components.DeskParts.slice_card
      :if={@node.chart_slice}
      slice={@node.chart_slice}
    />
    <ChainParts.sources
      :if={@node.kind == :evidence}
      citations={@node.citations}
      prefix="inspector-"
    />
    <p :if={@node.comment} class="chain-node__comment">{@node.comment}</p>
    <ChainParts.links node={@node} nodes={@nodes} links={@links} hidden={@hidden} />
    """
  end

  # The chain's address as the page stands, with `changes` made: the node open
  # in the inspector, if any, the relations turned off, if any, in the order the
  # page lists them, the layers on, when the reader chose them, and whether the
  # canvas fills the window.
  defp chain_path(assigns, changes) do
    %{chain_id: chain_id, node_id: node_id, hidden: hidden, layers: layers, full?: full?} =
      assigns
      |> Map.take([:chain_id, :node_id, :hidden, :layers, :full?])
      |> Map.merge(Map.new(changes))

    hide = for {name, relation} <- relation_names(), relation in hidden, do: name

    query =
      [node: node_id, hide: Enum.join(hide, ","), full: full? && "1"]
      |> Enum.reject(&(elem(&1, 1) in [nil, "", false]))

    query = if layers, do: query ++ [layers: layers], else: query

    query =
      cond do
        changes[:monitor?] -> [show: "monitor"] ++ query
        assigns.workbench? -> [show: "workbench"] ++ query
        true -> query
      end

    ~p"/chains/#{chain_id}?#{query}"
  end

  defp layers_path(assigns, on), do: chain_path(assigns, layers: Canvas.address(on))

  # The layers on: those the address names, or with none named, the attached
  # chains counted beside the claim.
  defp layers_on(%{layers: nil, attached: attached}) do
    {shown, _more} = attached.value || {[], nil}
    for attachment <- shown, attachment.counted, do: attachment.attached_chain_id
  end

  defp layers_on(%{layers: layers}), do: Canvas.named(layers)

  # Reads the layers not read yet: every attached chain listed, on or off, so a
  # layer turned on or off moves nothing else on the canvas, in one read as the
  # reader, only chains attached to this one, so the address never brings in
  # any other; each chain node's chain at its pinned revision while it is on;
  # and the Lake's items of the chain's dates while the Lake is on. The shell
  # hears each attached chain listed.
  defp layer(%{assigns: %{chain: %Read{value: %Chain{} = chain}}} = socket) do
    on = layers_on(socket.assigns)
    {shown, _more} = socket.assigns.attached.value || {[], nil}
    ids = Enum.map(shown, & &1.attached_chain_id)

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
    |> read_once(:layer_chains, {reader(socket), ids}, fn ->
      read_layers(ids, socket.assigns.actor)
    end)
    |> read_lake("lake" in on && ChainPicture.dates(chain))
    |> ShellLive.hear_layers(ids)
  end

  defp layer(socket), do: socket

  # A read for `owner` unless it is already on screen for them.
  defp read_once(socket, name, owner, fun) do
    if Map.fetch!(socket.assigns, name).owner == owner,
      do: socket,
      else: Read.now(socket, name, owner, fun)
  end

  # The Lake's newest items of the chain's dates, read as the reader, and
  # whether there were more.
  defp read_lake(socket, false), do: socket
  defp read_lake(socket, nil), do: socket

  defp read_lake(socket, {from, to}) do
    read_once(socket, :lake, {reader(socket), from, to}, fn ->
      with {:ok, page} <-
             Research.list_lake_days(from, to,
               page: [limit: @lake_most],
               actor: socket.assigns.actor
             ),
           do: {:ok, {page.results, page.more?}}
    end)
  end

  defp read_layers([], _actor), do: {:ok, []}

  defp read_layers(ids, actor),
    do: Research.list_public_chains_listed(ids, load: @layer_load, actor: actor)

  # Each relation as `?hide=` names it, in the order the page lists them.
  defp relation_names,
    do: for({_label, relation} <- ChainParts.toggles(), do: {Atom.to_string(relation), relation})

  # The relations `?hide=` turns off; any other word in it names none.
  defp hidden(nil), do: []

  defp hidden(hide) do
    names = String.split(hide, ",")
    for {name, relation} <- relation_names(), name in names, do: relation
  end

  defp read(%{assigns: %{chain_id: chain_id, actor: actor}} = socket) do
    socket =
      socket
      |> Read.clear(:layer_chains)
      |> Read.clear(:lake)
      |> Read.clear(:closes)
      |> Read.now(:chain, reader(socket), fn ->
        Research.get_chain_for_display(chain_id, actor: actor, load: @load)
      end)
      |> read_page(:attached, [], nil)
      |> read_page(:attached_to, [], nil)
      |> read_page(:supporting, [], nil)
      |> read_page(:contradicting, [], nil)
      |> assign(:watchlist, load_actor_watchlist(actor))
      |> assign(:said, %{})

    case socket.assigns.chain.value do
      %Chain{} = chain ->
        can_edit? = editable?(actor, chain)

        socket
        |> assign(:editable?, can_edit?)
        |> assign(
          :library,
          if(can_edit?,
            do: NodeLibrary.list_for_actor(actor),
            else: NodeLibrary.list_for_actor(nil)
          )
        )
        |> follow_market(MarketTrail.series(chain))
        |> read_closes(chain.market, ChainPicture.dates(chain))
        |> read_series(chain)
        |> ShellLive.cites(chain)
        |> layer()

      _gone ->
        socket
        |> follow_market(nil)
        |> assign(:editable?, false)
        |> assign(:library, NodeLibrary.list_for_actor(nil))
    end
  end

  defp follow_market(socket, nil) do
    socket
    |> assign(series: nil)
    |> Read.clear(:quotes)
    |> Read.clear(:arrivals)
    |> read_reports()
  end

  defp follow_market(socket, series) do
    previous = socket.assigns.series
    socket = socket |> assign(series: series) |> read_arrivals()

    if connected?(socket) && (!previous || previous.slug != series.slug),
      do: quote_series(socket),
      else: socket
  end

  defp utc_result_time(<<minute::binary-size(16)>>), do: utc_result_time(minute <> ":00")

  defp utc_result_time(value) when is_binary(value) do
    with {:ok, at} <- NaiveDateTime.from_iso8601(value), do: DateTime.from_naive(at, "Etc/UTC")
  end

  defp utc_result_time(_), do: :error

  defp read_reports(socket) do
    chain = socket.assigns.chain.value

    cond do
      chain && chain.visibility == :public && FeaturedReports.topic(chain.id) ->
        socket
        |> Read.now(:reports, chain.id, fn -> FeaturedReports.recent_for(chain) end)
        |> Read.now(:forecasts, {chain.id, chain.claim_revision}, fn ->
          Forecasts.read([chain.id | FeaturedReports.ids()])
        end)

      chain && chain.visibility == :public && chain.mode == :prediction ->
        socket
        |> Read.clear(:reports)
        |> Read.now(:forecasts, {chain.id, chain.claim_revision}, fn ->
          Forecasts.read([chain.id | FeaturedReports.ids()])
        end)

      true ->
        socket |> Read.clear(:reports) |> Read.clear(:forecasts)
    end
  end

  defp read_arrivals(socket) do
    socket = socket |> assign(market_pending?: false) |> read_reports()

    if series = socket.assigns.series do
      Read.now(socket, :arrivals, series.slug, fn -> MarketTrail.arrivals(series) end)
    else
      socket
    end
  end

  defp quote_series(socket) do
    slug = socket.assigns.series.slug
    chain = socket.assigns.chain.value

    result =
      chain && socket.assigns.forecasts.value &&
        Forecasts.result(socket.assigns.forecasts.value, chain)

    closed? = is_nil(chain) or FeaturedReports.closed?(chain) or not is_nil(result)

    unless closed? do
      send_update_after(socket.assigns.myself, [prices_for: slug], 60_000)
    end

    Read.start(socket, :quotes, slug, fn -> MarketTrail.prices(slug) end)
  end

  # The tied market's last price each day over the chain's dates, by day.
  defp read_closes(socket, %Market{} = market, {first, last}) do
    Read.now(socket, :closes, reader(socket), fn ->
      MarketPrice.closes_between(market.id, first, last)
    end)
  end

  defp read_closes(socket, _market, _dates), do: socket

  # Each own Series' market's last price each day from its start day to its
  # line's last, by the Series' id, read after the page connects: its line
  # already stands from its start price to its latest, so nothing moves while
  # it reads, and the line keeps the closes it has until the new ones land.
  defp read_series(socket, %Chain{} = chain) do
    case ChainPicture.spans(chain) do
      [] ->
        socket

      spans ->
        Read.start(socket, :series_closes, reader(socket), fn ->
          MarketPrice.series_closes(spans)
        end)
    end
  end

  # The attachments to the chain (`:attached`), or from it (`:attached_to`), or
  # its keeps for (`:supporting`) or against (`:contradicting`) its claim, on
  # screen, and where the next page starts, nil after the last.
  defp read_page(
         %{assigns: %{chain_id: chain_id, actor: actor}} = socket,
         name,
         shown,
         after_keyset
       ) do
    limit = if name in [:supporting, :contradicting], do: @bearings, else: @page
    page = if after_keyset, do: [limit: limit, after: after_keyset], else: [limit: limit]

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
        [load: [:earlier_claim, :counted, attached_chain: @tile]] ++ opts
      )

  defp list_page(:attached_to, chain_id, opts),
    do: Research.list_attached_to(chain_id, [load: [target_chain: @tile]] ++ opts)

  defp list_page(:supporting, chain_id, opts),
    do: Research.list_bearings(chain_id, :supports, [load: [:source]] ++ opts)

  defp list_page(:contradicting, chain_id, opts),
    do: Research.list_bearings(chain_id, :contradicts, [load: [:source]] ++ opts)

  defp reader(%{assigns: %{chain_id: chain_id, actor: actor}}),
    do: {chain_id, actor && actor.human_account_id}

  defp attachment_change(%{assigns: %{attached: attached, actor: actor}} = socket, id, change) do
    {shown, _more} = attached.value || {[], nil}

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

  # The reader's own attachment, which they may change or detach.
  defp own?(_attachment, nil), do: false

  defp own?(attachment, actor),
    do: attachment.attached_chain.owner_id == actor.human_account_id

  defp editable?(%Human{} = actor, %Chain{} = chain), do: Research.can_edit_chain?(actor, chain)
  defp editable?(_actor, _chain), do: false

  defp build_telemetry_chain(%{nodes: []}, _attached, %{editable?: false}), do: nil

  defp build_telemetry_chain(chain, attached, assigns) do
    TelemetryViews.chain_payload(chain, attached, assigns.node_id, assigns.hidden,
      to_path: &chain_path(assigns, &1),
      editable?: assigns.editable?
    )
  end

  defp with_editable_chain(
         %{
           assigns: %{
             editable?: true,
             actor: %Human{} = actor,
             chain: %Read{value: %Chain{} = chain}
           }
         } =
           _socket,
         fun
       ),
       do: fun.(chain, actor)

  defp with_editable_chain(socket, _fun), do: socket

  defp recon_failure(socket, error) do
    case recon_refusal_code(error) do
      :conflict ->
        socket
        |> read()
        |> assign(:recon_notice, {"error", "The chain changed in another view. Try again."})

      code when is_atom(code) and not is_nil(code) ->
        assign(socket, :recon_notice, {"error", ChainParts.refusal(code) || @unchanged})

      _other ->
        assign(socket, :recon_notice, {"error", @unchanged})
    end
  end

  defp recon_refusal_code(errors) do
    errors
    |> List.wrap()
    |> Enum.find_value(fn
      %Conflict{} -> :conflict
      %Refused{code: code} -> code
      %{errors: inner} -> recon_refusal_code(inner)
      _other -> nil
    end)
  end

  defp parse_iso_date(raw) when is_binary(raw) do
    case Date.from_iso8601(String.trim(raw)) do
      {:ok, date} -> date
      _invalid -> nil
    end
  end

  defp parse_iso_date(_other), do: nil

  defp parse_importance(raw) when is_integer(raw) and raw in 1..5, do: raw

  defp parse_importance(raw) when is_binary(raw) do
    case Integer.parse(String.trim(raw)) do
      {n, ""} when n in 1..5 -> n
      _other -> 3
    end
  end

  defp parse_importance(_other), do: 3

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(raw) do
    trimmed = raw |> to_string() |> String.trim()
    if trimmed == "", do: nil, else: trimmed
  end

  # What a chain node opens on: the chain it refers to as its revision pinned
  # here recorded it, read as the reader, with each source it cites, and each
  # Series with its market and its reading as it stood when the revision was made.
  defp open_reference(%{assigns: %{chain: %Read{value: chain}, actor: actor}}, node_id) do
    with %Chain{} <- chain,
         %{kind: :chain, referenced_chain: %Chain{}} = node <-
           Enum.find(chain.nodes, &(&1.id == node_id)),
         {:ok, %Revision{snapshot: snapshot, inserted_at: at}} <-
           Research.get_revision(node.referenced_chain_id, node.referenced_revision, actor: actor),
         {:ok, sources} <-
           Research.list_sources(ChainParts.cited_sources(snapshot), actor: actor),
         shape = ChainParts.from_revision(snapshot, sources),
         series = for({_id, %{kind: :series} = one} <- shape.nodes, do: one),
         {:ok, markets} <- markets(series, actor) do
      readings = Series.readings(series, at)

      nodes =
        Map.new(shape.nodes, fn {id, node} ->
          {id, Map.merge(node, %{reading: readings[id], market: markets[node.market_id]})}
        end)

      {:ok, %{shape | nodes: nodes}}
    else
      _unavailable -> :unavailable
    end
  end

  # The markets `series` follow, by id.
  defp markets(series, actor) do
    series
    |> Enum.map(& &1.market_id)
    |> Enum.uniq()
    |> Enum.reduce_while({:ok, %{}}, fn id, {:ok, markets} ->
      case Research.get_market(id, actor: actor) do
        {:ok, %Market{} = market} -> {:cont, {:ok, Map.put(markets, id, market)}}
        _unavailable -> {:halt, :unavailable}
      end
    end)
  end
end
