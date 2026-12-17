defmodule ChainagentWeb.WatchingLive do
  @moduledoc "Followed and owned chains, device questions, matching signals and agent briefs."
  use ChainagentWeb, :live_component

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.DailyBrief
  alias ChainagentWeb.Components.{MonitorDemo, ResearchDesk}
  alias ChainagentWeb.Live.Session
  alias ChainagentWeb.Read

  @load [:source_count, :disputing_count, :nodes, :links]

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> Session.check_component_lease(&take_account/2)
     |> assign(
       owner: :initial,
       device: [],
       saved: [],
       question: nil,
       draft: "",
       trigger: "",
       watches: %Read{},
       public: %Read{},
       account: nil,
       pending?: false
     )}
  end

  defp take_account(socket, account), do: assign(socket, actor: Human.for_account(account))

  @impl true
  def update(%{changed: true}, socket) do
    unless socket.assigns.pending?,
      do: send_update_after(__MODULE__, [id: socket.assigns.id, reload: true], 750)

    {:ok, assign(socket, pending?: true)}
  end

  def update(%{reload: true}, socket), do: {:ok, socket |> assign(pending?: false) |> refresh()}

  def update(%{account: account, question: q} = assigns, socket) do
    actor = account && Human.for_account(account)
    changed = actor != socket.assigns.owner

    socket =
      if q != socket.assigns.question or changed,
        do: assign(socket, draft: q, trigger: ""),
        else: socket

    socket = socket |> assign(assigns) |> assign(actor: actor, owner: actor)
    {:ok, if(changed, do: refresh(socket), else: socket)}
  end

  defp refresh(%{assigns: %{actor: actor}} = socket) do
    socket
    |> Read.now(:watches, actor, fn -> account_watches(actor) end)
    |> read_device()
  end

  defp account_watches(nil), do: {:ok, %{owned: [], followed: [], watchlist: [], rules: []}}

  defp account_watches(actor) do
    with {:ok, followed} <- Research.list_my_follows_all(actor: actor),
         ids = for(f <- followed, f.subject_kind == :chain, do: f.subject_chain_id),
         {:ok, public} <- public_chains(ids),
         {:ok, mine} <-
           Research.list_chains_by_owner(actor.human_account_id,
             actor: actor,
             page: [limit: 50],
             load: @load
           ),
         {:ok, watchlist} <- Research.list_my_watchlist(actor: actor),
         {:ok, rules} <- Research.list_my_alert_rules(actor: actor) do
      {:ok, %{owned: mine.results, followed: public, watchlist: watchlist, rules: rules}}
    end
  end

  defp public_chains([]), do: {:ok, []}
  defp public_chains(ids), do: Research.list_public_chains_listed(ids, actor: nil, load: @load)

  defp read_device(socket) do
    ids = socket.assigns.device -- ["demo"]

    watchlist =
      if socket.assigns.watches.value, do: socket.assigns.watches.value.watchlist, else: []

    socket
    |> Read.now(:public, ids, fn -> public_chains(ids) end)
    |> assign(signals: DailyBrief.list(watchlist: watchlist, limit: 50).events)
  end

  @impl true
  def handle_event("device", %{"ids" => ids, "questions" => saved}, socket) do
    ids = for id <- ids, id == "demo" or match?({:ok, _}, Ecto.UUID.cast(id)), do: id

    saved =
      for %{"q" => q, "trigger" => trigger} <- saved,
          is_binary(q) and is_binary(trigger),
          do: %{q: String.slice(q, 0, 300), trigger: String.slice(trigger, 0, 300)}

    {:noreply, socket |> assign(device: ids, saved: saved) |> read_device()}
  end

  def handle_event("draft", %{"question" => q, "trigger" => trigger}, socket) do
    {:noreply,
     assign(socket, draft: String.slice(q, 0, 300), trigger: String.slice(trigger, 0, 300))}
  end

  def handle_event("recall", %{"index" => index}, socket) do
    item = Enum.at(socket.assigns.saved, String.to_integer(index))
    {:noreply, assign(socket, draft: item.q, trigger: item.trigger)}
  end

  @impl true
  def render(assigns) do
    account = assigns.watches.value
    followed = if account, do: account.followed, else: []
    own = if account, do: account.owned, else: []
    chains = Enum.uniq_by(followed ++ (assigns.public.value || []) ++ own, & &1.id)
    changes = for c <- chains, n <- c.nodes, do: {c, n}
    words = assigns.saved |> Enum.flat_map(&ResearchDesk.terms(&1.q)) |> Enum.uniq()

    matches =
      for ev <- assigns.signals,
          s = ev.source,
          ev.watchlist_matches != [] or
            (words != [] and ResearchDesk.matches?(words, [s.title, s.publisher, s.summary])),
          do: s

    assigns =
      assign(assigns,
        chains: chains,
        owned_ids: MapSet.new(own, & &1.id),
        demo?: "demo" in assigns.device,
        matches: matches,
        active: account,
        changes:
          changes
          |> Enum.sort_by(fn {_, n} -> n.inserted_at end, {:desc, DateTime})
          |> Enum.take(8),
        brief: ResearchDesk.brief(String.trim(assigns.draft), trigger: assigns.trigger)
      )

    ~H"""
    <article class="rd rd-watching" id={@id} phx-hook="WatchDesk">
      <div class="rd-crumb">
        <span class="rd-beacon"></span>
        Watching / <span>{if @actor, do: "Your research", else: "On this device"}</span>
        <a href="/inventory" class="rd-end">Data sources ↗</a>
      </div>
      <div class="rd-heading">
        <div>
          <h1>Watching</h1>
          <p class="rd-sub">
            Revisit your questions, inspect new evidence and decide what your agent should check next.
          </p>
        </div>
        <div class="rd-actions">
          <a href="/app/chains" class="rd-action">My chains</a>
          <a href="/account/agents" class="rd-action rd-main">Connect agent ↗</a>
        </div>
      </div>
      <p :if={@watches.state in [:error, :stale] || @public.state in [:error, :stale]} role="status">
        Some watches could not be refreshed.
      </p>
      <div class={["rd-watch-grid", @question != "" && "rd-composing"]}>
        <div>
          <section class="rd-section">
            <div class="rd-between">
              <h2>Following</h2><a href="/">Explore Pulse ↗</a>
            </div>
            <div :if={!@demo? && @chains == [] && @saved == []} class="rd-empty">
              <h3>Start with one question</h3>
              <p>Try following the fictional Meridian upgrade or save a question of your own.</p>
              <a href="/chains/demo" class="rd-question"><strong>{MonitorDemo.title()}</strong><ResearchDesk.mini
                id="watch-sample"
                graph={MonitorDemo.story()}
              /></a>
              <ResearchDesk.watch id="sample-watch" chain="demo" />
            </div>
            <div :if={@demo?} class="rd-entry">
              <a href="/chains/demo" class="rd-question">
                <div>
                  <small>Demo · On this device</small><h3>{MonitorDemo.title()}</h3>
                </div>
                <ResearchDesk.mini id="watch-demo-map" graph={MonitorDemo.story()} />
              </a>
              <div class="rd-actions">
                <a href="/chains/demo?node=ev-15">Friday activation confirmed ↗</a>
                <button data-remove-chain="demo" class="rd-end">Remove</button>
              </div>
            </div>
            <div :for={{saved, i} <- Enum.with_index(@saved)} class="rd-entry">
              <small>Question · On this device</small><h3>{saved.q}</h3>
              <p :if={saved.trigger != ""}>{saved.trigger}</p>
              <div class="rd-actions">
                <button type="button" phx-click="recall" phx-target={@myself} phx-value-index={i}>Edit brief</button>
                <a href={~p"/app/chains?#{[question: saved.q]}"}>Build chain ↗</a>
                <button type="button" data-remove-question={saved.q} class="rd-end">Remove</button>
              </div>
            </div>
            <div :for={c <- @chains} class="rd-entry">
              <a class="rd-question" href={~p"/chains/#{c.id}"}>
                <div>
                  <small>{if MapSet.member?(@owned_ids, c.id),
                    do: "Your #{c.visibility} chain",
                    else: "Following"} · {ResearchDesk.stamp(c.updated_at)}</small>
                  <h3>{c.claim}</h3>
                </div>
                <ResearchDesk.mini id={"watch-" <> c.id} graph={ResearchDesk.preview(c)} />
              </a>
              <div class="rd-actions">
                <small>{ChainagentWeb.Format.count(c.source_count, "source", "sources")} · {ChainagentWeb.Format.count(
                  c.disputing_count,
                  "disputing chain",
                  "disputing chains"
                )}</small>
                <a :if={@actor} href={~p"/chains/#{c.id}?show=workbench#chain-alerts"}>Alerts ↗</a>
                <button :if={c.id in @device} type="button" data-remove-chain={c.id} class="rd-end">Remove from device</button>
              </div>
            </div>
          </section>
          <section :if={@changes != []} class="rd-section">
            <div class="rd-between">
              <h2>Recently added</h2><a href="/feed?tab=following">Following feed ↗</a>
            </div>
            <a :for={{c, n} <- @changes} class="rd-source" href={~p"/chains/#{c.id}?#{[node: n.id]}"}>
              <small>{if n.via_agent_id, do: "Agent · "}{c.title} · {ResearchDesk.stamp(n.inserted_at)}</small>
              <span>{n.title || "Chain reference"} ↗</span>
            </a>
          </section>
          <section class="rd-section">
            <div class="rd-between">
              <h2>Matching signals</h2><a href="/feed">All signals ↗</a>
            </div>
            <p class="rd-hint">
              Keyword matches for saved questions and your watchlist. Open a source to check its relevance.
            </p>
            <p :if={@matches == []} class="rd-empty">No recent matches.</p>
            <a :for={s <- @matches} class="rd-source" href={~p"/sources/#{s.id}"}>
              <small>{s.publisher} · {ResearchDesk.stamp(s.inserted_at)}</small>
              <span>{s.title} ↗</span>
            </a>
          </section>
        </div>
        <aside>
          <section class="rd-feature rd-brief">
            <small class="rd-gold">Agent assignment</small>
            <h2>What should I track?</h2>
            <form id="watch-brief" phx-change="draft" phx-target={@myself}>
              <label>Question<textarea
                rows="3"
                name="question"
                required
                maxlength="300"
                placeholder="Will the upgrade ship on Friday?"
              >{@draft}</textarea></label>
              <label>Tell me when<textarea
                rows="2"
                name="trigger"
                maxlength="300"
                placeholder="An operator pulls out or a new date is announced."
              >{@trigger}</textarea></label>
              <div class="rd-actions">
                <button
                  data-save-brief
                  class="rd-action rd-main"
                  type="button"
                  disabled={String.trim(@draft) == ""}
                >Save on device</button>
                <ResearchDesk.copy :if={String.trim(@draft) != ""} id="assignment" text={@brief}>
                  Copy agent brief
                </ResearchDesk.copy>
              </div>
              <span role="status" id="watch-status" phx-update="ignore"></span>
            </form>
            <details :if={String.trim(@draft) != ""}>
              <summary>Preview brief</summary><p>{@brief}</p>
            </details>
            <p>
              Saved questions match recent signals in this browser. Paste the brief into your agent to start research. Saving alone doesn’t run an agent.
            </p>
          </section>
          <nav class="rd-section rd-links" aria-label="Manage research">
            <a href="/account/wallets">Watchlist &amp; alerts
            <small :if={@active && @actor}>{length(@active.watchlist)} items · {length(@active.rules)} rules</small>
            ↗</a>
            <a href="/inventory?show=lake">Data lake ↗</a>
            <a href="/yours">Private Lake ↗</a>
            <a href="/docs/mcp">Agent setup ↗</a>
          </nav>
        </aside>
      </div>
    </article>
    """
  end
end
