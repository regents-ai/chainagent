defmodule ChainagentWeb.PulseLive do
  @moduledoc "Public starting point for questions and the evidence arriving around them."
  use ChainagentWeb, :live_component

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.DailyBrief
  alias ChainagentWeb.Components.{ChainParts, GraphViews, MonitorDemo, ResearchDesk}
  alias ChainagentWeb.{Format, Read}
  alias Regent.Icons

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
         focus: nil,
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

  def featured_path do
    case public_chains() do
      {:ok, questions} -> ~p"/chains/#{featured(questions).id}"
      _ -> ~p"/chains/demo"
    end
  end

  defp featured(questions) do
    Enum.find(questions, &(Enum.count_until(&1.graph.points, 5) == 5)) || List.first(questions) ||
      demo()
  end

  defp public_chains do
    with {:ok, page} <-
           Research.list_public_chains(
             actor: nil,
             page: [limit: 12],
             load: [:links, :source_count, :supporting_count, :disputing_count, nodes: :citations]
           ) do
      {:ok,
       Enum.map(page.results, fn chain ->
         %{
           id: chain.id,
           title: chain.claim,
           graph: ResearchDesk.preview(chain),
           summary: chain.title,
           description: chain.description,
           sources: chain.source_count,
           at: ResearchDesk.stamp(chain.updated_at),
           support: chain.supporting_count,
           dispute: chain.disputing_count
         }
       end)}
    end
  end

  defp demo do
    graph = MonitorDemo.story()

    %{
      id: "demo",
      title: MonitorDemo.title(),
      graph: graph,
      summary: "Meridian upgrade",
      description: nil,
      at: "Simulated replay",
      sources: length(graph.points),
      support: Enum.count(graph.points, &(&1.tone == "support")),
      dispute: Enum.count(graph.points, &(&1.tone == "dispute"))
    }
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, query: String.slice(q, 0, 300))}

  def handle_event("clear", _, socket), do: {:noreply, assign(socket, query: "", filters: %{})}

  def handle_event("focus", %{"chain" => id}, socket),
    do: {:noreply, assign(socket, focus: id)}

  def handle_event("pause", _, %{assigns: %{paused?: true}} = socket),
    do: {:noreply, socket |> assign(paused?: false) |> refresh()}

  def handle_event("pause", _, socket), do: {:noreply, assign(socket, paused?: true)}

  def handle_event("filter", %{"lane" => lane, "q" => q}, socket)
      when lane in ["markets", "news"],
      do:
        {:noreply,
         assign(socket, filters: Map.put(socket.assigns.filters, lane, String.slice(q, 0, 100)))}

  defp tally(%{id: "demo"}), do: "Three agents"
  defp tally(chain), do: Format.count(chain.sources, "source", "sources")

  @impl true
  def render(assigns) do
    public = assigns.questions.value || []
    all = public ++ [demo()]
    featured = Enum.find(all, &(&1.id == assigns.focus)) || featured(public)
    q = String.trim(assigns.query)
    words = ResearchDesk.terms(q)

    questions =
      Enum.filter(all, &ResearchDesk.matches?(words, [&1.title, &1.summary, &1.description]))

    takes =
      Enum.filter(
        assigns.takes.value || [],
        &ResearchDesk.matches?(words, [&1.title, &1.description])
      )

    lanes =
      for {key, label, market?} <- [
            {"news", "News & research", false},
            {"markets", "Market moves", true}
          ] do
        query = Map.get(assigns.filters, key, "")
        local = ResearchDesk.terms(String.trim(query))

        sources =
          for event <- assigns.wire.value || [],
              event.market_mover? == market?,
              s = event.source,
              fields = [s.title, s.summary, s.publisher],
              ResearchDesk.matches?(words, fields),
              ResearchDesk.matches?(local, fields),
              do: s

        %{
          key: key,
          label: label,
          query: query,
          sources: Enum.sort_by(sources, & &1.inserted_at, {:desc, DateTime})
        }
      end

    assigns =
      assign(assigns, q: q, featured: featured, matches: questions, shots: takes, lanes: lanes)

    ~H"""
    <article class="rd rd-pulse" id={@id}>
      <header :if={@q == ""} class="pulse-lead">
        <div class="pulse-question">
          <small><span class="rd-beacon"></span> {if @featured.id == "demo",
            do: "Fictional demo",
            else: "Public chain"} / {@featured.summary}</small>
          <h1>{@featured.title}</h1>
          <p>
            {Format.count(length(@featured.graph.points), "event", "events")} · {tally(@featured)} · {@featured.at}
          </p>
          <div class="rd-actions">
            <a class="rd-action rd-main" href={~p"/chains/#{@featured.id}"}>Explore chain →</a>
            <a class="rd-action" href="/app/chains">New chain</a>
            <a class="pulse-brief" href="/watching">Morning briefing ↗</a>
          </div>
        </div>
        <GraphViews.preview
          id="pulse-hero-map"
          graph={@featured.graph}
          route={~p"/chains/#{@featured.id}"}
        />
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
        <a href="/feed?tab=deck">Open Signal Deck ↗</a>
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
              No matching questions. Start a chain or copy the brief above.
            </p>
            <div
              :for={item <- @matches}
              id={"choice-" <> item.id}
              class="pulse-choice"
              aria-current={to_string(@featured.id == item.id)}
            >
              <button
                :if={@q == ""}
                type="button"
                phx-click="focus"
                phx-target={@myself}
                phx-value-chain={item.id}
                title="Preview graph"
                aria-label={"Preview " <> item.title}
                aria-pressed={to_string(@featured.id == item.id)}
              >
                <ResearchDesk.mini id={"pulse-mini-" <> item.id} graph={item.graph} />
              </button>
              <a href={~p"/chains/#{item.id}"}>
                <small>{if item.id == "demo",
                  do: "Demo",
                  else: Format.count(item.sources, "source", "sources")} · {Format.count(
                  length(item.graph.points),
                  "event",
                  "events"
                )}</small>
                <span>{item.title} ↗</span>
                <small :if={item.support + item.dispute > 0}>+ {item.support} supporting · − {item.dispute} disputing</small>
              </a>
            </div>
            <a :for={take <- @shots} class="rd-entry" href={~p"/takes/#{take.id}"}>
              <small>Published Take · {take.category}</small><h3>{take.title} ↗</h3>
              <p>{take.forecast_value || take.description}</p>
            </a>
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
              <small>{s.publisher || "Source"} · {ResearchDesk.stamp(s.inserted_at)}</small>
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
