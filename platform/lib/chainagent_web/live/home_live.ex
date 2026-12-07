defmodule ChainagentWeb.HomeLive do
  @moduledoc "Public homepage: the journey through a Chain, the demo and source-backed chains."

  use ChainagentWeb, :live_view

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{Lake, MarketPrice, Slice, TakeScaffold}
  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.Components.{AgentCopy, AgentTools, Canvas, ChainParts, HomePicture}
  alias ChainagentWeb.Components.{Shell, SiteChrome, TakeWorkbench, Tour}

  @tour [
    %{
      target: "#home-feed",
      title: "Feed",
      text:
        "Follow published Takes, public C&E Chains, source lookups, and incoming evidence in one stream."
    },
    %{
      target: "#home-new",
      title: "New Claim",
      text:
        "Draft a new claim from plain English or dated sources and publish your Cause & Effect Chain."
    },
    %{
      target: "#home-agent-native",
      title: "Agent-native",
      text:
        "Open WebMCP, MCP, or CLI setup modals for copyable agent prompts and packages, or jump to GitHub and the Agent guide."
    },
    %{
      target: "#home-journey-stage",
      title: "How it works",
      text:
        "Scroll through how dated signals flow into a thesis conviction score and an Autotake."
    },
    %{
      target: "#home-incoming",
      title: "Your call",
      text:
        "Try a live chain here: mark incoming items as supporting or disputing and watch conviction move."
    }
  ]
  alias ChainagentWeb.{HomeWorkbench, Motion, PublicDocuments, Read, Showcase}
  alias Regent.{Icons, Primitives}

  # The site's one line, on the page and in the agent copy.
  @line "Build a cause & effect chain."
  @subtitle "Your chains are a factory for filtering signal into takes and alpha on the market."
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown 4
  @install_modes ~w(MCP HTTP Skill)
  @views ~w(simple detailed)
  @sides %{"supports" => :supports, "disputes" => :disputes, "skip" => :skip}

  defp quickstart("MCP"), do: PublicDocuments.url("/mcp/research")
  defp quickstart("HTTP"), do: "curl -fsS '#{PublicDocuments.url("/api/v1/chains")}'"

  defp quickstart("Skill"),
    do: PublicDocuments.url("/.well-known/agent-skills/chainagent-use/SKILL.md")

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    skills = if Showcase.linked?(), do: "[Skills](#{PublicDocuments.url("/skills")}) · ", else: ""

    """
    # Chainagent

    #{@line}

    #{@subtitle}

    [Feed](#{PublicDocuments.url("/feed")}) · [New Claim](#{PublicDocuments.url("/app/chains")})

    ## Agent-native

    Agents can use Chainagent over [WebMCP](#{PublicDocuments.url("/capabilities.json")}), [MCP](#{PublicDocuments.url("/docs/mcp")}), or [CLI](#{PublicDocuments.url("/agents.md")}). [GitHub](#{SiteChrome.repository_url()}) · [Agent guide](#{PublicDocuments.url("/agents")})

    ## Cause & Effect Chain

    #{Enum.map_join(chapters(), "\n\n", &"**#{&1.title}.** #{&1.body}")}

    ## Your call

    Choose a C&E Chain, then say whether each incoming item supports or disputes it, skip it, or press Agent Takes to play the call an agent made on that item, with how sure it was. Switch any node off or on, weigh its importance, and watch the thesis' conviction and the running Autotake follow.

    ## Build from plain English

    Write any situation in plain English or pick one of the three ready-made Cause & Effect Chains to view its dated causal flow, affected prediction markets, affected onchain tokens, and live data feeds, then save a version to your account.

    ## Why Cause & Effect Chains exist

    #{why_lead()}

    #{Enum.map_join(why_cards(), "\n\n", fn card -> "**#{card.title}.** #{card.body} [#{card.link}](#{PublicDocuments.url(card.path)})" end)}

    ## Public Cause & Effect Chains

    The latest public claim comes first, with its sources and the steps that connect them. [Browse the Feed](#{PublicDocuments.url("/feed")}) or [compare Takes on the Board](#{PublicDocuments.url("/board")}).

    ## Input Lake

    Browse the day's [facts](#{PublicDocuments.url("/lake?label=fact")}), [signals](#{PublicDocuments.url("/lake?label=signal")}) and [hype](#{PublicDocuments.url("/lake?label=hype")}), or choose public and private feeds in [Data Inventory](#{PublicDocuments.url("/inventory")}).

    ## Agent surfaces

    Follow the [Chainagent MCP setup guide](#{PublicDocuments.url("/docs/mcp")}) or add [public documentation MCP](#{PublicDocuments.url("/mcp/docs")}) to your client, or [read public C&E Chains over HTTP](#{PublicDocuments.url("/api/v1/chains")}). #{skills}[Skill index](#{PublicDocuments.url("/.well-known/agent-skills/index.json")}) · [Data Inventory](#{PublicDocuments.url("/inventory")}) · [Board](#{PublicDocuments.url("/board")}) · [Buzz](#{PublicDocuments.url("/buzz")}) · [Docs](#{PublicDocuments.url("/docs")})

    #{SiteChrome.site_footer_credit()}
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chainagent.PubSub, "research:public_chains")
      Phoenix.PubSub.subscribe(Chainagent.PubSub, "research:lake")
    end

    default_take = hd(TakeScaffold.starters()).take
    scaffold = TakeScaffold.build(default_take, include_db_markets?: true)

    {:ok,
     socket
     |> assign(PublicDocuments.page("/"))
     |> assign(
       install_mode: "MCP",
       subtitle: @subtitle,
       chains: %Read{},
       series_closes: %Read{},
       lake: %Read{},
       workbench: HomeWorkbench.new(Date.utc_today()),
       agent_call: nil,
       view: "simple",
       chapters: chapters(),
       take_text: default_take,
       scaffold: scaffold,
       excluded_steps: MapSet.new(),
       save_notice: nil
     )
     |> assign_journey()
     |> read()
     |> read_lake()}
  end

  @impl true
  def handle_event("select_install_mode", %{"mode" => mode}, socket)
      when mode in @install_modes,
      do: {:noreply, assign(socket, :install_mode, mode)}

  def handle_event("select_install_mode", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_node", %{"id" => id}, socket) do
    {:noreply, assign_demo(socket, HomeWorkbench.toggle_node(socket.assigns.workbench, id))}
  end

  def handle_event("select_chain", %{"id" => id}, socket) do
    {:noreply, assign_demo(socket, HomeWorkbench.select_chain(socket.assigns.workbench, id))}
  end

  def handle_event("reset_workbench", _params, socket) do
    {:noreply, assign_demo(socket, HomeWorkbench.reset(socket.assigns.workbench))}
  end

  def handle_event("set_view", %{"value" => view}, socket) when view in @views,
    do: {:noreply, assign(socket, :view, view)}

  def handle_event("take", %{"side" => side}, socket) when is_map_key(@sides, side) do
    {:noreply,
     assign_demo(socket, HomeWorkbench.take(socket.assigns.workbench, Map.fetch!(@sides, side)))}
  end

  # The agent's saved call on the head item, played as a take on its side.
  def handle_event("agent_take", _params, socket) do
    workbench = socket.assigns.workbench

    case HomeWorkbench.incoming(workbench) do
      nil ->
        {:noreply, socket}

      item ->
        {:noreply,
         assign_demo(socket, HomeWorkbench.take(workbench, item.agent.side), item.agent)}
    end
  end

  def handle_event("set_importance", %{"id" => id, "importance" => raw}, socket) do
    case Integer.parse(raw) do
      {value, ""} ->
        {:noreply,
         assign_demo(socket, HomeWorkbench.set_importance(socket.assigns.workbench, id, value))}

      _other ->
        {:noreply, socket}
    end
  end

  def handle_event("remove_custom_node", %{"id" => id}, socket) do
    {:noreply,
     assign_demo(socket, HomeWorkbench.remove_custom_node(socket.assigns.workbench, id))}
  end

  def handle_event("type_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)
    {:noreply, assign(socket, take_text: clean, save_notice: nil)}
  end

  def handle_event("scaffold_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)

    if TakeScaffold.normalized_length(clean) < 5 do
      {:noreply,
       assign(socket,
         take_text: clean,
         save_notice: "Write at least a short sentence (5+ characters) to create a C&E Chain."
       )}
    else
      scaffold = TakeScaffold.build(clean, include_db_markets?: true)

      {:noreply,
       socket
       |> assign(
         take_text: clean,
         scaffold: scaffold,
         excluded_steps: MapSet.new(),
         save_notice: nil
       )
       |> push_event("workbench-created", %{id: "home-workbench"})}
    end
  end

  def handle_event("pick_starter", %{"id" => id}, socket) do
    text = TakeScaffold.starter_text(id)
    scaffold = TakeScaffold.build(text, include_db_markets?: true)

    {:noreply,
     assign(socket,
       take_text: text,
       scaffold: scaffold,
       excluded_steps: MapSet.new(),
       save_notice: nil
     )}
  end

  def handle_event("toggle_scaffold_step", %{"id" => id}, socket) do
    excluded = socket.assigns.excluded_steps

    next =
      if MapSet.member?(excluded, id),
        do: MapSet.delete(excluded, id),
        else: MapSet.put(excluded, id)

    {:noreply, assign(socket, :excluded_steps, next)}
  end

  def handle_event("reset_scaffold_steps", _params, socket),
    do: {:noreply, assign(socket, :excluded_steps, MapSet.new())}

  def handle_event("save_scaffold_chain", _params, socket) do
    view = TakeScaffold.apply_exclusions(socket.assigns.scaffold, socket.assigns.excluded_steps)

    cond do
      is_nil(human_actor(socket)) ->
        {:noreply, assign(socket, :save_notice, "Sign in to save this Cause & Effect Chain.")}

      not TakeScaffold.same_input?(socket.assigns.take_text, socket.assigns.scaffold) ->
        {:noreply,
         assign(socket, :save_notice, "Click Create and view first to build this C&E Chain.")}

      view.active_steps == 0 ->
        {:noreply,
         assign(socket, :save_notice, "Keep at least one causal step active before saving.")}

      true ->
        case TakeScaffold.persist_chain(
               socket.assigns.scaffold,
               human_actor(socket),
               socket.assigns.excluded_steps
             ) do
          {:ok, chain} ->
            {:noreply, push_navigate(socket, to: ~p"/chains/#{chain.id}")}

          {:error, _reason} ->
            {:noreply,
             assign(socket, :save_notice, "That C&E Chain could not be saved. Try again.")}
        end
    end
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
    feeders = HomeWorkbench.feeding_chains(wb)
    core = HomeWorkbench.nodes(wb)

    tabs = [
      %{
        id: "core",
        title: "ETH L2 & ETF",
        label: HomeWorkbench.chain_label("core"),
        badge: "#{Enum.count(core, &(not &1.subtracted?))}/#{length(core)}"
      }
      | Enum.map(feeders, &Map.put(&1, :badge, HomeWorkbench.signed_impact(&1.impact)))
    ]

    picture = HomePicture.build(wb)
    scaffold_view = TakeScaffold.apply_exclusions(assigns.scaffold, assigns.excluded_steps)

    assigns =
      assign(assigns,
        install_modes: @install_modes,
        install_command: quickstart(assigns.install_mode),
        chain: chain,
        others: shown.others,
        chain_total: shown.total,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{}),
        tabs: tabs,
        picture: picture,
        incoming: HomeWorkbench.incoming(wb),
        chain_label: HomeWorkbench.chain_label(wb.selected_chain),
        scaffold_view: scaffold_view,
        signed_in?: assigns.account_control.kind in [:signed_in, :preview],
        tour: @tour
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <SiteChrome.top_bar brand_id="home-brand">
        <Shell.account_control account_control={@account_control} menu={false} href={~p"/account"} />
      </SiteChrome.top_bar>

      <main id="home-content" class="home-main">
        <section class="home-hero" aria-labelledby="home-title">
          <div class="home-hero__masthead">
            <p class="home-kicker">Causal research for people &amp; agents</p>
            <h1 id="home-title" class="home-hero__title" phx-no-format>Build a <span class="home-hero__accent">cause &amp; effect chain.</span></h1>
            <p class="home-hero__subtitle">{@subtitle}</p>
            <div class="home-hero__actions">
              <.link id="home-feed" navigate={~p"/feed"} class="home-cta home-cta--main">
                <Icons.icon name="activity" class="home-cta__icon" />
                <span>Feed</span>
              </.link>
              <.link id="home-new" navigate={~p"/app/chains"} class="home-cta">
                <Icons.icon name="plus" class="home-cta__icon" />
                <span>New Claim</span>
              </.link>
              <Tour.start_button for="home-tour" />
            </div>
          </div>

          <aside
            id="home-agent-native"
            class="home-hero__agent"
            aria-labelledby="home-agent-native-title"
          >
            <div class="home-agent__head">
              <h2 id="home-agent-native-title" class="home-agent__title">Agent-native</h2>
              <span class="home-agent__count">{AgentTools.count()} tools</span>
            </div>

            <div class="home-agent__over">
              <p class="home-agent__lead">Agents can use Chainagent over:</p>
              <div class="home-agent__protocols" role="group" aria-label="Agent connection methods">
                <button
                  id="home-agent-webmcp"
                  type="button"
                  class="home-agent__protocol"
                  aria-haspopup="dialog"
                  aria-controls="home-agent-tools"
                  data-agent-tools-open
                >
                  WebMCP
                </button>
                <span class="home-agent__sep" aria-hidden="true">|</span>
                <button
                  id="home-agent-mcp"
                  type="button"
                  class="home-agent__protocol"
                  aria-haspopup="dialog"
                  aria-controls="home-agent-mcp-dialog"
                  data-agent-tools-open
                >
                  MCP
                </button>
                <span class="home-agent__sep" aria-hidden="true">|</span>
                <button
                  id="home-agent-cli"
                  type="button"
                  class="home-agent__protocol"
                  aria-haspopup="dialog"
                  aria-controls="home-agent-cli-dialog"
                  data-agent-tools-open
                >
                  CLI
                </button>
              </div>
              <p class="home-agent__hint">
                Open any surface for copyable agent setup text and package links.
              </p>
            </div>

            <div class="home-agent__actions">
              <a
                id="home-github"
                class="home-cta home-agent__github"
                href={SiteChrome.repository_url()}
                target="_blank"
                rel="noopener noreferrer"
              >
                <svg
                  class="home-cta__icon"
                  viewBox="0 0 24 24"
                  fill="currentColor"
                  aria-hidden="true"
                >
                  <path d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.53 1.032 1.53 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0 1 12 6.844a9.59 9.59 0 0 1 2.504.337c1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.02 10.02 0 0 0 22 12.017C22 6.484 17.522 2 12 2Z" />
                </svg>
                <span>GitHub</span>
                <Icons.icon name="arrow-up-right" class="home-cta__icon" />
              </a>
              <.link id="home-agents" navigate={~p"/agents"} class="home-cta home-agent__guide">
                <span>Agent guide</span>
                <Icons.icon name="arrow-right" class="home-cta__icon" />
              </.link>
            </div>
          </aside>
        </section>

        <section
          id="home-journey"
          class="home-journey"
          data-chapter="1"
          phx-hook="HomeJourney"
          phx-mounted={JS.ignore_attributes(["data-chapter", "data-scrub"])}
          aria-labelledby="home-journey-ch-1-title"
        >
          <div class="home-journey__chapters">
            <article
              :for={chapter <- @chapters}
              id={"home-journey-ch-#{chapter.n}"}
              class="home-journey__chapter"
              data-chapter={chapter.n}
            >
              <div class="home-journey__copy">
                <h2 id={"home-journey-ch-#{chapter.n}-title"}>{chapter.title}</h2>
                <p class="home-journey__body">{chapter.body}</p>
              </div>
            </article>
          </div>
          <div
            id="home-journey-stage"
            class="home-journey__stage"
            phx-update="ignore"
            inert
            aria-hidden="true"
          >
            <div class="home-journey__window">
              <div class="home-journey__camera">
                <HomePicture.picture id="home-journey-chain" picture={@journey} />
              </div>
            </div>
          </div>
        </section>

        <section
          id="home-demo"
          class="home-demo"
          phx-hook="HomeWorkbench"
          aria-labelledby="home-demo-title"
        >
          <header class="home-demo__head">
            <h2 id="home-demo-title">Your call</h2>
            <div class="home-demo__controls">
              <div
                id="home-demo-chains"
                class="home-demo__chains"
                role="tablist"
                aria-label="C&E Chains"
              >
                <button
                  :for={tab <- @tabs}
                  id={"home-demo-tab-#{tab.id}"}
                  role="tab"
                  type="button"
                  aria-controls="home-demo-panel"
                  aria-selected={to_string(@workbench.selected_chain == tab.id)}
                  tabindex={if @workbench.selected_chain == tab.id, do: 0, else: -1}
                  aria-label={"#{tab.title} · #{tab.badge}"}
                  phx-click="select_chain"
                  phx-value-id={tab.id}
                >
                  <span>{tab.label}</span>
                  <span class="home-demo__badge">{tab.badge}</span>
                </button>
              </div>
              <Primitives.segmented
                id="home-view"
                label="View"
                name="view"
                event="set_view"
                phx-hook="MotionTravel"
                options={[
                  %{value: "simple", label: "Simple"},
                  %{value: "detailed", label: "Detailed"}
                ]}
                value={@view}
              />
              <button
                id="home-reset"
                type="button"
                class="home-demo__reset"
                phx-click="reset_workbench"
              >
                <Icons.icon name="rotate-ccw" />
                <span>Reset</span>
              </button>
            </div>
          </header>

          <div
            id="home-demo-panel"
            class="home-demo__panel"
            role="tabpanel"
            aria-labelledby={"home-demo-tab-#{@workbench.selected_chain}"}
          >
            <section id="home-incoming" class="home-incoming" aria-labelledby="home-incoming-title">
              <p class="home-incoming__head">
                <span id="home-incoming-title">Incoming</span>
                <span>{@chain_label}</span>
              </p>
              <%= if @incoming do %>
                <span class="home-incoming__stream" aria-hidden="true">
                  <span class="home-incoming__flow"></span>
                </span>
                <div id={"home-incoming-#{@incoming.id}"} class="home-incoming__item">
                  <p class="home-incoming__source">
                    <Icons.icon name={HomeWorkbench.tag_meta(@incoming.tag).icon} />
                    <span>{@incoming.source}</span>
                    <span>Today</span>
                  </p>
                  <p class="home-incoming__text">{@incoming.text}</p>
                </div>
                <div class="home-incoming__actions">
                  <button
                    id="home-take-supports"
                    type="button"
                    class="home-incoming__take"
                    data-side="supports"
                    phx-click="take"
                    phx-value-side="supports"
                  >
                    <Icons.icon name="plus" />
                    <span>Supports</span>
                  </button>
                  <button
                    id="home-take-disputes"
                    type="button"
                    class="home-incoming__take"
                    data-side="disputes"
                    phx-click="take"
                    phx-value-side="disputes"
                  >
                    <Icons.icon name="minus" />
                    <span>Disputes</span>
                  </button>
                  <button
                    id="home-take-skip"
                    type="button"
                    class="home-incoming__take"
                    data-side="skip"
                    phx-click="take"
                    phx-value-side="skip"
                  >
                    <span>Skip</span>
                  </button>
                  <button
                    id="home-agent-take"
                    type="button"
                    class="home-incoming__take home-incoming__agent"
                    data-side="agent"
                    phx-click="agent_take"
                    aria-label="Agent Takes"
                  >
                    <span class="home-incoming__label">
                      <Icons.icon name="bot" /><span>Agent Takes</span>
                    </span>
                    <span :if={@agent_call} class="home-incoming__last">
                      <.agent_note call={@agent_call} />
                    </span>
                  </button>
                </div>
              <% else %>
                <div id="home-incoming-empty" class="home-incoming__item">
                  <p class="home-incoming__text">Queue empty</p>
                </div>
                <div class="home-incoming__actions">
                  <p :if={@agent_call} id="home-agent-last" class="home-incoming__last">
                    <.agent_note call={@agent_call} />
                  </p>
                  <button
                    id="home-deal"
                    type="button"
                    class="home-incoming__take"
                    phx-click="reset_workbench"
                  >
                    <Icons.icon name="rotate-ccw" />
                    <span>Deal again</span>
                  </button>
                </div>
              <% end %>
            </section>

            <HomePicture.picture id="home-demo-chain" picture={@picture} view={@view} />
            <p class="visually-hidden" role="status" aria-atomic="true">
              <span :if={@agent_call}>{call_sentence(@agent_call)}</span>
              Conviction {@picture.summary.conviction}%
            </p>
          </div>

          <footer class="home-demo__foot">
            <.link navigate={~p"/app/chains"} class="home-cta home-cta--main">
              <span>Build C&amp;E Chain</span>
              <Icons.icon name="arrow-right" class="home-cta__icon" />
            </.link>
            <Primitives.copy_button
              id="home-copy-query"
              variant="quiet"
              text={"curl -fsS '#{PublicDocuments.url("/api/v1/lake?label=fact")}'"}
              title="Copy a public Input Lake query for fact evidence"
            >
              Copy evidence query
            </Primitives.copy_button>
          </footer>
        </section>

        <section
          id="home-builder"
          class="home-section home-builder"
          aria-labelledby="home-builder-heading"
        >
          <div class="home-section__rail-head">
            <h2 id="home-builder-heading">Build from plain English</h2>
            <span class="home-why__eyebrow">Write any Take or open a ready-made C&amp;E Chain</span>
          </div>
          <TakeWorkbench.workbench
            id="home-workbench"
            take_text={@take_text}
            scaffold={@scaffold_view}
            signed_in?={@signed_in?}
            notice={@save_notice}
          />
        </section>

        <section id="home-why" class="home-section home-why" aria-labelledby="home-why-heading">
          <div class="home-section__rail-head">
            <h2 id="home-why-heading">Why Cause &amp; Effect Chains exist</h2>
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
            <h2 id="home-public-heading">Public Cause &amp; Effect Chains</h2>
            <span><Primitives.figure value={to_string(@chain_total)} /> published</span>
          </div>
          <Primitives.notice :if={@chains.state == :error} tone="error">
            The C&amp;E Chains couldn’t be loaded. Refresh the page to try again.
          </Primitives.notice>

          <div :if={@chains.state == :empty} class="home-card home-empty-card">
            <Primitives.empty_state id="home-empty" class="home-empty" title="No C&E Chains">
              Public Cause &amp; Effect Chains show here once someone publishes one.
              <:action>
                <div class="home-empty__actions">
                  <ChainParts.link_button id="home-empty-new" navigate={~p"/app/chains"}>
                    New Claim
                  </ChainParts.link_button>
                  <.link navigate={~p"/feed"} class="home-text-link">Browse sample Feed</.link>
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
              <.link navigate={~p"/feed"} class="home-text-link">All public C&amp;E Chains in Feed →</.link>
            </div>
            <ul
              id="home-tiles"
              class="home-tiles"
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
              Browse incoming sources by label to find evidence for a C&amp;E Chain.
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
              "MCP" ->
                "Anonymous read-only MCP at /mcp/research (no sign-in: chains_list, lake_list, sources_find, sources_get). For single-chain reads (chains_get) and workspace writes, connect a signed agent to /mcp."

              "HTTP" ->
                "Run this command to list public C&E Chains without an account."

              "Skill" ->
                "Give your agent this guide to using Chainagent."
            end}
            <a href="/api">API reference</a>
            · <a href="/docs/mcp">MCP setup</a>
          </p>
          <div class="home-surfaces__operation">
            <div>
              <h3>Browse public C&amp;E Chains (no sign-in · <code>/mcp/research</code>)</h3>
              <p>
                Exact anonymous <code>chains_list</code>
                read over public HTTP or <code>/mcp/research</code>.
              </p>
            </div>
            <AgentCopy.controls
              id="home-agent-copy"
              kind={:chains}
              record={%{}}
            />
          </div>
          <div :if={@chain} class="home-surfaces__operation">
            <div>
              <h3>Read the latest C&amp;E Chain (signed agent · <code>/mcp</code>)</h3>
              <p>{@chain.claim}</p>
            </div>
            <AgentCopy.controls
              id="home-agent-copy-signed"
              kind={:chain}
              record={@chain}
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
              <.link navigate={~p"/feed"}>Feed</.link>
              <.link navigate={~p"/board"}>Board</.link>
              <.link navigate={~p"/buzz"}>Buzz</.link>
              <.link navigate={~p"/lake"}>Public Lake</.link>
              <.link navigate={~p"/inventory"}>Data Inventory</.link>
              <.link navigate={~p"/app/chains"}>New Claim</.link>
            </nav>
          </div>
        </section>
      </main>

      <SiteChrome.footer>
        <:theme><Shell.theme_toggle id="footer-theme-control" /></:theme>
      </SiteChrome.footer>
      <AgentTools.dialog id="home-agent-tools" />
      <AgentTools.mcp_dialog id="home-agent-mcp-dialog" />
      <AgentTools.cli_dialog id="home-agent-cli-dialog" />
      <Tour.tour id="home-tour" name="home" steps={@tour} />
    </div>
    """
  end

  defp why_lead do
    "A feed puts verified filings, early signals and promotional claims in time order, burying the reasoning that connects them. A Cause & Effect Chain ties one claim to dated primary sources so people and agents can see what supports it, what challenges it and how conviction changes when an assumption breaks."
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
        link: "Open C&E Chain Studio",
        path: ~p"/app/chains"
      },
      %{
        eyebrow: "03 · Human + agent loop",
        icon: "workflow",
        title: "Research together across every surface",
        body:
          "Give your agent the same evidence through #{AgentTools.count()} WebMCP research tools, hosted MCP or the HTTP API. Paired agents can watch feeds around the clock, attach supporting or disputing C&E Chains, and test a thesis with paper portfolios and Buzz critiques.",
        link: "Compare Takes on the Board",
        path: ~p"/board"
      }
    ]
  end

  defp chapters do
    [
      %{
        n: 1,
        title: "Cause & Effect Chain",
        body:
          "A Cause & Effect Chain is your reasoning in time order. Events that happened and series still running, each one a block you can back or switch off."
      },
      %{
        n: 2,
        title: "Detail",
        body:
          "Open a block to see its source: the latest reading, the date, the weight and the side it takes."
      },
      %{
        n: 3,
        title: "Thesis",
        body:
          "Every block feeds one thesis. Conviction moves as evidence arrives and as you change your mind."
      },
      %{
        n: 4,
        title: "Autotake",
        body:
          "An Autotake acts on the thesis by rule: a paper strategy with a receipt for every trade."
      },
      %{
        n: 5,
        title: "Your call",
        body: "New information arrives. Say which side it takes, or let an agent take it."
      }
    ]
  end

  # The journey's stage draws the demo's seed once; nothing on it changes.
  defp assign_journey(socket),
    do: assign(socket, :journey, HomePicture.build(socket.assigns.workbench))

  # Every change to the demo goes through here. The agent's call shows only until
  # the visitor's next change, so any change but the agent's own clears it.
  defp assign_demo(socket, workbench, agent_call \\ nil),
    do: assign(socket, workbench: workbench, agent_call: agent_call)

  # The agent's call as the Incoming card words it: "Took Supports · 85%".
  defp agent_note(assigns) do
    ~H"""
    {if @call.side != :skip, do: "Took "}<span data-side={@call.side}>{call_word(@call.side)}</span>
    · {sure(@call)}%
    """
  end

  defp call_word(:supports), do: "Supports"
  defp call_word(:disputes), do: "Disputes"
  defp call_word(:skip), do: "Skipped"

  defp sure(call), do: round(call.confidence * 100)

  # The same call for the page's status line: "Agent took Supports, 85% sure."
  defp call_sentence(%{side: :skip} = call), do: "Agent skipped it, #{sure(call)}% sure."

  defp call_sentence(call),
    do: "Agent took #{call_word(call.side)}, #{sure(call)}% sure."

  defp human_actor(%{assigns: %{access_context: %{principal: {:human, account}}}}),
    do: Human.for_account(account)

  defp human_actor(_socket), do: nil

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
