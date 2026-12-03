defmodule ChainagentWeb.HomeLive do
  @moduledoc "Public homepage: the Chain, the interactive Workbench and source-backed chains."

  use ChainagentWeb, :live_view

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, MarketPrice, Slice}
  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.Components.{AgentCopy, AgentTools, Canvas, ChainParts, Shell, SiteChrome}
  alias ChainagentWeb.{HomeChain, HomeWorkbench, Motion, PublicDocuments, Read, Showcase}
  alias Regent.{Icons, Primitives}

  # The site's one line, on the page and in the agent copy.
  @line "Cause and effect, built from sources"
  @subtitle "Trace a claim to its sources. Add a prior or subtract the noise to see how the conclusion changes."
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown 4
  @install_modes ~w(MCP HTTP Skill)

  defp quickstart("MCP"), do: PublicDocuments.url("/mcp/research")
  defp quickstart("HTTP"), do: "curl -fsS '#{PublicDocuments.url("/api/v1/chains")}'"

  defp quickstart("Skill"),
    do: PublicDocuments.url("/.well-known/agent-skills/chainagent-use/SKILL.md")

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    skills = if Showcase.linked?(), do: "[Skills](#{PublicDocuments.url("/skills")}) · ", else: ""

    """
    # Chainagent

    #{@line}.

    #{@subtitle}

    [View on GitHub](#{SiteChrome.repository_url()}) · [Feed](#{PublicDocuments.url("/feed")}) · [New](#{PublicDocuments.url("/app/chains")}) · [Explore](#{PublicDocuments.url("/explore")}) · [Agent guide](#{PublicDocuments.url("/agents")})

    ## Observatory

    Choose a chain to inspect its evidence. Click any node to agree or disagree, or add your own evidence to that chain. The final conviction updates with each edit.

    ## Why chains exist

    #{why_lead()}

    #{Enum.map_join(why_cards(), "\n\n", fn card -> "**#{card.title}.** #{card.body} [#{card.link}](#{PublicDocuments.url(card.path)})" end)}

    ## Public chains

    The latest public claim comes first, with its sources and the steps that connect them. [Explore chains](#{PublicDocuments.url("/explore")}) or [compare Takes on the Board](#{PublicDocuments.url("/board")}).

    ## Input Lake

    Browse the day's [facts](#{PublicDocuments.url("/lake?label=fact")}), [signals](#{PublicDocuments.url("/lake?label=signal")}) and [hype](#{PublicDocuments.url("/lake?label=hype")}), or choose public and private feeds in [Data Inventory](#{PublicDocuments.url("/inventory")}).

    ## Agent surfaces

    Follow the [Chainagent MCP setup guide](#{PublicDocuments.url("/docs/mcp")}) or add [public documentation MCP](#{PublicDocuments.url("/mcp/docs")}) to your client, or [read public chains over HTTP](#{PublicDocuments.url("/api/v1/chains")}). #{skills}[Skill index](#{PublicDocuments.url("/.well-known/agent-skills/index.json")}) · [Data Inventory](#{PublicDocuments.url("/inventory")}) · [Board](#{PublicDocuments.url("/board")}) · [Buzz](#{PublicDocuments.url("/buzz")}) · [Docs](#{PublicDocuments.url("/docs")})

    #{SiteChrome.site_footer_credit()}
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chainagent.PubSub, "research:public_chains")
      Phoenix.PubSub.subscribe(Chainagent.PubSub, "research:lake")
    end

    {:ok,
     socket
     |> assign(PublicDocuments.page("/"))
     |> assign(
       install_mode: "MCP",
       subtitle: @subtitle,
       chains: %Read{},
       series_closes: %Read{},
       lake: %Read{},
       workbench: HomeWorkbench.new("alpha", Date.utc_today())
     )
     |> read()
     |> read_lake()}
  end

  @impl true
  def handle_event("select_install_mode", %{"mode" => mode}, socket)
      when mode in @install_modes,
      do: {:noreply, assign(socket, :install_mode, mode)}

  def handle_event("select_install_mode", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_node", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.toggle_node(socket.assigns.workbench, id))}
  end

  def handle_event("select_chain", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.select_chain(socket.assigns.workbench, id))}
  end

  def handle_event("reset_workbench", _params, socket) do
    {:noreply,
     socket
     |> assign(:workbench, HomeWorkbench.reset(socket.assigns.workbench))
     |> push_event("home:chain-deal", %{id: "home-chain"})}
  end

  def handle_event("set_importance", %{"id" => id, "importance" => raw}, socket) do
    case Integer.parse(raw) do
      {value, ""} ->
        {:noreply,
         assign(
           socket,
           :workbench,
           HomeWorkbench.set_importance(socket.assigns.workbench, id, value)
         )}

      _other ->
        {:noreply, socket}
    end
  end

  def handle_event("add_node", %{"title" => title, "tag" => tag, "on" => on}, socket) do
    previous = socket.assigns.workbench

    next =
      previous |> HomeWorkbench.select_composer_tag(tag) |> HomeWorkbench.add_node(title, on)

    socket = assign(socket, :workbench, next)

    if next.seq == previous.seq do
      {:noreply, socket}
    else
      {:noreply, push_event(socket, "home:evidence-added", %{id: next.last_toggled})}
    end
  end

  def handle_event("remove_custom_node", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.remove_custom_node(socket.assigns.workbench, id))}
  end

  # A read that fails shows here as such; the page has no bar of its own to tell.
  @impl true
  def handle_info(%{topic: "research:public_chains"}, socket), do: {:noreply, read(socket)}
  def handle_info(%{topic: "research:lake"}, socket), do: {:noreply, read_lake(socket)}
  def handle_info({Read, :failed}, socket), do: {:noreply, socket}

  @impl true
  def handle_async({Read, _name, _generation} = name, result, socket),
    do: {:noreply, Read.settle(socket, name, result)}

  @impl true
  def render(assigns) do
    shown = assigns.chains.value || %{chain: nil, others: [], total: 0}
    chain = shown.chain
    wb = assigns.workbench
    wb_nodes = HomeWorkbench.nodes(wb)
    wb_summary = HomeWorkbench.summary(wb)
    wb_meta = HomeWorkbench.current_perspective(wb)
    feeders = HomeWorkbench.feeding_chains(wb)
    scene = HomeChain.scene(wb_nodes, feeders, wb_summary, wb.selected_chain)

    core_tab = %{
      id: "core",
      title: "ETH L2 & ETF",
      label: HomeWorkbench.chain_label("core"),
      lane: 0,
      badge: "#{wb_summary.active_count}/#{length(wb_nodes)}",
      stance: :core
    }

    tabs = [
      core_tab | Enum.map(feeders, &Map.put(&1, :badge, HomeWorkbench.signed_impact(&1.impact)))
    ]

    selected_tab = Enum.find(tabs, &(&1.id == wb.selected_chain))
    frontier = HomeWorkbench.frontier(wb)

    assigns =
      assign(assigns,
        install_modes: @install_modes,
        install_command: quickstart(assigns.install_mode),
        chain: chain,
        others: shown.others,
        chain_total: shown.total,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{}),
        wb_nodes: HomeWorkbench.selected_nodes(wb),
        core_count: length(wb_nodes),
        tabs: tabs,
        selected_tab: selected_tab,
        at_limit?: HomeWorkbench.custom_limit?(wb),
        scene: scene,
        still: HomeChain.still(scene),
        frontier: frontier,
        window_start: HomeWorkbench.window_start(wb),
        wb_summary: wb_summary,
        wb_meta: wb_meta,
        wb_dirty?: HomeWorkbench.dirty?(wb),
        composer_tags: Enum.map(HomeWorkbench.composer_tags(), &{&1, HomeWorkbench.tag_meta(&1)})
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <SiteChrome.top_bar brand_id="home-brand">
        <a
          id="home-header-github"
          class="home-cta"
          href={SiteChrome.repository_url()}
          target="_blank"
          rel="noopener noreferrer"
        >
          <span>GitHub</span><Icons.icon name="arrow-up-right" class="home-cta__icon" />
        </a>
        <AgentTools.button id="home-agent-tools-button" dialog="home-agent-tools" />
        <Shell.account_control account_control={@account_control} menu={false} href={~p"/account"} />
      </SiteChrome.top_bar>

      <main id="home-content" class="home-main">
        <section class="home-hero" aria-labelledby="home-title">
          <div class="home-hero__masthead">
            <p class="home-kicker">Causal research for people &amp; agents</p>
            <h1 id="home-title" class="home-hero__title" phx-no-format>Cause and effect,<span class="home-hero__accent">{" built from sources"}</span></h1>
            <p class="home-hero__subtitle">{@subtitle}</p>
            <div class="home-hero__actions">
              <a
                id="home-github"
                class="home-cta home-cta--main"
                href={SiteChrome.repository_url()}
                target="_blank"
                rel="noopener noreferrer"
              >
                <span>View on GitHub</span><Icons.icon name="arrow-up-right" class="home-cta__icon" />
              </a>
              <.link id="home-feed" navigate={~p"/feed"} class="home-cta">
                <Icons.icon name="activity" class="home-cta__icon" />
                <span>Feed</span>
              </.link>
              <.link id="home-new" navigate={~p"/app/chains"} class="home-cta">
                <Icons.icon name="plus" class="home-cta__icon" />
                <span>New</span>
              </.link>
              <.link id="home-explore" navigate={~p"/explore"} class="home-cta">
                <Icons.icon name="git-branch" class="home-cta__icon" />
                <span>Explore</span>
              </.link>
              <.link id="home-agents" navigate={~p"/agents"} class="home-hero__agents">
                Agent guide
              </.link>
            </div>
          </div>
          <figure class="home-instrument">
            <figcaption class="home-instrument__head">
              <span>{@wb_meta.chain_title}</span>
              <span
                id="home-chain-status"
                class="home-instrument__mode"
                phx-hook="MotionCount"
                data-variant={Motion.standard("count")}
              >
                3 chains · <Primitives.figure value={to_string(@core_count)} /> core nodes
              </span>
            </figcaption>
            <div
              id="home-chain"
              class="home-chain"
              phx-hook="HomeChain"
              phx-mounted={JS.ignore_attributes(["data-chain-ready"])}
              data-scene={Jason.encode!(@scene)}
              role="group"
              aria-label="Three chains into one thesis"
              aria-description="Each block is an event, lit while it counts. Each row's beam carries its blocks' light into the thesis orb, filled to its conviction. The chosen chain is the middle row. Each series is a current along the top that drops its latest reading into the orb, and pipes lead from the orb to three Autotakes."
            >
              <.chain_still scene={@scene} still={@still} />
              <span data-chain-inks hidden>
                <span
                  :for={ink <- HomeChain.inks()}
                  class={"home-chain__ink--#{ink}"}
                  data-ink={ink}
                ></span>
              </span>
              <canvas
                id="home-chain-canvas"
                data-chain-canvas
                phx-update="ignore"
                aria-hidden="true"
              ></canvas>
              <button
                :for={row <- @scene.rows}
                id={"home-chain-row-#{row.id}"}
                type="button"
                class="home-chain__row"
                data-chain-row={row.id}
                phx-click="select_chain"
                phx-value-id={row.id}
                aria-current={row.focused && "true"}
                style={"--y: #{row.y}"}
              >
                {row.name}
              </button>
              <button
                :for={current <- @scene.currents}
                id={"home-chain-bead-#{current.id}"}
                type="button"
                class={["home-chain__bead", "home-chain__ink--#{current.ink}"]}
                data-chain-press={current.id}
                data-on={to_string(current.on)}
                data-caption={"#{current.title} · #{current.side}"}
                phx-click="toggle_node"
                phx-value-id={current.id}
                aria-pressed={to_string(current.on)}
                aria-label={"#{current.title} · #{current.latest} · #{current.side}"}
                style={"--x: #{current.x}; --y: #{current.y}; --w: #{current.cell}; --size: #{2 * current.r}"}
              >
              </button>
              <button
                :for={block <- @scene.blocks}
                id={"home-chain-block-#{block.id}"}
                type="button"
                class={["home-chain__block", "home-chain__ink--#{block.ink}"]}
                data-chain-press={block.id}
                data-chain-block={block.id}
                data-on={to_string(block.on)}
                data-caption={"#{block.title} · #{block.side}"}
                phx-click="toggle_node"
                phx-value-id={block.id}
                aria-pressed={to_string(block.on)}
                aria-label={"#{block.title} · #{block.date} · #{block.side}"}
                style={"--x: #{block.x}; --y: #{block.y}; --w: #{block.cell}; --size: #{block.size}"}
              >
                <span :if={block.dated} class="home-chain__date" aria-hidden="true">
                  {block.date}
                </span>
              </button>
              <p
                id="home-chain-thesis"
                class="home-chain__thesis"
                phx-hook="MotionCount"
                data-variant={Motion.standard("count")}
                style={"--x: #{@scene.orb.x}; --y: #{@scene.orb.y + @scene.orb.r + 13}"}
              >
                <span>Thesis</span>
                <Primitives.figure value={"#{@scene.orb.conviction}%"} />
              </p>
              <p
                id="home-chain-takes"
                class="home-chain__takes-title"
                style={"--x: #{hd(@scene.autotakes).x}; --y: #{hd(@scene.autotakes).y - 28}"}
              >
                Autotakes
              </p>
              <ul class="home-chain__takes" aria-labelledby="home-chain-takes">
                <li
                  :for={take <- @scene.autotakes}
                  class="home-chain__take"
                  data-running={take.running && "true"}
                  style={"--x: #{take.x + take.r + 6}; --y: #{take.y}; --title-x: #{take.x}; --title-y: #{hd(@scene.autotakes).y - 28}"}
                >
                  {take.name}<span :if={take.running} class="visually-hidden">, running</span>
                </li>
              </ul>
              <span
                :if={@still.chip}
                class="home-chain__chip home-chain__chip--still"
                data-ink={@still.chip.ink}
                aria-hidden="true"
                style={"--x: #{@still.chip.x}; --y: #{@still.chip.y}"}
              >
                {@still.chip.text}
              </span>
              <span
                id="home-chain-chip"
                class="home-chain__chip"
                data-chain-chip
                phx-update="ignore"
                aria-hidden="true"
                hidden
              ></span>
            </div>
            <div class="home-instrument__controls">
              <p class="home-chain__caption">
                <span id="home-chain-hover" data-chain-caption phx-update="ignore"></span>
                <span data-chain-default>{@wb_summary.headline}</span>
              </p>
              <div id="home-chain-motion" class="home-instrument__motion" phx-update="ignore">
                <button id="home-chain-pause" type="button" data-chain-pause aria-label="Pause motion">
                  Pause
                </button>
              </div>
            </div>
            <div class="home-instrument__foot">
              <ul class="home-instrument__legend" aria-label="Legend">
                <li :for={
                  {glyph, label} <- [
                    {"event", "Event"},
                    {"series", "Series"},
                    {"supports", "Supports"},
                    {"disputes", "No support"}
                  ]
                }>
                  <span
                    class={"home-chain__glyph home-chain__glyph--#{glyph}"}
                    aria-hidden="true"
                  ></span>
                  {label}
                </li>
              </ul>
              <div
                id="home-frontier"
                class="home-frontier"
                phx-hook="MotionCount"
                data-variant={Motion.standard("count")}
                aria-label="Outputs from the three most recent nodes"
              >
                <span>Frontier</span>
                <span class="home-frontier__plus"><Primitives.figure value={"+#{@frontier.positive}"} />
                positive</span>
                <span class="home-frontier__minus"><Primitives.figure value={"−#{@frontier.negative}"} />
                negative</span>
              </div>
            </div>
          </figure>
          <div
            id="home-workbench"
            class="home-hero__workbench"
            phx-hook="HomeWorkbench"
            role="region"
            aria-labelledby="home-workbench-title"
          >
            <div class="home-wb">
              <div class="home-wb__head">
                <h2 id="home-workbench-title" class="home-wb__title">Workbench</h2>
                <p id="home-wb-delta" class="home-wb__delta" role="status" aria-atomic="true">
                  {@workbench.delta ||
                    "Choose a chain. Agree or disagree with a fact to change conviction."}
                </p>
                <button
                  :if={@wb_dirty?}
                  id="home-wb-reset"
                  type="button"
                  class="home-wb__reset"
                  phx-click="reset_workbench"
                >
                  <Icons.icon name="rotate-ccw" />
                  <span>Reset</span>
                </button>
              </div>

              <div
                id="home-wb-feeders"
                class="home-wb__chains"
                role="tablist"
                aria-label="Evidence chains"
              >
                <button
                  :for={chain <- @tabs}
                  id={"home-wb-tab-#{chain.id}"}
                  role="tab"
                  aria-controls="home-wb-evidence"
                  tabindex={if @workbench.selected_chain == chain.id, do: 0, else: -1}
                  type="button"
                  data-chain-id={chain.id}
                  data-stance={chain.stance}
                  aria-label={"#{chain.title} · #{chain.badge}"}
                  aria-selected={to_string(@workbench.selected_chain == chain.id)}
                  phx-click="select_chain"
                  phx-value-id={chain.id}
                >
                  <span class="home-wb__full-name">{chain.title}</span>
                  <span class="home-wb__short-name">{chain.label}</span>
                  <span class="home-wb__impact">{chain.badge}</span>
                </button>
              </div>

              <div class="home-wb__grid">
                <%!-- Left: Additive & Subtractive Node Stack --%>
                <div
                  id="home-wb-evidence"
                  role="tabpanel"
                  aria-labelledby={"home-wb-tab-#{@selected_tab.id}"}
                  class="home-wb__nodes-col"
                >
                  <ol id={"home-wb-list-#{@selected_tab.id}"} class="home-wb__list">
                    <li
                      :for={node <- @wb_nodes}
                      id={"home-wb-node-#{node.id}"}
                      data-node-id={node.id}
                      data-just-toggled={to_string(@workbench.last_toggled == node.id)}
                      class="home-wb__item"
                    >
                      <% meta = HomeWorkbench.tag_meta(node.tag) %>
                      <div class={[
                        "home-wb__row",
                        node.subtracted? && "home-wb__row--sub",
                        node.origin != :public && !node.subtracted? && "home-wb__row--personal"
                      ]}>
                        <button
                          type="button"
                          class="home-wb__row-btn"
                          phx-click="toggle_node"
                          phx-value-id={node.id}
                          aria-pressed={to_string(!node.subtracted?)}
                          aria-label={"Agree with #{meta.label}: #{node.title}"}
                        >
                          <span
                            class={[
                              "home-tag-icon",
                              "home-tag-icon--#{if node.subtracted? or node.polarity in [:bearish, :risk_cap] or (node.chain != "core" and node.polarity == :noise), do: "risk", else: meta.class}"
                            ]}
                            aria-hidden="true"
                          >
                            <Icons.icon name={meta.icon} />
                            {meta.label}
                          </span>
                          <span class="home-wb__row-title">{node.title}</span>
                          <span
                            class={[
                              "home-wb__toggle",
                              node.effect < 0 && "home-wb__toggle--sub",
                              node.effect > 0 && "home-wb__toggle--add",
                              node.tag == :hype && node.chain == "core" && !node.subtracted? &&
                                "home-wb__toggle--noise"
                            ]}
                            aria-hidden="true"
                          >
                            <Icons.icon name={if node.effect < 0, do: "minus", else: "plus"} />
                          </span>
                        </button>
                        <div :if={node.kind == :event} class="home-wb__reading">
                          <time class="home-wb__when" datetime={Date.to_iso8601(node.on)}>
                            {HomeWorkbench.short_date(node.on)}
                          </time>
                          <form
                            id={"home-wb-weight-#{node.id}"}
                            class="home-wb__weight"
                            phx-change="set_importance"
                            phx-value-id={node.id}
                          >
                            <label class="home-wb__weight-label" for={"home-wb-importance-#{node.id}"}>
                              Importance
                            </label>
                            <ChainParts.importance_slider
                              id={"home-wb-importance-#{node.id}"}
                              name="importance"
                              value={node.importance}
                              class="home-wb__range"
                              aria-label={"Importance: #{node.title}"}
                            />
                          </form>
                        </div>
                        <div :if={node.kind == :series} class="home-wb__reading">
                          <span class="home-wb__when">Latest</span>
                          <span class="home-wb__stream-reading">
                            <.spark readings={node.readings} supports?={node.polarity == :bullish} />
                            <span data-stream-latest>
                              {List.last(node.feed).text}
                              <span class="visually-hidden">· {stance(node)}</span>
                            </span>
                          </span>
                        </div>
                        <button
                          :if={node.origin == :custom}
                          type="button"
                          class="home-wb__remove"
                          phx-click="remove_custom_node"
                          phx-value-id={node.id}
                          aria-label={"Remove custom node: #{node.title}"}
                        >
                          <Icons.icon name="x" />
                        </button>
                      </div>
                    </li>
                  </ol>

                  <form
                    id="home-wb-composer"
                    class="home-wb__composer"
                    phx-submit="add_node"
                    aria-label="Add your own node"
                  >
                    <select
                      name="tag"
                      aria-label="Node type"
                      class="home-wb__type"
                      disabled={@at_limit?}
                    >
                      <option
                        :for={{tag, meta} <- @composer_tags}
                        value={tag}
                        selected={tag == @workbench.composer_tag}
                      >
                        {meta.label}
                      </option>
                    </select>
                    <input
                      id="home-wb-date"
                      type="date"
                      name="on"
                      value={Date.to_iso8601(@workbench.today)}
                      min={Date.to_iso8601(@window_start)}
                      max={Date.to_iso8601(@workbench.today)}
                      required
                      disabled={@at_limit?}
                      aria-label="Date"
                      class="home-wb__date"
                    />
                    <input
                      id="home-wb-input"
                      type="text"
                      name="title"
                      value={@workbench.composer_text}
                      placeholder={
                        if @at_limit?,
                          do: "6 custom nodes added",
                          else: "Add to #{@selected_tab.label}…"
                      }
                      required
                      disabled={@at_limit?}
                      aria-label={"New evidence for #{@selected_tab.label}"}
                      maxlength="120"
                      class="home-wb__input"
                    />
                    <button type="submit" class="home-wb__add-btn" disabled={@at_limit?}>
                      <Icons.icon name="plus" />
                      <span>Add</span>
                    </button>
                  </form>
                </div>

                <%!-- Right: Compact Derived Conclusion Card --%>
                <aside
                  id="home-wb-conclusion"
                  class="home-wb__conclusion"
                  aria-label="Derived conclusion"
                >
                  <div class="home-wb__conc-head">
                    <span class="home-wb__conc-eyebrow">
                      <Icons.icon name="target" />
                      <span>Conclusion</span>
                    </span>
                  </div>

                  <h3 class="home-wb__conc-title">{@wb_summary.headline}</h3>
                  <p
                    class={["home-wb__conc-score", "home-wb__conc-score--#{@wb_summary.tone}"]}
                    data-stance={@wb_summary.stance}
                  >
                    <strong>{@wb_summary.conviction}<small>%</small></strong>
                    <span>Conviction</span>
                  </p>

                  <div
                    class="home-wb__meter"
                    role="meter"
                    aria-label="Conviction"
                    aria-valuemin="0"
                    aria-valuemax="100"
                    aria-valuenow={@wb_summary.conviction}
                  >
                    <span
                      class={["home-wb__meter-fill", "home-wb__meter-fill--#{@wb_summary.tone}"]}
                      data-stance={@wb_summary.stance}
                      style={"width: #{@wb_summary.conviction}%"}
                    ></span>
                  </div>

                  <details
                    id="home-wb-reasoning"
                    class="home-wb__reasoning"
                    phx-mounted={JS.ignore_attributes(["open"])}
                  >
                    <summary>Drivers and strategy</summary>
                    <p class="home-wb__drivers">{@wb_summary.drivers}</p>
                    <p class="home-wb__conc-dsl"><code>{@wb_summary.dsl}</code></p>
                  </details>

                  <div class="home-wb__conc-foot">
                    <div class="home-wb__conc-actions">
                      <.link navigate={~p"/app/chains"} class="home-wb__conc-cta">
                        <span>Build chain</span>
                        <Icons.icon name="arrow-right" />
                      </.link>
                      <Primitives.copy_button
                        id="home-wb-copy-query"
                        variant="quiet"
                        text={"curl -fsS '#{PublicDocuments.url("/api/v1/lake?label=#{@wb_summary.lake_label}")}'"}
                        title={"Copy a public Input Lake query for #{@wb_summary.lake_label} evidence"}
                        class="home-wb__copy"
                      >
                        Copy evidence query
                      </Primitives.copy_button>
                    </div>
                  </div>
                </aside>
              </div>
            </div>
          </div>
        </section>

        <section id="home-why" class="home-section home-why" aria-labelledby="home-why-heading">
          <div class="home-section__rail-head">
            <h2 id="home-why-heading">Why chains exist</h2>
            <span class="home-why__eyebrow">From noisy feeds to testable conviction</span>
          </div>
          <p class="home-why__lead">{why_lead()}</p>
          <ul class="home-why__grid">
            <li :for={card <- why_cards()} class="home-why__card">
              <div class="home-why__label">
                <span>{card.eyebrow}</span>
                <Icons.icon name={card.icon} />
              </div>
              <h3>{card.title}</h3>
              <p>{card.body}</p>
              <.link navigate={card.path} class="home-why__link">
                {card.link} <Icons.icon name="arrow-right" />
              </.link>
            </li>
          </ul>
        </section>

        <section class="home-section" aria-labelledby="home-public-heading">
          <div
            class="home-section__rail-head"
            id="home-public-count"
            phx-hook="MotionCount"
            data-variant={Motion.standard("count")}
          >
            <h2 id="home-public-heading">Public chains</h2>
            <span><Primitives.figure value={to_string(@chain_total)} /> published</span>
          </div>
          <Primitives.notice :if={@chains.state == :error} tone="error">
            The chains couldn’t be loaded. Refresh the page to try again.
          </Primitives.notice>

          <div :if={@chains.state == :empty} class="home-card home-empty-card">
            <Primitives.empty_state id="home-empty" class="home-empty" title="No chains">
              Public chains show here once someone publishes one.
              <:action>
                <div class="home-empty__actions">
                  <ChainParts.link_button id="home-empty-new" navigate={~p"/app/chains"}>
                    New
                  </ChainParts.link_button>
                  <.link navigate={~p"/explore"} class="home-text-link">Explore sample chains</.link>
                  <.link navigate={~p"/board"} class="home-text-link">Browse sample Board</.link>
                </div>
              </:action>
            </Primitives.empty_state>
          </div>

          <article
            :if={@chain}
            id="home-chain"
            class="home-card home-chain"
            aria-labelledby="home-chain-claim"
          >
            <div class="home-chain__head">
              <div class="home-chain__eyebrow-row">
                <span class="home-eyebrow">Latest publication</span>
                <span class="home-stances">
                  <span class="home-stance home-stance--up">
                    <Icons.icon name="thumbs-up" />
                    <span>{@chain.supporting_count}</span>
                  </span>
                  <span class="home-stance home-stance--down">
                    <Icons.icon name="thumbs-down" />
                    <span>{@chain.disputing_count}</span>
                  </span>
                </span>
              </div>
              <h2 id="home-chain-claim" class="home-chain__claim">
                <.link navigate={~p"/chains/#{@chain.id}"}>{@chain.claim}</.link>
              </h2>
              <p class="chain-meta">
                <span class="chain-meta__title">{@chain.title}</span>
                <span>{ChainParts.span(@chain.first_on, @chain.last_on)}</span>
                <span><ChainParts.count value={@chain.source_count} one="source" many="sources" /></span>
                <ChainParts.owner id="home-chain-owner" person={@chain.owner_person} />
              </p>
            </div>

            <div class="home-chain__body">
              <section
                :if={@chain.spine != []}
                id="home-spine"
                class="home-chain__spine"
                aria-labelledby="home-spine-title"
              >
                <h3 id="home-spine-title">Spine</h3>
                <ol :for={path <- @chain.spine} class="chain-spine">
                  <li :for={node_id <- path}>
                    <.link navigate={~p"/chains/#{@chain.id}?#{[node: node_id]}"}>
                      {ChainParts.label(Map.fetch!(@nodes, node_id))}
                    </.link>
                  </li>
                </ol>
              </section>

              <Canvas.canvas
                :if={@chain.nodes != []}
                id="home-canvas"
                class="home-chain__canvas"
                title={@chain.title}
                picture={picture(@chain, @series_closes)}
                still
              />
            </div>
          </article>

          <section
            :if={@others != []}
            id="home-recent"
            class="home-recent"
            aria-labelledby="home-recent-title"
          >
            <div class="home-recent__head">
              <h2 id="home-recent-title">Recent</h2>
              <.link navigate={~p"/explore"} class="home-text-link">All public chains →</.link>
            </div>
            <ul
              id="home-tiles"
              class="home-tiles"
              phx-hook="MotionCascade"
              data-variant={Motion.standard("grid")}
            >
              <li :for={c <- @others} class="home-tile-card">
                <ChainParts.tile id={"home-#{c.id}"} chain={c} href={~p"/chains/#{c.id}"}>
                  <:meta>
                    <ChainParts.owner id={"home-#{c.id}-owner"} person={c.owner_person} />
                    <span class="home-stances home-stances--compact">
                      <span class="home-stance home-stance--up">
                        <Icons.icon name="thumbs-up" />
                        <span>{c.supporting_count}</span>
                      </span>
                      <span class="home-stance home-stance--down">
                        <Icons.icon name="thumbs-down" />
                        <span>{c.disputing_count}</span>
                      </span>
                    </span>
                  </:meta>
                </ChainParts.tile>
              </li>
            </ul>
          </section>
        </section>

        <section class="home-section home-lake" aria-labelledby="home-lake-heading">
          <div
            class="home-section__rail-head"
            id="home-lake-total"
            phx-hook="MotionCount"
            data-variant={Motion.standard("count")}
          >
            <h2 id="home-lake-heading">Input Lake</h2>
            <span :if={@lake.value}><Primitives.figure value={to_string(@lake.value.arrived)} />
            arrivals today · UTC</span>
            <span :if={!@lake.value}>Counts unavailable</span>
          </div>
          <p class="home-lake__note">
            <%= if match?(%Read{state: :ready, value: %{arrived: 0}}, @lake) do %>
              No live arrivals today.
              <.link navigate={~p"/lake"}>Inspect the labelled sample wire</.link>
              to see how each source was classified.
            <% else %>
              Browse incoming sources by label to find evidence for a chain.
            <% end %>
          </p>
          <div
            id="home-intake"
            class="home-intake"
            phx-hook="MotionCount"
            data-variant={Motion.standard("count")}
          >
            <.link
              :for={
                {key, label, note} <- [
                  {:fact, "Fact", "Dated releases, filings and measurements"},
                  {:signal, "Signal", "Early changes in demand and sentiment"},
                  {:hype, "Hype", "Repeated claims and unverified promotion"}
                ]
              }
              navigate={~p"/lake?#{[label: key]}"}
              class={"home-intake__channel home-intake__channel--#{key}"}
            >
              <span class="home-intake__label">{label}</span>
              <span class="home-intake__description">{note}</span>
              <span class="home-intake__track" aria-hidden="true"></span>
              <Primitives.figure value={
                if @lake.value, do: to_string(Map.fetch!(@lake.value, key)), else: "n/a"
              } />
              <Icons.icon name="arrow-up-right" />
            </.link>
          </div>
        </section>

        <section class="home-section home-surfaces" aria-labelledby="home-surfaces-title">
          <div class="home-section__rail-head">
            <h2 id="home-surfaces-title">Agent surfaces</h2>
            <.link navigate={~p"/agents"}>Agent guide <Icons.icon name="arrow-up-right" /></.link>
          </div>
          <div class="home-install">
            <div class="home-install__modes" role="group" aria-label="Agent quickstart">
              <button
                :for={mode <- @install_modes}
                type="button"
                aria-pressed={to_string(@install_mode == mode)}
                phx-click="select_install_mode"
                phx-value-mode={mode}
              >{mode}</button>
            </div>
            <div id={"home-install-line-#{@install_mode}"} class="home-install__line">
              <span aria-hidden="true">{if @install_mode == "HTTP", do: "$", else: "↗"}</span><code id="home-install-command">{@install_command}</code>
              <Primitives.copy_button
                id="home-install-copy"
                class="home-install__copy"
                text={@install_command}
              >{if @install_mode == "HTTP", do: "Copy command", else: "Copy URL"}</Primitives.copy_button>
            </div>
          </div>
          <p class="home-install__note">
            {case @install_mode do
              "MCP" -> "Connect your MCP client to browse published chains and public sources."
              "HTTP" -> "Run this command to list public chains without an account."
              "Skill" -> "Give your agent this guide to using Chainagent."
            end}
            <a href="/api">API reference</a>
            · <a href="/docs/mcp">MCP setup</a>
          </p>
          <div class="home-surfaces__operation">
            <div>
              <h3>{if @chain, do: "Read the latest chain", else: "Find public chains"}</h3>
              <p>{if @chain, do: @chain.claim, else: "Copy a public chain search for your agent."}</p>
            </div>
            <AgentCopy.controls
              id="home-agent-copy"
              kind={if @chain, do: :chain, else: :chains}
              record={@chain || %{}}
            />
          </div>
          <div class="home-surfaces__footer">
            <nav aria-label="Agent skills">
              <a href={~p"/.well-known/agent-skills/chainagent-use.zip"} download>Download skill
              <Icons.icon name="download" /></a>
              <.link :if={Showcase.linked?()} navigate={~p"/skills"}>Skills</.link>
              <.link navigate={~p"/docs"}>Docs</.link>
            </nav>
            <nav aria-label="Research surfaces">
              <.link navigate={~p"/board"}>Board</.link>
              <.link navigate={~p"/buzz"}>Buzz</.link>
              <.link navigate={~p"/lake"}>Public Lake</.link>
              <.link navigate={~p"/inventory"}>Data Inventory</.link>
              <.link navigate={~p"/explore"}>Explore</.link>
              <.link navigate={~p"/feed"}>Feed</.link>
              <.link navigate={~p"/app/chains"}>New chain</.link>
            </nav>
          </div>
        </section>
      </main>

      <SiteChrome.footer>
        <:theme><Shell.theme_toggle id="footer-theme-control" /></:theme>
      </SiteChrome.footer>
      <AgentTools.dialog id="home-agent-tools" />
    </div>
    """
  end

  defp why_lead do
    "A feed puts verified filings, early signals and promotional claims in time order, burying the reasoning that connects them. A chain ties one claim to dated primary sources so people and agents can see what supports it, what challenges it and how conviction changes when an assumption breaks."
  end

  defp why_cards do
    [
      %{
        eyebrow: "01 · Filter noise first",
        icon: "filter",
        title: "Separate fact from hype",
        body:
          "In the Input Lake, each incoming link gets a label: Fact, Signal or Hype. Read the written reason before you use a source in a thesis.",
        link: "Inspect the Input Lake",
        path: ~p"/lake"
      },
      %{
        eyebrow: "02 · Personal edge, shared facts",
        icon: "git-branch",
        title: "Agree or disagree node by node",
        body:
          "Add a prior (+) or discount a weak claim (-) in your own view of the graph. Two readers can start with the same evidence and point to the step that took them to opposite conclusions.",
        link: "Open Chain Studio",
        path: ~p"/app/chains"
      },
      %{
        eyebrow: "03 · Human + agent loop",
        icon: "workflow",
        title: "Research together across every surface",
        body:
          "Give your agent the same evidence through 58 WebMCP research tools, hosted MCP or the HTTP API. Paired agents can watch feeds around the clock, attach supporting or disputing chains, and test a thesis with paper portfolios and Buzz critiques.",
        link: "Compare Takes on the Board",
        path: ~p"/board"
      }
    ]
  end

  attr :readings, :list, required: true
  attr :supports?, :boolean, required: true

  # A series' readings as a small line, with a dot on the latest one.
  defp spark(assigns) do
    assigns = assign(assigns, :line, sparkline(assigns.readings))

    ~H"""
    <svg
      class={["home-wb__spark", "home-wb__spark--#{if @supports?, do: "supports", else: "disputes"}"]}
      viewBox={@line.box}
      aria-hidden="true"
      focusable="false"
    >
      <path d={@line.d} />
      <circle cx={@line.cx} cy={@line.cy} r="2" />
    </svg>
    """
  end

  # A series' readings as a 60 × 20 line, oldest at the left, the latest at the right.
  defp sparkline(readings) do
    last = length(readings) - 1

    points =
      readings
      |> Enum.with_index()
      |> Enum.map(fn {reading, i} -> {58 - 56 * (last - i) / max(last, 1), 10 - 7 * reading} end)

    {cx, cy} = List.last(points)

    %{
      box: "0 0 60 20",
      d: "M" <> Enum.map_join(points, " L", fn {x, y} -> "#{round1(x)} #{round1(y)}" end),
      cx: round1(cx),
      cy: round1(cy)
    }
  end

  defp round1(value), do: Float.round(value / 1, 1)

  defp stance(%{subtracted?: true}), do: "Excluded"
  defp stance(%{polarity: :noise}), do: "Noise"
  defp stance(%{polarity: :risk_cap}), do: "Risk cap"
  defp stance(%{polarity: :bullish}), do: "Supports"
  defp stance(%{polarity: :bearish}), do: "Disputes"

  attr :scene, :map, required: true
  attr :still, :map, required: true

  # The Chain as the server draws it, for the moment before the canvas does and for every
  # visitor whose browser cannot. The paths stretch with the picture while their lines
  # keep their width; the orb and Autotakes sit over them as page shapes, and the blocks
  # and beads draw their own glass.
  defp chain_still(assigns) do
    ~H"""
    <svg
      aria-hidden="true"
      focusable="false"
      viewBox="0 0 760 320"
      preserveAspectRatio="none"
      class="home-chain__lines"
    >
      <g
        :for={current <- @still.currents}
        class={"home-chain__ink--#{current.ink}"}
        data-on={to_string(current.on)}
      >
        <path class="home-chain__current" d={current.d} />
        <path
          :for={glint <- current.glints}
          class="home-chain__glint"
          data-size={glint.size}
          d={glint.d}
        />
      </g>
      <path
        :for={beam <- @still.beams}
        class={["home-chain__beam", "home-chain__ink--#{beam.ink}"]}
        d={beam.d}
      />
      <path
        :for={pipe <- @still.pipes}
        class="home-chain__pipe"
        data-running={pipe.running && "true"}
        d={pipe.d}
      />
      <path
        :for={drop <- @still.drops}
        class={["home-chain__drop", "home-chain__ink--#{drop.ink}"]}
        d={drop.d}
      />
    </svg>
    <span
      class={["home-chain__orb", "home-chain__ink--#{@scene.orb.ink}"]}
      aria-hidden="true"
      style={"--x: #{@scene.orb.x}; --y: #{@scene.orb.y}; --size: #{2 * @scene.orb.r}; --level: #{@scene.orb.conviction}"}
    >
    </span>
    <span
      :for={take <- @scene.autotakes}
      class="home-chain__end"
      data-running={take.running && "true"}
      aria-hidden="true"
      style={"--x: #{take.x}; --y: #{take.y}; --size: #{2 * take.r}"}
    >
    </span>
    """
  end

  # The chain's canvas as a still picture, each card opening the chain's page at
  # that node, each Series' line through its market's closes once read.
  defp picture(chain, series_closes) do
    ChainPicture.picture(chain,
      hidden: [],
      layers: [],
      closes: series_closes.value || %{},
      select: &{:navigate, ~p"/chains/#{chain.id}?#{[node: &1]}"}
    )
  end

  # The newest public chains: the first read whole, the rest as tiles.
  defp read(socket) do
    socket =
      Read.now(socket, :chains, :everyone, fn ->
        with {:ok, page} <-
               Research.list_public_chains(page: [limit: @shown, count: true], load: @tile) do
          newest(page.results, page.count || length(page.results))
        end
      end)

    case socket.assigns.chains.value do
      %{chain: chain} -> read_series(socket, ChainPicture.spans(chain))
      nil -> socket
    end
  end

  # The first chain's Series' markets' last price each day along their lines,
  # read after the page connects: each line already stands from its start price
  # to its latest, so nothing moves while it reads, and it keeps the closes it
  # has until the new ones land.
  defp read_series(socket, []), do: socket

  defp read_series(socket, spans),
    do: Read.start(socket, :series_closes, :everyone, fn -> MarketPrice.series_closes(spans) end)

  defp newest([], _total), do: {:ok, nil}

  defp newest([first | others], total) do
    with {:ok, chain} <- Research.get_chain_for_display(first.id, actor: nil, load: @tile),
         do: {:ok, chain && %{chain: chain, others: others, total: total}}
  end

  defp read_lake(socket) do
    slice = Slice.at(:day, DateTime.utc_now())
    Read.now(socket, :lake, slice.starts_at, fn -> Lake.counts(slice, nil) end)
  end
end
