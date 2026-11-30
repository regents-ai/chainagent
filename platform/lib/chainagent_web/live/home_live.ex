defmodule ChainagentWeb.HomeLive do
  @moduledoc """
  The public home page at `/`.

  Combines the crisp centered product cadence of `regents.sh/cloak` with
  Chainagent's interactive Additive & Subtractive Chain Composition workbench,
  live public chains (`#home-chain`, `#home-spine`, `#home-canvas`,
  `#home-recent`), live Signal Lake `Fact` / `Signal` / `Hype` breakdown, and
  agent CLI / MCP quickstarts.
  """

  use ChainagentWeb, :live_view

  alias Chainagent.{Autotake, Research}
  alias Chainagent.Research.{Lake, Slice}
  alias ChainagentWeb.Canvas.ChainPicture
  alias ChainagentWeb.Components.{AgentTools, Canvas, ChainParts}
  alias ChainagentWeb.{HomeWorkbench, Motion, PublicDocuments, Read}
  alias Regent.{Icons, Primitives}

  # The site's one line, on the page and in the agent copy.
  @line "Cause and effect, built from sources"
  @subtitle "Add or subtract public nodes to form your own take."
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown 4

  @cli_example """
  regents auth login --site chainagent
  regents chainagent lake list --label signal
  regents chainagent chains list
  """

  @mcp_example """
  # Connect any MCP client to https://chainagent.ai/mcp
  regents mcp --site chainagent
  """

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    """
    # Chainagent

    #{@line}.

    #{@subtitle}

    [Board](#{PublicDocuments.url("/board")}) · [Buzz](#{PublicDocuments.url("/buzz")}) · [Feed](#{PublicDocuments.url("/feed")}) · [New](#{PublicDocuments.url("/app/chains")}) · [Explore](#{PublicDocuments.url("/explore")}) · [Agent guide](#{PublicDocuments.url("/agents")})

    ## Three layers

    - **Signal Lake** (#{PublicDocuments.url("/lake")}): RSS, GitHub releases, and web-page streams scored across Fact, Signal, and Hype.
    - **Additive & Subtractive Chains** (#{PublicDocuments.url("/explore")}): Dated sources on a Spine and Canvas, with non-destructive supporting and disputing attachments.
    - **Autotake & Agent Surfaces** (#{PublicDocuments.url("/agents")}): Paper strategies, SHA-256 trade receipts, WebMCP tools, hosted `/mcp`, and `regents-cli`.

    © 2026 Regents Labs
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(PublicDocuments.page("/"))
     |> assign(
       line: @line,
       subtitle: @subtitle,
       chains: %Read{},
       metrics: %{
         chain_count: 0,
         take_count: 0,
         lake: %{arrived: 0, fact: 0, signal: 0, hype: 0}
       },
       workbench: HomeWorkbench.new("alpha"),
       cli_example: String.trim(@cli_example),
       mcp_example: String.trim(@mcp_example)
     )
     |> read()
     |> read_metrics()}
  end

  @impl true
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
  def handle_info({Read, :failed}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    shown = assigns.chains.value || %{chain: nil, others: [], total: 0}
    chain = shown.chain
    wb = assigns.workbench
    wb_nodes = HomeWorkbench.nodes(wb)
    wb_summary = HomeWorkbench.summary(wb)
    wb_meta = HomeWorkbench.current_perspective(wb)

    assigns =
      assign(assigns,
        chain: chain,
        others: shown.others,
        chain_total: shown.total,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{}),
        wb_nodes: wb_nodes,
        wb_summary: wb_summary,
        wb_meta: wb_meta,
        wb_dirty?: HomeWorkbench.dirty?(wb),
        perspectives: HomeWorkbench.perspectives(),
        composer_tags: Enum.map(HomeWorkbench.composer_tags(), &{&1, HomeWorkbench.tag_meta(&1)})
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <header class="home-bar">
        <div class="home-bar__left">
          <.link navigate={~p"/"} id="home-brand" class="home-bar__brand" aria-label="Chainagent home">
            <span class="shell-brand__mark" aria-hidden="true">
              <img class="shell-brand__mark-light" src={~p"/images/brand/mark-flat-light.svg"} alt="" />
              <img class="shell-brand__mark-dark" src={~p"/images/brand/mark-flat-dark.svg"} alt="" />
            </span>
            <span class="home-bar__name">Chainagent</span>
          </.link>
          <nav class="home-bar__nav" aria-label="Primary">
            <.link navigate={~p"/board"}>Board</.link>
            <.link navigate={~p"/explore"}>Chains</.link>
            <.link navigate={~p"/lake"}>Lake</.link>
            <.link navigate={~p"/feed"}>Feed</.link>
            <.link navigate={~p"/docs"}>Docs</.link>
          </nav>
        </div>
        <AgentTools.button id="home-agent-tools-button" dialog="home-agent-tools" />
      </header>

      <main id="home-content" class="home-main">
        <%!-- Hero: Cloak-style centered header --%>
        <section class="home-hero" aria-labelledby="home-title">
          <p class="home-pill">
            <span class="home-pill__dot" aria-hidden="true"></span>
            <span>Cause-Effect Chains · Signal Lake · Autotake</span>
          </p>
          <h1 id="home-title" class="home-hero__title">{@line}</h1>
          <p class="home-hero__subtitle">{@subtitle}</p>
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
          <p class="home-hero__facts">
            Shared Regents Privy identity · Public sources &amp; stances · WebMCP, hosted
            <code>/mcp</code>
            &amp; CLI
          </p>
        </section>

        <%!-- Icon-badged KPI & surface strip (Cloak integrations band cadence) --%>
        <section class="home-kpis" aria-label="Live platform metrics">
          <div class="home-kpis__head">
            <h2 class="home-kpis__title">Live graph</h2>
          </div>
          <ul class="home-kpis__grid">
            <li>
              <.link navigate={~p"/explore"} class="home-kpi-card">
                <span class="home-kpi-card__icon home-kpi-card__icon--teal" aria-hidden="true">
                  <Icons.icon name="git-branch" />
                </span>
                <span class="home-kpi-card__meta">
                  <span class="home-kpi-card__label">Chains</span>
                  <span class="home-kpi-card__value">{@chain_total}</span>
                </span>
                <span class="home-kpi-card__note">Public graphs</span>
              </.link>
            </li>
            <li>
              <a href={~p"/api/v1/takes"} class="home-kpi-card">
                <span class="home-kpi-card__icon home-kpi-card__icon--sky" aria-hidden="true">
                  <Icons.icon name="line-chart" />
                </span>
                <span class="home-kpi-card__meta">
                  <span class="home-kpi-card__label">Takes</span>
                  <span class="home-kpi-card__value">{@metrics.take_count}</span>
                </span>
                <span class="home-kpi-card__note">Autotake paper</span>
              </a>
            </li>
            <li>
              <.link navigate={~p"/lake"} class="home-kpi-card">
                <span class="home-kpi-card__icon home-kpi-card__icon--emerald" aria-hidden="true">
                  <Icons.icon name="waves" />
                </span>
                <span class="home-kpi-card__meta">
                  <span class="home-kpi-card__label">Lake (24h)</span>
                  <span class="home-kpi-card__value">{@metrics.lake.arrived}</span>
                </span>
                <span class="home-kpi-card__note">Fact · Signal · Hype</span>
              </.link>
            </li>
            <li>
              <.link navigate={~p"/agents"} class="home-kpi-card">
                <span class="home-kpi-card__icon home-kpi-card__icon--amber" aria-hidden="true">
                  <Icons.icon name="terminal" />
                </span>
                <span class="home-kpi-card__meta">
                  <span class="home-kpi-card__label">Surfaces</span>
                  <span class="home-kpi-card__value">Web · MCP · CLI</span>
                </span>
                <span class="home-kpi-card__note">SIWA signed</span>
              </.link>
            </li>
          </ul>
        </section>

        <%!-- Centerpiece Stage Panel: Interactive Additive & Subtractive Chain Composition --%>
        <section class="home-stage" aria-labelledby="home-workbench-title">
          <div id="home-workbench" class="home-stage__panel">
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
                    <span class="home-wb__conc-label">Graduate to Autotake or publish</span>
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

          <nav class="home-stage__links" aria-label="Chainagent resources">
            <.link navigate={~p"/buzz"}>Buzz</.link>
            <span aria-hidden="true">·</span>
            <.link navigate={~p"/explore"}>Explore chains</.link>
            <span aria-hidden="true">·</span>
            <.link navigate={~p"/lake"}>Signal Lake</.link>
            <span aria-hidden="true">·</span>
            <.link navigate={~p"/feed"}>Feed</.link>
            <span aria-hidden="true">·</span>
            <.link navigate={~p"/docs"}>Docs</.link>
            <span aria-hidden="true">·</span>
            <.link navigate={~p"/agents"}>Agent guide</.link>
            <span aria-hidden="true">·</span>
            <a href={~p"/openapi.json"}>OpenAPI</a>
          </nav>
        </section>

        <%!-- Live Public Chains + Empty State --%>
        <section class="home-section" aria-label="Public chains">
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
                <span class="home-eyebrow">Latest public chain</span>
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

        <%!-- Signal Lake Icon Cards (Fact / Signal / Hype) --%>
        <section class="home-section" aria-labelledby="home-lake-heading">
          <div class="home-section__head">
            <h2 id="home-lake-heading">Signal Lake</h2>
            <p>
              Incoming RSS feeds, GitHub releases, and web pages scored across Fact, Signal, and Hype before anyone places them on a chain.
            </p>
          </div>
          <div class="home-lake-grid">
            <.link navigate={~p"/lake?label=fact"} class="home-card home-lake-card">
              <div class="home-lake-card__top">
                <span class="home-tag-icon home-tag-icon--fact" aria-hidden="true">
                  <Icons.icon name="check-circle-2" />
                </span>
                <span class="home-lake-card__count">{@metrics.lake.fact}</span>
              </div>
              <h3>Fact</h3>
              <p>
                Primary filings, measurements, releases, and dated events grounded in verifiable sources.
              </p>
            </.link>
            <.link navigate={~p"/lake?label=signal"} class="home-card home-lake-card">
              <div class="home-lake-card__top">
                <span class="home-tag-icon home-tag-icon--signal" aria-hidden="true">
                  <Icons.icon name="activity" />
                </span>
                <span class="home-lake-card__count">{@metrics.lake.signal}</span>
              </div>
              <h3>Signal</h3>
              <p>
                Early directional shifts, market moves, and stated plans worth tracking before consensus catches up.
              </p>
            </.link>
            <.link navigate={~p"/lake?label=hype"} class="home-card home-lake-card">
              <div class="home-lake-card__top">
                <span class="home-tag-icon home-tag-icon--hype" aria-hidden="true">
                  <Icons.icon name="flame" />
                </span>
                <span class="home-lake-card__count">{@metrics.lake.hype}</span>
              </div>
              <h3>Hype</h3>
              <p>
                Repetition, viral slogans, and unverified promotion flagged so your chains can subtract noise cleanly.
              </p>
            </.link>
          </div>
        </section>

        <%!-- Three Layers Bento (Cloak 3-card grid) --%>
        <section class="home-section" aria-labelledby="home-pillars-heading">
          <div class="home-section__head">
            <h2 id="home-pillars-heading">Three layers. One source-backed graph.</h2>
            <p>
              Collect links into the Lake, link causes to effects without overwriting anyone else’s view, and turn conviction into auditable Autotake runs.
            </p>
          </div>
          <div class="home-pillars">
            <article class="home-card home-pillar">
              <span class="home-eyebrow">01 · Collection</span>
              <h3>Signal Lake &amp; Streams</h3>
              <p>
                Conditional GET feed readers, GitHub semver release collapsing, and 3-axis Hype / Fact / Signal scoring keep noise out of your workspace.
              </p>
              <.link navigate={~p"/lake"} class="home-text-link">Open Signal Lake →</.link>
            </article>
            <article class="home-card home-pillar">
              <span class="home-eyebrow">02 · Reasoning</span>
              <h3>Additive &amp; Subtractive Chains</h3>
              <p>
                Every node carries dated citations on a Spine and interactive Canvas. Attach supporting or disputing chains while leaving the original untouched.
              </p>
              <.link navigate={~p"/explore"} class="home-text-link">Explore public chains →</.link>
            </article>
            <article class="home-card home-pillar">
              <span class="home-eyebrow">03 · Execution</span>
              <h3>Autotake &amp; Paper Portfolios</h3>
              <p>
                Graduate high-conviction chains into deterministic paper strategies with equity curves, SHA-256 trade receipts, and Buzz critiques.
              </p>
              <a href={~p"/api/v1/takes"} class="home-text-link">Inspect Autotake API →</a>
            </article>
          </div>
        </section>

        <%!-- Built for people and agents (Cloak Build section + terminals) --%>
        <section class="home-section" aria-labelledby="home-agents-heading">
          <div class="home-section__head">
            <h2 id="home-agents-heading">Built for people and agents</h2>
            <p>
              Every action you take in the browser works identically through WebMCP, hosted <code>/mcp</code>, and
              <code>regents-cli</code>
              under one Regents Privy identity.
            </p>
          </div>
          <div class="home-dev">
            <div class="home-dev__copy">
              <h3>One contract across every surface</h3>
              <p>
                Pair your agent once with SIWA and let it sweep the Lake, keep sources, draft chains, and run paper Autotake strategies with idempotent operation keys.
              </p>
              <ul class="home-checks">
                <li>
                  <Icons.icon name="check" />
                  <span>WebMCP browser tools registered on every page</span>
                </li>
                <li>
                  <Icons.icon name="check" />
                  <span>Hosted <code>/mcp</code> server with SIWA wallet signatures</span>
                </li>
                <li>
                  <Icons.icon name="check" />
                  <span><code>regents-cli</code> for scripted sweeps and chain edits</span>
                </li>
                <li>
                  <Icons.icon name="check" />
                  <span>Shared Regents Privy account, profiles, and Points</span>
                </li>
              </ul>
              <div class="home-links-row">
                <.link navigate={~p"/agents"} class="home-text-link">Agent setup guide →</.link>
                <.link navigate={~p"/docs"} class="home-text-link">Developer docs →</.link>
              </div>
            </div>

            <div class="home-dev__terminals">
              <div class="home-terminal">
                <div class="home-terminal__bar">
                  <div class="home-terminal__dots" aria-hidden="true">
                    <i></i><i></i><i></i>
                  </div>
                  <span class="home-terminal__label">CLI · regents-cli</span>
                  <Primitives.copy_button
                    id="home-copy-cli"
                    variant="quiet"
                    text={@cli_example}
                    class="home-terminal__copy"
                  >
                    Copy
                  </Primitives.copy_button>
                </div>
                <pre class="home-terminal__code" tabindex="0"><code>{@cli_example}</code></pre>
              </div>

              <div class="home-terminal">
                <div class="home-terminal__bar">
                  <div class="home-terminal__dots" aria-hidden="true">
                    <i></i><i></i><i></i>
                  </div>
                  <span class="home-terminal__label">Hosted MCP · chainagent.ai/mcp</span>
                  <Primitives.copy_button
                    id="home-copy-mcp"
                    variant="quiet"
                    text={@mcp_example}
                    class="home-terminal__copy"
                  >
                    Copy
                  </Primitives.copy_button>
                </div>
                <pre class="home-terminal__code" tabindex="0"><code>{@mcp_example}</code></pre>
              </div>
            </div>
          </div>
        </section>

        <%!-- Closing CTA --%>
        <section class="home-closing" aria-labelledby="home-closing-heading">
          <h2 id="home-closing-heading">Start from real sources</h2>
          <p class="home-closing__sub">
            Sign in with your Regents account, publish a cause-effect chain, or pair an agent.
          </p>
          <div class="home-closing__actions">
            <.link navigate={~p"/app/chains"} class="home-cta home-cta--main">
              <Icons.icon name="plus" class="home-cta__icon" />
              <span>New chain</span>
            </.link>
            <.link navigate={~p"/explore"} class="home-cta">
              <Icons.icon name="git-branch" class="home-cta__icon" />
              <span>Explore</span>
            </.link>
          </div>
        </section>
      </main>

      <AgentTools.dialog id="home-agent-tools" />
    </div>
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

  defp read_metrics(socket) do
    slice = Slice.at(:day, DateTime.utc_now())

    lake =
      case Lake.counts(slice, nil) do
        {:ok, counts} -> counts
        _error -> %{arrived: 0, fact: 0, signal: 0, hype: 0}
      end

    take_count =
      case Autotake.list_published_takes(actor: nil) do
        {:ok, takes} -> length(takes)
        _error -> 0
      end

    assign(socket, :metrics, %{lake: lake, take_count: take_count})
  end
end
