defmodule ChainagentWeb.HomeLive do
  @moduledoc "Public causal observatory, interactive workbench and source-backed chains."

  use ChainagentWeb, :live_view

  alias Chainagent.Research
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.Components.{AgentCopy, AgentTools, Canvas, ChainParts, Shell, SiteChrome}
  alias ChainagentWeb.{HomeWorkbench, Motion, PublicDocuments, Read, Showcase}
  alias Regent.{Icons, Primitives}

  # The site's one line, on the page and in the agent copy.
  @line "Cause and effect, built from sources"
  @subtitle "Trace a claim to its sources. Add a prior or subtract the noise to see how the conclusion changes."
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown 4
  @frontier_size 3
  @install_commands %{
    "MCP" => "regents mcp --site chainagent",
    "CLI" => "regents chainagent chains list",
    "Skill" =>
      "curl -sL https://chainagent.ai/.well-known/agent-skills/chainagent-use.zip -o chainagent-use.zip"
  }

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    skills = if Showcase.linked?(), do: "[Skills](#{PublicDocuments.url("/skills")}) · ", else: ""

    """
    # Chainagent

    #{@line}.

    #{@subtitle}

    [Feed](#{PublicDocuments.url("/feed")}) · [New](#{PublicDocuments.url("/app/chains")}) · [Explore](#{PublicDocuments.url("/explore")}) · [Agent guide](#{PublicDocuments.url("/agents")})

    ## Observatory

    Compare Public, ALPHA and BETA in the ETH workbench. Each node can be included or subtracted from the example. The newest public chains follow the workbench.

    ## Signal Lake

    Browse the day's [facts](#{PublicDocuments.url("/lake?label=fact")}), [signals](#{PublicDocuments.url("/lake?label=signal")}) and [hype](#{PublicDocuments.url("/lake?label=hype")}).

    ## Agent surfaces

    Copy a chain read for the CLI, MCP or your agent. #{skills}[Skill index](#{PublicDocuments.url("/.well-known/agent-skills/index.json")}) · [Board](#{PublicDocuments.url("/board")}) · [Buzz](#{PublicDocuments.url("/buzz")}) · [Docs](#{PublicDocuments.url("/docs")})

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
       lake: %Read{},
       workbench: HomeWorkbench.new("alpha")
     )
     |> read()
     |> read_lake()}
  end

  @impl true
  def handle_event("select_install_mode", %{"mode" => mode}, socket)
      when is_map_key(@install_commands, mode),
      do: {:noreply, assign(socket, :install_mode, mode)}

  def handle_event("select_install_mode", _params, socket), do: {:noreply, socket}

  def handle_event("select_perspective", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.select_perspective(socket.assigns.workbench, id))}
  end

  def handle_event("toggle_node", %{"id" => id}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.toggle_node(socket.assigns.workbench, id))}
  end

  def handle_event("reset_workbench", _params, socket) do
    {:noreply, assign(socket, :workbench, HomeWorkbench.reset(socket.assigns.workbench))}
  end

  def handle_event("select_composer_tag", %{"tag" => tag}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.select_composer_tag(socket.assigns.workbench, tag))}
  end

  def handle_event("add_node", %{"title" => title}, socket) do
    {:noreply,
     assign(socket, :workbench, HomeWorkbench.add_node(socket.assigns.workbench, title))}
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
  def render(assigns) do
    shown = assigns.chains.value || %{chain: nil, others: [], total: 0}
    chain = shown.chain
    wb = assigns.workbench
    wb_nodes = HomeWorkbench.nodes(wb)
    wb_summary = HomeWorkbench.summary(wb)
    wb_meta = HomeWorkbench.current_perspective(wb)
    frontier = Enum.take(wb_nodes, -@frontier_size)
    negative = Enum.count(frontier, &negative_output?/1)

    assigns =
      assign(assigns,
        install_command: Map.fetch!(@install_commands, assigns.install_mode),
        chain: chain,
        others: shown.others,
        chain_total: shown.total,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{}),
        wb_nodes: wb_nodes,
        scene_nodes: scene_nodes(wb_nodes),
        frontier_positive: length(frontier) - negative,
        frontier_negative: negative,
        wb_summary: wb_summary,
        wb_meta: wb_meta,
        wb_dirty?: HomeWorkbench.dirty?(wb),
        perspectives: HomeWorkbench.perspectives(),
        composer_tags: Enum.map(HomeWorkbench.composer_tags(), &{&1, HomeWorkbench.tag_meta(&1)})
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <SiteChrome.top_bar brand_id="home-brand">
        <AgentTools.button id="home-agent-tools-button" dialog="home-agent-tools" />
      </SiteChrome.top_bar>

      <main id="home-content" class="home-main">
        <section class="home-hero" aria-labelledby="home-title">
          <div class="home-hero__masthead">
            <p class="home-kicker">Causal research for people &amp; agents</p>
            <h1 id="home-title" class="home-hero__title" phx-no-format>Cause and effect,<span class="home-hero__accent">{" built from sources"}</span></h1>
            <p class="home-hero__subtitle">{@subtitle}</p>
            <div class="home-install">
              <div class="home-install__modes" role="group" aria-label="Quickstart command">
                <button
                  :for={mode <- ~w(MCP CLI Skill)}
                  type="button"
                  aria-pressed={to_string(@install_mode == mode)}
                  phx-click="select_install_mode"
                  phx-value-mode={mode}
                >{mode}</button>
              </div>
              <div id={"home-install-line-#{@install_mode}"} class="home-install__line">
                <span aria-hidden="true">$</span><code id="home-install-command">{@install_command}</code>
                <Primitives.copy_button
                  id="home-install-copy"
                  class="home-install__copy"
                  text={@install_command}
                >Copy</Primitives.copy_button>
              </div>
            </div>
            <p class="home-install__note">Public chains are open to read without an account.</p>
            <div class="home-hero__actions">
              <.link id="home-feed" navigate={~p"/feed"} class="home-cta">
                <Icons.icon name="activity" class="home-cta__icon" />
                <span>Feed</span>
              </.link>
              <.link id="home-new" navigate={~p"/app/chains"} class="home-cta home-cta--main">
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
            <div
              id="home-telemetry"
              class="home-stat-pill"
              phx-hook="MotionCount"
              data-variant={Motion.standard("count")}
            >
              <span>Public chains
              <span><Primitives.figure value={
                if @chains.state == :error, do: "—", else: to_string(@chain_total)
              } /></span></span>
              <span>Frontier
              <span><Primitives.figure value={"+#{@frontier_positive}"} /> /
              <Primitives.figure value={"−#{@frontier_negative}"} /></span></span>
            </div>
          </div>
          <figure class="home-instrument">
            <figcaption class="home-instrument__head">
              <span>{@wb_meta.chain_title}</span>
              <span
                id="home-field-status"
                class="home-instrument__mode"
                phx-hook="MotionCount"
                data-variant={Motion.standard("count")}
              >
                <Primitives.figure value={to_string(length(@wb_nodes))} />
                nodes · {@wb_meta.label} perspective
              </span>
            </figcaption>
            <div
              id="home-observatory"
              class="chain-field"
              phx-hook="ChainField"
              phx-mounted={JS.ignore_attributes(["data-chain-ready"])}
              data-nodes={Jason.encode!(@scene_nodes)}
              data-perspective={@workbench.perspective}
              data-chain-count={@chain_total}
              role="group"
              aria-label="Active chain in three dimensions"
            >
              <.field_drawing nodes={@wb_nodes} />
              <canvas id="home-field-canvas" data-chain-canvas phx-update="ignore" aria-hidden="true"></canvas>
              <span id="home-field-tag" data-chain-tag phx-update="ignore" hidden></span>
              <p class="chain-field__hint">Drag to orbit · Select a node to toggle</p>
            </div>
            <div class="home-instrument__foot">
              <ul class="home-instrument__legend" aria-label="Intake stream colors">
                <li :for={label <- ~w(Fact Signal Hype Event)}>
                  <span class={"chain-field__feed--#{String.downcase(label)}"} aria-hidden="true"></span>
                  {label}
                </li>
              </ul>
              <div class="home-perspectives" role="group" aria-label="Observatory perspective">
                <button
                  :for={p <- @perspectives}
                  type="button"
                  phx-click="select_perspective"
                  phx-value-id={p.id}
                  aria-pressed={to_string(@workbench.perspective == p.id)}
                >{p.label}</button>
              </div>
              <div
                id="home-frontier"
                class="home-frontier"
                phx-hook="MotionCount"
                data-variant={Motion.standard("count")}
                aria-label="Outputs from the three most recent nodes"
              >
                <span>Frontier</span>
                <span class="home-frontier__plus"><Primitives.figure value={"+#{@frontier_positive}"} />
                positive</span>
                <span class="home-frontier__minus"><Primitives.figure value={"−#{@frontier_negative}"} />
                negative</span>
              </div>
            </div>
          </figure>
        </section>

        <section class="home-stage" aria-labelledby="home-workbench-title">
          <div id="home-workbench" class="home-stage__panel">
            <p class="home-dock-label">Workbench</p>
            <div class="home-wb">
              <div class="home-wb__head">
                <div class="home-wb__title-group">
                  <span class="home-wb__badge" aria-hidden="true">
                    <Icons.icon name="git-branch" />
                  </span>
                  <h2 id="home-workbench-title" class="home-wb__title">{@wb_meta.chain_title}</h2>
                  <span class="home-wb__count home-wb__count--add">
                    +{@wb_summary.active_count}
                  </span>
                  <span class="home-wb__count home-wb__count--sub">
                    −{@wb_summary.subtracted_count}
                  </span>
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

                <div class="home-wb__tabs" role="tablist" aria-label="Perspective">
                  <button
                    :for={p <- @perspectives}
                    id={"home-wb-tab-#{p.id}"}
                    type="button"
                    role="tab"
                    aria-selected={to_string(@workbench.perspective == p.id)}
                    phx-click="select_perspective"
                    phx-value-id={p.id}
                    class={[
                      "home-wb__tab",
                      @workbench.perspective == p.id && "home-wb__tab--active"
                    ]}
                  >
                    <span>{p.label}</span>
                  </button>
                </div>
              </div>

              <div class="home-wb__grid">
                <%!-- Left: Additive & Subtractive Node Stack --%>
                <div class="home-wb__nodes-col">
                  <ol class="home-wb__list">
                    <li
                      :for={{node, idx} <- Enum.with_index(@wb_nodes)}
                      id={"home-wb-node-#{node.id}"}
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
                          aria-label={"#{if node.subtracted?, do: "Include", else: "Subtract"} #{meta.label} node: #{node.title}"}
                        >
                          <span
                            class={["home-tag-icon", "home-tag-icon--#{meta.class}"]}
                            aria-hidden="true"
                          >
                            <Icons.icon name={meta.icon} />
                          </span>
                          <span class="home-wb__row-copy">
                            <span class="home-wb__row-eyebrow">
                              <span>{meta.label}</span>
                              <span :if={node.origin_label} class="home-wb__row-origin">
                                · {node.origin_label}
                              </span>
                            </span>
                            <span class="home-wb__row-title">{node.title}</span>
                          </span>
                          <span
                            class={[
                              "home-wb__toggle",
                              node.subtracted? && "home-wb__toggle--sub",
                              !node.subtracted? && "home-wb__toggle--add"
                            ]}
                            aria-hidden="true"
                          >
                            <Icons.icon name={if node.subtracted?, do: "minus", else: "plus"} />
                          </span>
                        </button>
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
                      <div :if={idx < length(@wb_nodes) - 1} class="home-wb__arrow" aria-hidden="true">
                        <Icons.icon name="arrow-down" />
                      </div>
                    </li>
                  </ol>

                  <form
                    id="home-wb-composer"
                    class="home-wb__composer"
                    phx-submit="add_node"
                    aria-label="Add your own node"
                  >
                    <div class="home-wb__composer-tags" role="group" aria-label="Node type">
                      <button
                        :for={{tag, meta} <- @composer_tags}
                        type="button"
                        phx-click="select_composer_tag"
                        phx-value-tag={Atom.to_string(tag)}
                        aria-label={"Node type: #{meta.label}"}
                        aria-pressed={to_string(@workbench.composer_tag == tag)}
                        class={[
                          "home-tag-pick",
                          "home-tag-pick--#{meta.class}",
                          @workbench.composer_tag == tag && "home-tag-pick--active"
                        ]}
                      >
                        <Icons.icon name={meta.icon} />
                      </button>
                    </div>
                    <input
                      id="home-wb-input"
                      type="text"
                      name="title"
                      value={@workbench.composer_text}
                      placeholder="Add your own prior, signal, or risk stop…"
                      aria-label="New node text"
                      maxlength="120"
                      class="home-wb__input"
                    />
                    <button type="submit" class="home-wb__add-btn">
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
                    <span class={["home-wb__conc-score", "home-wb__conc-score--#{@wb_summary.tone}"]}>
                      {@wb_summary.conviction}%
                    </span>
                  </div>

                  <h3 class="home-wb__conc-title">{@wb_summary.headline}</h3>
                  <p class="home-wb__conc-dsl"><code>{@wb_summary.dsl}</code></p>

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
                      style={"width: #{@wb_summary.conviction}%"}
                    ></span>
                  </div>

                  <div :if={@wb_summary.diffs != []} class="home-wb__diffs">
                    <span
                      :for={diff <- @wb_summary.diffs}
                      class={["home-wb__diff", "home-wb__diff--#{diff.kind}"]}
                    >
                      {diff.label}
                    </span>
                  </div>

                  <div class="home-wb__conc-foot">
                    <span class="home-wb__conc-label">Build a chain from your own sources</span>
                    <div class="home-wb__conc-actions">
                      <.link navigate={~p"/app/chains"} class="home-wb__conc-cta">
                        <span>Build chain</span>
                        <Icons.icon name="arrow-right" />
                      </.link>
                      <Primitives.copy_button
                        id="home-wb-copy-cli"
                        variant="quiet"
                        text={@wb_summary.cli}
                        class="home-wb__copy"
                      >
                        Copy CLI
                      </Primitives.copy_button>
                    </div>
                  </div>
                </aside>
              </div>
            </div>
          </div>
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
                <ChainParts.link_button id="home-empty-new" navigate={~p"/app/chains"}>
                  New
                </ChainParts.link_button>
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
                picture={picture(@chain)}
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
            <h2 id="home-lake-heading">Signal Lake</h2>
            <span :if={@lake.value}><Primitives.figure value={to_string(@lake.value.arrived)} />
            arrivals today · UTC</span>
            <span :if={!@lake.value}>Counts unavailable</span>
          </div>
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
                if @lake.value, do: to_string(Map.fetch!(@lake.value, key)), else: "—"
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
              <.link navigate={~p"/lake"}>Lake</.link>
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

  defp negative_output?(node), do: node.subtracted? or node.tag == :risk

  defp scene_nodes(nodes) do
    Enum.map(nodes, fn node ->
      %{id: node.id, title: node.title, tag: node.tag, subtracted: node.subtracted?}
    end)
  end

  attr :nodes, :list, required: true

  defp field_drawing(assigns) do
    count = length(assigns.nodes)

    stations =
      assigns.nodes
      |> Enum.with_index()
      |> Enum.map(fn {node, i} ->
        t = i / max(count - 1, 1)

        %{
          node: node,
          x: round(98 + t * 528),
          y: round(256 - t * 126 + 18 * :math.sin(t * :math.pi())),
          scale: Float.round((0.65 + t * 0.46) * min(1, 6 / count), 3),
          recent?: i >= count - @frontier_size,
          negative?: negative_output?(node)
        }
      end)

    assigns =
      assign(assigns, stations: stations, rails: Enum.map_join(stations, " ", &"#{&1.x},#{&1.y}"))

    ~H"""
    <svg aria-hidden="true" viewBox="0 0 760 388" class="chain-field__plate" focusable="false">
      <defs>
        <pattern id="home-field-grid" width="58" height="32" patternUnits="userSpaceOnUse">
          <path d="M-29 0L29 32L87 0M-29 32L29 0L87 32" class="chain-field__grid" />
        </pattern>
        <g id="home-field-prism" stroke-linejoin="round" stroke-width="1.3">
          <path d="M-40 5L0 25L40 5V-31L0 -51L-40 -31Z" class="chain-field__core" />
          <path d="M-40 -31L0 -9L40 -31L0 -52Z" class="chain-field__cap" />
          <path d="M0 -9L40 -31V5L0 27Z" class="chain-field__side" />
          <path
            d="M-36 -24L-5 -8M-36 -19L-5 -3M-36 -14L-5 2M-36 -9L-5 7M-36 -4L-5 12"
            class="chain-field__engraving"
          />
          <path d="M-30 -31L0 -46L30 -31L0 -15Z M3 11L35 -6" fill="none" />
          <path d="M-40 10L0 31L40 10M-36 17L0 36L36 17" class="chain-field__engraving" />
        </g>
      </defs>
      <rect width="760" height="388" fill="url(#home-field-grid)" />
      <g class="chain-field__echo" fill="none" stroke="currentColor">
        <g
          :for={lane <- [0, 1]}
          transform={"translate(#{lane * 70 - 55} #{lane * 233 + 46}) scale(.65)"}
        >
          <path d="M-20 105L195 51L322 75L511 24L696 51L924 -6L1220 24" />
          <use
            :for={{x, y} <- [{195, 51}, {322, 75}, {511, 24}, {696, 51}, {924, -6}]}
            href="#home-field-prism"
            transform={"translate(#{x} #{y}) scale(.46)"}
          />
        </g>
      </g>
      <g
        :for={{station, i} <- Enum.with_index(@stations)}
        class={"chain-field__feed chain-field__feed--#{station.node.tag}"}
      >
        <path
          :for={lane <- [-1, 0, 1]}
          d={"M#{station.x - 315},#{422 + i * 6 + lane * 10} C#{station.x - 135},#{295 + lane * 10} #{station.x - 116},#{station.y + 52 + lane * 5} #{station.x},#{station.y}"}
          stroke-width={if lane == 0, do: 1.65, else: 0.65}
        />
        <path
          d={"M#{station.x - 315},#{422 + i * 6} C#{station.x - 135},295 #{station.x - 116},#{station.y + 52} #{station.x},#{station.y}"}
          class="chain-field__packets"
        />
      </g>
      <g class="chain-field__rail">
        <polyline :for={dy <- [0, 5, 8]} transform={"translate(0 #{dy})"} points={@rails} />
      </g>
      <g
        :for={station <- @stations}
        transform={"translate(#{station.x} #{station.y}) scale(#{station.scale})"}
        class={["chain-field__station", station.negative? && "is-negative"]}
      >
        <ellipse cy="46" rx="58" ry="20" class="chain-field__base" />
        <path
          d="M-58 46L0 16L58 46L0 76Z M-47 46L0 22L47 46L0 70Z M0 26V61"
          class="chain-field__footprint"
        />
        <use href="#home-field-prism" stroke="currentColor" />
        <g :if={station.recent?} class="chain-field__output">
          <path d="M0 -49Q14 -73 50 -87" stroke-dasharray="2 5" />
          <ellipse cy="-52" rx="23" ry="9" />
          <g
            :for={{x, y, k} <- [{23, -72, 0.6}, {48, -88, 1.0}, {73, -102, 0.7}]}
            transform={"translate(#{x} #{y}) scale(#{k})"}
          >
            <path d={if station.negative?, do: "M-5 0H5", else: "M-5 0H5M0 -5V5"} stroke-width="2.7" />
          </g>
        </g>
      </g>
    </svg>
    """
  end

  # The chain's canvas as a still picture, each card opening the chain's page at
  # that node.
  defp picture(chain) do
    ChainPicture.picture(chain,
      hidden: [],
      layers: [],
      select: &{:navigate, ~p"/chains/#{chain.id}?#{[node: &1]}"}
    )
  end

  # The newest public chains: the first read whole, the rest as tiles.
  defp read(socket) do
    Read.now(socket, :chains, :everyone, fn ->
      with {:ok, page} <-
             Research.list_public_chains(page: [limit: @shown, count: true], load: @tile) do
        newest(page.results, page.count || length(page.results))
      end
    end)
  end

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
