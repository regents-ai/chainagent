defmodule ChainagentWeb.PulseLive do
  @moduledoc "Public starting point for questions and the evidence arriving around them."
  use ChainagentWeb, :live_component

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.DailyBrief
  alias ChainagentWeb.Components.{MonitorDemo, ResearchDesk}
  alias ChainagentWeb.Read
  alias Regent.Icons

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, query: "", questions: %Read{}, takes: %Read{}, more?: false)}

  @impl true
  def update(%{id: id}, socket) do
    {:ok,
     socket
     |> assign(id: id, signals: DailyBrief.list(limit: 50).events)
     |> Read.now(:questions, :public, &public_chains/0)
     |> Read.now(:takes, :public, fn ->
       Autotake.list_published_takes(%{limit: 12}, actor: nil)
     end)}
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
             load: [:nodes, :links, :source_count, :supporting_count, :disputing_count]
           ) do
      {:ok,
       Enum.map(page.results, fn chain ->
         %{
           id: chain.id,
           title: chain.claim,
           graph: ResearchDesk.preview(chain),
           summary: chain.description || chain.title,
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
      summary: "Both clients passed. Operator approval reached 87%, clearing the 80% threshold.",
      at: "Simulated replay",
      sources: length(graph.points),
      support: Enum.count(graph.points, &(&1.tone == "support")),
      dispute: Enum.count(graph.points, &(&1.tone == "dispute"))
    }
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket),
    do: {:noreply, assign(socket, query: String.slice(q, 0, 300), more?: false)}

  def handle_event("clear", _, socket), do: {:noreply, assign(socket, query: "", more?: false)}

  def handle_event("more", _, socket),
    do: {:noreply, assign(socket, :more?, !socket.assigns.more?)}

  @impl true
  def render(assigns) do
    all = (assigns.questions.value || []) ++ [demo()]
    q = String.trim(assigns.query)
    words = ResearchDesk.terms(q)
    questions = Enum.filter(all, &ResearchDesk.matches?(words, [&1.title, &1.summary]))

    takes =
      Enum.filter(
        assigns.takes.value || [],
        &ResearchDesk.matches?(words, [&1.title, &1.description])
      )

    signals =
      for %{source: s} <- assigns.signals,
          ResearchDesk.matches?(words, [s.title, s.summary, s.publisher]),
          do: s

    assigns =
      assign(assigns,
        q: q,
        featured: featured(assigns.questions.value || []),
        matches: questions,
        shots: takes,
        wire: signals,
        shown: if(assigns.more?, do: signals, else: Enum.take(signals, 6))
      )

    ~H"""
    <article class="rd rd-pulse" id={@id}>
      <header class="rd-hero">
        <div class="rd-intro">
          <div class="rd-crumb">
            <span class="rd-beacon"></span>
            Pulse <span>/</span> {Calendar.strftime(Date.utc_today(), "%d %b %Y")}
          </div>
          <h1>What would <br />change your <em>mind?</em></h1>
          <p class="rd-sub">
            Trace a question back to its evidence. Give your agent the next thing to investigate.
          </p>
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
              placeholder="Ask a question or search…"
              phx-debounce="160"
              autocomplete="off"
            />
            <button type="submit" aria-label="Search Pulse">→</button>
          </form>
          <div class="rd-actions">
            <a :if={@q == ""} class="rd-link" href="/app/chains">New chain ↗</a>
            <a :if={@q == ""} href="/watching">Give your agent a question →</a>
            <button :if={@q != ""} type="button" phx-click="clear" phx-target={@myself}>Clear search</button>
          </div>
        </div>
        <a :if={@q == ""} class="rd-feature" href={~p"/chains/#{@featured.id}"}>
          <div class="rd-crumb">
            <span class="rd-gold">{if @featured.id == "demo",
              do: "Interactive demo",
              else: "Featured chain"}</span><span class="rd-end">{@featured.at}</span>
          </div>
          <h2>{@featured.title}</h2>
          <ResearchDesk.mini id="pulse-hero-map" graph={@featured.graph} />
          <p>{@featured.summary}</p>
          <div class="rd-footline">
            <small>{if @featured.id == "demo",
              do: ChainagentWeb.Format.count(@featured.sources, "event", "events"),
              else: ChainagentWeb.Format.count(@featured.sources, "source", "sources")}</small><span class="rd-end">Explore chain →</span>
          </div>
        </a>
        <section :if={@q != ""} class="rd-feature rd-ask">
          <small>Research question</small>
          <h2>{@q}</h2>
          <p>
            Ask your agent for an answer, independent sources, the strongest counterargument and what could change the result.
          </p>
          <div class="rd-actions">
            <ResearchDesk.copy id="pulse-brief" text={ResearchDesk.brief(@q)}>
              Copy agent brief
            </ResearchDesk.copy>
            <a class="rd-action" href={~p"/app/chains?#{[question: @q]}"}>Build chain ↗</a>
            <a class="rd-action" href={~p"/watching?#{[question: @q]}"}>Watch this →</a>
          </div>
          <small>Paste the brief into your agent. Public reads need no account.</small>
        </section>
      </header>
      <div class="rd-columns">
        <section class="rd-section">
          <div class="rd-between">
            <h2>{if @q == "", do: "Open questions", else: "Matching questions"}</h2><a href="/board">All Takes ↗</a>
          </div>
          <p
            :if={@questions.state in [:stale, :error] || @takes.state in [:stale, :error]}
            role="status"
          >
            Some public research is unavailable.
          </p>
          <p :if={@matches == [] && @shots == []} class="rd-empty">
            No match in recent questions. Start a chain or copy the brief above.
          </p>
          <a :for={item <- @matches} class="rd-question" href={~p"/chains/#{item.id}"}>
            <div>
              <small>{if item.id == "demo", do: "Demo chain", else: "Public chain"} · {ChainagentWeb.Format.count(
                length(item.graph.points),
                "event",
                "events"
              )}</small>
              <h3>{item.title}</h3>
              <div :if={item.support + item.dispute > 0} class="rd-tally">
                <span class="rd-up">+ {item.support} supporting</span>
                <span class="rd-down">− {item.dispute} disputing</span>
                <span :if={item.id != "demo"}>attached chains</span>
              </div>
              <small :if={item.support + item.dispute == 0}>{ChainagentWeb.Format.count(
                item.sources,
                "source",
                "sources"
              )} · {item.at}</small>
            </div>
            <ResearchDesk.mini id={"pulse-mini-" <> item.id} graph={item.graph} />
          </a>
          <a :for={take <- @shots} class="rd-entry" href={~p"/takes/#{take.id}"}>
            <small>Published Take · {take.category}</small>
            <h3>{take.title} ↗</h3>
            <p>{take.forecast_value || take.description}</p>
          </a>
        </section>
        <section class="rd-section">
          <div class="rd-between">
            <h2>Latest signals</h2><a href="/feed">Full feed ↗</a>
          </div>
          <p :if={@shown == []} class="rd-empty">
            No recent matches. <a href="/lake">Explore the Public Lake ↗</a>
          </p>
          <a :for={s <- @shown} class="rd-source" href={~p"/sources/#{s.id}"}>
            <small>{s.publisher || "Source"} · {ResearchDesk.stamp(s.inserted_at)}</small>
            <span>{s.title} ↗</span>
          </a>
          <button
            :if={length(@wire) > 6}
            class="rd-action"
            type="button"
            phx-click="more"
            phx-target={@myself}
          >{if @more?, do: "Show less", else: "Show all #{length(@wire)} signals"}</button>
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
