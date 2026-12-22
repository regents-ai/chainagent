defmodule ChainagentWeb.PulseLive do
  @moduledoc "Public starting point for questions and the evidence arriving around them."
  use ChainagentWeb, :live_component

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.{DailyBrief, FeaturedReports, Forecasts}

  alias ChainagentWeb.Components.{
    ChainParts,
    GraphViews,
    MarketTrail,
    ResearchDesk,
    SemanticChain
  }

  alias ChainagentWeb.{Format, Read}
  alias Phoenix.LiveView.JS
  alias Regent.Icons

  # Editorial order, independent of new publications. Only public reads may
  # supply a slide. A local installation can use its own published questions.
  @preview [
    :links,
    :source_count,
    :supporting_count,
    :disputing_count,
    nodes: [:reading, :referenced_chain, :market, citations: :source]
  ]

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         query: "",
         questions: %Read{},
         takes: %Read{},
         wire: %Read{},
         paused?: false,
         filters: %{}
       )}

  @impl true
  def update(%{refresh: true}, %{assigns: %{paused?: true}} = socket), do: {:ok, socket}

  def update(%{id: id}, socket), do: {:ok, refresh(assign(socket, id: id))}

  defp refresh(socket) do
    socket
    |> Read.now(:wire, :public, fn -> DailyBrief.ranked([]) end)
    |> Read.now(:questions, :public, &public_chains/0)
    |> Read.now(:takes, :public, fn ->
      Autotake.list_published_takes(%{limit: 12}, actor: nil)
    end)
  end

  def featured_path(show \\ nil) do
    with {:ok, questions} <- public_chains(),
         slides = lineup(questions),
         first when not is_nil(first) <-
           Enum.find(slides, &(not &1.closed?)) || List.first(slides) do
      if show == "monitor",
        do: ~p"/chains/#{first.id}?show=monitor",
        else: ~p"/chains/#{first.id}"
    else
      _ -> ~p"/"
    end
  end

  defp lineup(questions) do
    candidates = Enum.reject(questions, &(&1.graph.points == []))
    by_id = Map.new(candidates, &{&1.id, &1})
    featured = for id <- FeaturedReports.ids(), item = by_id[id], do: item
    {featured_closed, featured_open} = Enum.split_with(featured, & &1.closed?)
    featured_ids = MapSet.new(FeaturedReports.ids())

    extra_open =
      candidates
      |> Enum.reject(&(MapSet.member?(featured_ids, &1.id) or &1.closed?))
      |> Enum.sort_by(&{&1.mode == :prediction, &1.sources}, :desc)

    active = Enum.take(featured_open ++ extra_open, 5)
    pick_slides(active, featured_closed, candidates) |> Enum.uniq_by(& &1.id)
  end

  defp pick_slides([], [], candidates), do: Enum.take(candidates, 5)

  defp pick_slides([_, _, _, _, _] = active, [first_closed | _], _candidates),
    do: Enum.take(active, 4) ++ [first_closed]

  defp pick_slides(active, featured_closed, _candidates) do
    remaining = max(5 - length(active), 0)
    active ++ Enum.take(featured_closed, remaining)
  end

  defp older_features(recent) do
    case FeaturedReports.ids() -- Enum.map(recent, & &1.id) do
      [] -> {:ok, []}
      ids -> Research.list_public_chains_listed(ids, actor: nil, load: @preview)
    end
  end

  defp public_chains do
    with {:ok, page} <- Research.list_public_chains(actor: nil, page: [limit: 12], load: @preview),
         {:ok, older} <- older_features(page.results) do
      all_chains = page.results ++ older
      forecast_ids = Enum.uniq(FeaturedReports.ids() ++ Enum.map(all_chains, & &1.id))
      forecasts = read_forecasts(forecast_ids)
      by_topic = read_featured_reports()
      today = Date.utc_today()

      {:ok, Enum.map(all_chains, &build_chain_item(&1, forecasts, by_topic, today))}
    end
  end

  defp read_forecasts(ids) do
    case Forecasts.read(ids) do
      {:ok, data} -> data
      _ -> nil
    end
  end

  defp read_featured_reports do
    case FeaturedReports.recent() do
      {:ok, reports} -> reports
      {:error, _} -> %{}
    end
  end

  defp build_chain_item(chain, forecasts, by_topic, today) do
    result = forecasts && Forecasts.result(forecasts, chain)
    reports = FeaturedReports.for_chain(chain, by_topic, result)
    stream = if FeaturedReports.topic(chain.id), do: MarketTrail.latest_stream(chain)
    status = FeaturedReports.status(chain, result, today)

    %{
      id: chain.id,
      title: chain.claim,
      mode: chain.mode,
      status: status,
      closed?: status != :open,
      outcome: result && result.outcome,
      deadline: FeaturedReports.deadline_label(chain, result, today),
      graph: SemanticChain.graph(chain, [], reports, forecasts, stream),
      summary: chain.title,
      description: chain.description,
      sources: chain.source_count + length(reports),
      at: ResearchDesk.stamp(chain_updated_at(chain, reports, result)),
      support: chain.supporting_count,
      dispute: chain.disputing_count
    }
  end

  defp chain_updated_at(_chain, _reports, %{known_at: %DateTime{} = at}), do: at

  defp chain_updated_at(chain, [], _result), do: chain.updated_at

  defp chain_updated_at(chain, reports, _result) do
    Enum.max(
      [chain.updated_at | Enum.map(reports, &(&1.published_at || &1.inserted_at))],
      DateTime
    )
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, query: String.slice(q, 0, 300))}

  def handle_event("clear", _, socket), do: {:noreply, assign(socket, query: "", filters: %{})}

  def handle_event("pause", _, %{assigns: %{paused?: true}} = socket),
    do: {:noreply, socket |> assign(paused?: false) |> refresh()}

  def handle_event("pause", _, socket), do: {:noreply, assign(socket, paused?: true)}

  def handle_event("filter", %{"lane" => lane, "q" => q}, socket)
      when lane in ["markets", "news"],
      do:
        {:noreply,
         assign(socket, filters: Map.put(socket.assigns.filters, lane, String.slice(q, 0, 100)))}

  defp tally(chain), do: Format.count(chain.sources, "source", "sources")

  defp stats(item) do
    case item.deadline do
      nil -> "#{tally(item)} across the chain · #{item.at}"
      label when item.closed? -> "#{tally(item)} across the chain · #{label}"
      label -> "#{tally(item)} across the chain · #{label} · #{item.at}"
    end
  end

  defp sequence_status(%{status: :resolved, outcome: outcome}) when outcome in [:yes, :no, :void],
    do: "Resolved #{String.capitalize(to_string(outcome))}"

  defp sequence_status(%{status: :awaiting_result}), do: "Closed"
  defp sequence_status(_), do: nil

  defp take_closed?(take, today) do
    take.forecast_outcome in [:confirmed, :falsified] or
      (not is_nil(take.forecast_date) and Date.before?(take.forecast_date, today))
  end

  defp take_status_label(%{forecast_outcome: :confirmed}, _today), do: "Confirmed"
  defp take_status_label(%{forecast_outcome: :falsified}, _today), do: "Falsified"

  defp take_status_label(%{forecast_date: %Date{} = d}, today) do
    if Date.before?(d, today), do: "Past target #{d}", else: "Target #{d}"
  end

  defp take_status_label(_, _today), do: "Open"

  defp question(assigns) do
    # Keep the exact wording of the published question, including its threshold.
    assigns =
      assign(
        assigns,
        :parts,
        Regex.split(~r/\$[\d,.]+(?: million)?|unchanged|OpenAI/, assigns.text,
          include_captures: true,
          parts: 2
        )
      )

    ~H"""
    <%= case @parts do %>
      <% [before, metric, rest] -> %>
        {before}<em>{metric}</em>{rest}
      <% _ -> %>
        {@text}
    <% end %>
    """
  end

  @impl true
  def render(assigns) do
    public = assigns.questions.value || []
    slides = lineup(public)
    q = String.trim(assigns.query)
    words = ResearchDesk.terms(q)

    today = Date.utc_today()

    questions =
      Enum.filter(public, &ResearchDesk.matches?(words, [&1.title, &1.summary, &1.description]))

    {closed_questions, open_questions} = Enum.split_with(questions, & &1.closed?)

    takes =
      Enum.filter(
        assigns.takes.value || [],
        &ResearchDesk.matches?(words, [&1.title, &1.description])
      )

    {closed_takes, open_takes} = Enum.split_with(takes, &take_closed?(&1, today))

    lanes =
      for {key, label, market?} <- [
            {"news", "News & research", false},
            {"markets", "Market moves", true}
          ] do
        query = Map.get(assigns.filters, key, "")
        local = ResearchDesk.terms(String.trim(query))

        sources =
          for event <- assigns.wire.value || [],
              s = event.source,
              SemanticChain.market_source?(s) == market?,
              fields = [s.title, s.summary, s.publisher],
              ResearchDesk.matches?(words, fields),
              ResearchDesk.matches?(local, fields),
              do: s

        %{
          key: key,
          label: label,
          query: query,
          sources: Enum.sort_by(sources, &(&1.published_at || &1.inserted_at), {:desc, DateTime})
        }
      end

    assigns =
      assign(assigns,
        q: q,
        today: today,
        slides: slides,
        featured: List.first(slides),
        matches: questions,
        open_matches: open_questions,
        closed_matches: closed_questions,
        shots: takes,
        open_shots: open_takes,
        closed_shots: closed_takes,
        lanes: lanes
      )

    ~H"""
    <article class="rd rd-pulse" id={@id}>
      <header
        :if={@q == "" && @featured}
        id="pulse-hero-map"
        class="pulse-lead"
        aria-label="Featured questions"
        aria-roledescription="carousel"
        role="region"
        phx-hook="PulseHero"
        phx-mounted={
          JS.ignore_attributes([
            "data-empty",
            "data-graph",
            "data-tree",
            "data-graph-ready",
            "data-ink",
            "data-map-data",
            "data-route"
          ])
        }
        data-hero={@featured.id}
        data-preview
        data-mini
        data-feed-paused={to_string(@paused?)}
      >
        <canvas id="pulse-light" phx-update="ignore" data-graph-canvas aria-hidden="true"></canvas>
        <div class="pulse-mast">
          <button
            :if={length(@slides) > 1}
            type="button"
            data-turn="-1"
            aria-label="Previous question"
          >
            <Icons.icon name="arrow-right" />
          </button>
          <div class="pulse-question">
            <h1 aria-live="off" aria-atomic="true">
              <span
                :for={item <- @matches}
                data-question={item.id}
                data-stats={stats(item)}
                data-extra={item not in @slides}
                aria-hidden={to_string(item.id != @featured.id)}
              ><.question text={item.title} /></span>
            </h1>
            <p data-stats-label>{stats(@featured)}</p>
          </div>
          <button :if={length(@slides) > 1} type="button" data-turn="1" aria-label="Next question">
            <Icons.icon name="arrow-right" />
          </button>
        </div>
        <div class="pulse-map" id="pulse-graph" phx-update="ignore">
          <div class="pulse-groups" role="group" aria-label="Show evidence by type">
            <button
              :for={{key, label} <- [report: "Reports", context: "Background", market: "Market data"]}
              type="button"
              data-group={key}
              aria-pressed={to_string(key == :report)}
            >
              {label} <span>{Enum.count(@featured.graph.points, &(&1.group == key))}</span>
            </button>
          </div>
          <GraphViews.stage
            id="pulse-hero"
            points={
              Enum.filter(@featured.graph.points, &(&1.group == :report and &1[:featured] != false))
            }
            canvas={false}
            inspectable
          />
          <div class="pulse-wait" data-no-reports hidden>
            <h2>No reported events yet</h2>
            <p>Use the filters above to inspect the available evidence.</p>
          </div>
          <GraphViews.tree_tools />
          <GraphViews.source_dialog id="pulse-source-dialog" />
          <div class="pulse-readout">
            <GraphViews.controls />
            <div class="graph-caption">
              <button type="button" data-move="-1" aria-label="Previous entry"><Icons.icon name="chevron-left" /></button>
              <button type="button" data-move="1" aria-label="Next entry"><Icons.icon name="chevron-right" /></button>
              <button type="button" data-selection aria-haspopup="dialog"></button>
            </div>
            <a data-explore class="rd-action rd-main" href={~p"/chains/#{@featured.id}"}>Explore chain
            <Icons.icon name="arrow-right" /></a>
          </div>
        </div>
        <nav :if={length(@slides) > 1} aria-label="Choose a question" class="pulse-sequence">
          <button
            :for={{item, index} <- Enum.with_index(@slides, 1)}
            type="button"
            aria-label={"Show question #{index} - #{item.title}"}
            aria-current={to_string(item.id == @featured.id)}
            data-story={item.id}
            data-closed={to_string(item.closed?)}
            title={item.title}
          >
            <span>0{index}</span><strong>{item.summary |> String.split(" · ") |> hd()}</strong>
            <em :if={badge = sequence_status(item)} class="pulse-seq-state">{badge}</em>
            <i aria-hidden="true"></i>
          </button>
          <button data-autoplay type="button" aria-label="Pause carousel" title="Pause carousel">
            <Icons.icon name="pause" /><Icons.icon name="play" />
          </button>
        </nav>
      </header>
      <div class="pulse-bar">
        <h2>Pulse</h2>
        <form
          id="pulse-search"
          class="rd-search"
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
        >
          <Icons.icon name="search" />
          <input
            id="pulse-question"
            name="q"
            value={@query}
            type="search"
            aria-label="Ask a question or search"
            maxlength="300"
            placeholder="Search all columns or ask a question"
            phx-debounce="160"
            autocomplete="off"
          />
          <button :if={@q == ""} type="submit" aria-label="Search Pulse">↵</button>
          <button
            :if={@q != ""}
            type="button"
            phx-click="clear"
            phx-target={@myself}
            aria-label="Clear search"
          >×</button>
        </form>
        <button
          type="button"
          class="pulse-pause"
          phx-click="pause"
          phx-target={@myself}
          aria-pressed={to_string(@paused?)}
        >
          {if @paused?, do: "▶ Resume", else: "Ⅱ Pause"}
        </button>
        <nav class="pulse-shortcuts" aria-label="Pulse shortcuts">
          <a href="/app/chains">New chain</a>
          <a href="/watching">Morning briefing</a>
          <a href="/feed?tab=deck">Signal Deck ↗</a>
        </nav>
      </div>
      <section :if={@q != ""} class="rd-feature rd-ask">
        <small>Research question</small>
        <h2>{@q}</h2>
        <div class="rd-actions">
          <ResearchDesk.copy id="pulse-brief" text={ResearchDesk.brief(@q)}>
            Copy agent brief
          </ResearchDesk.copy>
          <a class="rd-action" href={~p"/app/chains?#{[question: @q]}"}>Build chain ↗</a>
          <a class="rd-action" href={~p"/watching?#{[question: @q]}"}>Watch this →</a>
        </div>
      </section>
      <p :if={Enum.any?([@questions, @takes, @wire], &(&1.state in [:stale, :error]))} role="status">
        Some research could not be refreshed.
      </p>
      <nav class="pulse-rails" aria-label="Jump to a column">
        <a href="#pulse-questions">Questions</a>
        <a href="#pulse-news">Research</a>
        <a href="#pulse-markets">Markets</a>
      </nav>
      <div class="pulse-columns">
        <section id="pulse-questions" class="pulse-lane" aria-label="Questions">
          <header>
            <h3>Open questions</h3><a href="/board">All Takes ↗</a>
          </header>
          <div class="pulse-items" tabindex="0" aria-label="Browse questions">
            <p
              :if={
                @matches == [] && @shots == [] && @questions.state == :ready && @takes.state == :ready
              }
              class="rd-empty"
            >
              {if @q == "",
                do: "No public questions yet. Start a new chain.",
                else: "No matching questions. Start a chain or copy the brief above."}
            </p>
            <div
              :for={item <- @open_matches}
              id={"choice-" <> item.id}
              class="pulse-choice"
              aria-current={to_string(@featured != nil and @featured.id == item.id)}
            >
              <button
                :if={@q == "" and item.graph.points != []}
                type="button"
                data-preview-question={item.id}
                title="Preview graph"
                aria-label={"Preview " <> item.title}
                aria-pressed={to_string(@featured != nil and @featured.id == item.id)}
              >
                <ResearchDesk.mini id={"pulse-mini-" <> item.id} graph={item.graph} />
              </button>
              <a href={~p"/chains/#{item.id}"}>
                <small>{Format.count(item.sources, "source", "sources")} · {Format.count(
                  Enum.count(item.graph.points, &(&1.group == :report)),
                  "report",
                  "reports"
                )}{if item.deadline, do: " · " <> item.deadline}</small>
                <span>{item.title} ↗</span>
                <small :if={item.support + item.dispute > 0}>+ {item.support} supporting · − {item.dispute} disputing</small>
              </a>
            </div>
            <a :for={take <- @open_shots} class="rd-entry" href={~p"/takes/#{take.id}"}>
              <small>Published Take · {take.category} · {take_status_label(take, @today)}</small>
              <h3>{take.title} ↗</h3>
              <p>{take.forecast_value || take.description}</p>
            </a>
            <div
              :if={@closed_matches != [] or @closed_shots != []}
              id="pulse-closed-questions"
              class="pulse-closed"
            >
              <div class="pulse-closed__head">
                <h4>Closed &amp; resolved</h4>
                <small>{length(@closed_matches) + length(@closed_shots)}</small>
              </div>
              <div
                :for={item <- @closed_matches}
                id={"choice-" <> item.id}
                class="pulse-choice pulse-choice--closed"
                aria-current={to_string(@featured != nil and @featured.id == item.id)}
              >
                <button
                  :if={@q == "" and item.graph.points != []}
                  type="button"
                  data-preview-question={item.id}
                  title="Inspect closed scorecard"
                  aria-label={"Preview " <> item.title}
                  aria-pressed={to_string(@featured != nil and @featured.id == item.id)}
                >
                  <ResearchDesk.mini id={"pulse-mini-" <> item.id} graph={item.graph} />
                </button>
                <a href={~p"/chains/#{item.id}"}>
                  <small
                    class="pulse-closed__status"
                    data-outcome={item.outcome && to_string(item.outcome)}
                  >
                    {item.deadline || "Closed"}
                  </small>
                  <span>{item.title} ↗</span>
                  <small>{Format.count(item.sources, "source", "sources")} · View source scorecard</small>
                </a>
              </div>
              <a
                :for={take <- @closed_shots}
                class="rd-entry rd-entry--closed"
                href={~p"/takes/#{take.id}"}
              >
                <small>Take · {take.category} · {take_status_label(take, @today)}</small>
                <h3>{take.title} ↗</h3>
                <p>{take.forecast_resolved_value || take.forecast_value || take.description}</p>
              </a>
            </div>
          </div>
        </section>
        <section
          :for={lane <- @lanes}
          id={"pulse-" <> lane.key}
          class="pulse-lane"
          aria-label={lane.label}
        >
          <header>
            <h3>{lane.label}</h3><small>{length(lane.sources)}</small>
            <form
              id={"filter-" <> lane.key}
              phx-change="filter"
              phx-submit="filter"
              phx-target={@myself}
            >
              <input type="hidden" name="lane" value={lane.key} />
              <input
                type="search"
                maxlength="100"
                phx-debounce="140"
                name="q"
                value={lane.query}
                placeholder="Filter…"
                aria-label={"Filter " <> lane.label}
              />
            </form>
          </header>
          <div class="pulse-items" tabindex="0" aria-label={"Browse " <> lane.label}>
            <p :if={lane.sources == [] && @wire.state == :ready} class="rd-empty">
              No matching signals. <a href="/lake">Open the Lake ↗</a>
            </p>
            <a
              :for={s <- lane.sources}
              id={"wire-" <> s.id}
              class="rd-source"
              href={~p"/sources/#{s.id}"}
            >
              <small>{s.publisher || "Source"} · {ResearchDesk.stamp(s.published_at || s.inserted_at)}</small>
              <span>{s.title || s.url} ↗</span>
              <small :if={s.label} data-label={s.label}>Jev · {elem(ChainParts.label_mark(s.label), 0)} / {ChainParts.label_reason(
                s.label_reason
              )}</small>
            </a>
          </div>
        </section>
      </div>
      <nav class="rd-footline" aria-label="Research tools">
        <a href="/feed?tab=deck">Signal Deck</a><a href="/inventory">Data Inventory</a>
        <a href="/?show=workbench">Workbench</a><a href="/buzz">Buzz</a><a
          href="/docs/mcp"
          class="rd-end"
        >Connect an agent ↗</a>
      </nav>
    </article>
    """
  end
end
