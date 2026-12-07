defmodule ChainagentWeb.HomeLive do
  @moduledoc "Public homepage: write a plain-English Take, see its Cause & Effect Chain, affected predictions, onchain tokens, and live data feeds."

  use ChainagentWeb, :live_view

  alias Chainagent.Actors.Human
  alias Chainagent.Research
  alias Chainagent.Research.{MarketPrice, TakeScaffold}
  alias ChainagentWeb.Canvas.ChainPicture

  alias ChainagentWeb.Components.{
    AgentTools,
    Canvas,
    ChainParts,
    Shell,
    SiteChrome,
    TakeWorkbench,
    Tour
  }

  alias ChainagentWeb.{PublicDocuments, Read}
  alias Regent.{Icons, Primitives}

  @headline "Turn any Take into a Cause & Effect Chain."
  @subtitle "Write what you think is happening in plain English. See the chain of events, the predictions, and the onchain tokens affected."
  @tile [:first_on, :last_on, :source_count, :owner_person, :supporting_count, :disputing_count]
  @shown 4
  @install_modes ~w(MCP HTTP Skill)

  @tour [
    %{
      target: "#home-workbench-form",
      title: "Write any Take",
      text:
        "Describe any situation in plain English or pick an example to scaffold its causal chain."
    },
    %{
      target: "#home-workbench-steps",
      title: "Cause & Effect Chain",
      text: "Click any causal step to toggle it off and see how the impact updates."
    },
    %{
      target: "#home-workbench-impact",
      title: "Tokens & predictions",
      text:
        "See which onchain tokens move down or up and which prediction markets track the claim."
    },
    %{
      target: "#home-public-heading",
      title: "Public C&E Chains",
      text: "Inspect published Cause & Effect Chains built from dated sources across the network."
    }
  ]

  defp quickstart("MCP"), do: PublicDocuments.url("/mcp/research")

  defp quickstart("HTTP") do
    sample = URI.encode_www_form(hd(TakeScaffold.starters()).take)
    "curl -fsS '#{PublicDocuments.url("/api/v1/takes/scaffold?take=#{sample}")}'"
  end

  defp quickstart("Skill"),
    do: PublicDocuments.url("/.well-known/agent-skills/chainagent-use/SKILL.md")

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    starter = hd(TakeScaffold.starters()).take

    """
    # Chainagent

    #{@headline}

    #{@subtitle}

    ## Scaffold a Take in plain English

    Write any situation in plain English, for example: "#{starter}"

    Chainagent scaffolds the Cause & Effect Chain, surfaces affected prediction markets and onchain tokens (up or down), and links the live data feeds watching it.

    [New C&E Chain](#{PublicDocuments.url("/app/chains")}) · [Explore](#{PublicDocuments.url("/explore")}) · [Feed](#{PublicDocuments.url("/feed")}) · [Board](#{PublicDocuments.url("/board")})

    ## Public Cause & Effect Chains

    The latest published Cause & Effect Chain appears first, followed by recent public C&E Chains. [Explore all C&E Chains](#{PublicDocuments.url("/explore")}).

    ## Works with your personal agent

    Agents use #{AgentTools.count()} WebMCP research tools, hosted MCP, CLI, or HTTP (`GET /api/v1/takes/scaffold?take=...`) to scaffold Takes and track Cause & Effect Chains. [Agent guide](#{PublicDocuments.url("/agents")}) · [MCP setup](#{PublicDocuments.url("/docs/mcp")}) · [API reference](#{PublicDocuments.url("/api")})

    #{SiteChrome.site_footer_credit()}
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chainagent.PubSub, "research:public_chains")
    end

    default_take = hd(TakeScaffold.starters()).take
    scaffold = TakeScaffold.build(default_take, include_db_markets?: true)

    {:ok,
     socket
     |> assign(PublicDocuments.page("/"))
     |> assign(
       headline: @headline,
       subtitle: @subtitle,
       install_mode: "MCP",
       chains: %Read{},
       series_closes: %Read{},
       take_text: default_take,
       scaffold: scaffold,
       excluded_steps: MapSet.new(),
       save_notice: nil
     )
     |> read()}
  end

  @impl true
  def handle_event("type_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)

    scaffold =
      if String.length(String.trim(clean)) < 5,
        do: socket.assigns.scaffold,
        else: TakeScaffold.build(clean, include_db_markets?: true)

    {:noreply,
     assign(socket,
       take_text: clean,
       scaffold: scaffold,
       excluded_steps: MapSet.new(),
       save_notice: nil
     )}
  end

  def handle_event("scaffold_take", %{"take" => text}, socket) do
    clean = String.slice(text, 0, 1000)

    if String.length(String.trim(clean)) < 5 do
      {:noreply,
       assign(socket,
         take_text: clean,
         save_notice: "Write at least a short sentence (5+ characters) to map cause and effect."
       )}
    else
      scaffold = TakeScaffold.build(clean, include_db_markets?: true)

      {:noreply,
       assign(socket,
         take_text: clean,
         scaffold: scaffold,
         excluded_steps: MapSet.new(),
         save_notice: nil
       )}
    end
  end

  def handle_event("reset_scaffold_steps", _params, socket),
    do: {:noreply, assign(socket, :excluded_steps, MapSet.new())}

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

  def handle_event("save_scaffold_chain", _params, socket) do
    case human_actor(socket) do
      nil ->
        {:noreply, assign(socket, :save_notice, "Sign in to save this Cause & Effect Chain.")}

      actor ->
        case TakeScaffold.persist_chain(
               socket.assigns.scaffold,
               actor,
               socket.assigns.excluded_steps
             ) do
          {:ok, chain} ->
            {:noreply, push_navigate(socket, to: ~p"/app/chains/#{chain.id}/edit")}

          {:error, _reason} ->
            {:noreply,
             assign(socket, :save_notice, "That C&E Chain could not be saved. Try again.")}
        end
    end
  end

  def handle_event("save_scaffold_take", _params, socket) do
    case human_actor(socket) do
      nil ->
        {:noreply, assign(socket, :save_notice, "Sign in to test this Take.")}

      actor ->
        case TakeScaffold.persist_take(socket.assigns.scaffold, actor) do
          {:ok, take} ->
            {:noreply, push_navigate(socket, to: ~p"/takes/#{take.id}")}

          {:error, _status, _body} ->
            {:noreply, assign(socket, :save_notice, "That Take could not be created. Try again.")}
        end
    end
  end

  def handle_event("select_install_mode", %{"mode" => mode}, socket)
      when mode in @install_modes,
      do: {:noreply, assign(socket, :install_mode, mode)}

  def handle_event("select_install_mode", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(%{topic: "research:public_chains"}, socket), do: {:noreply, read(socket)}
  def handle_info({Read, :failed}, socket), do: {:noreply, socket}

  @impl true
  def handle_async({Read, _name, _generation} = name, result, socket),
    do: {:noreply, Read.settle(socket, name, result)}

  @impl true
  def render(assigns) do
    shown = assigns.chains.value || %{chain: nil, others: [], total: 0}
    chain = shown.chain
    scaffold_view = TakeScaffold.apply_exclusions(assigns.scaffold, assigns.excluded_steps)

    assigns =
      assign(assigns,
        install_modes: @install_modes,
        install_command: quickstart(assigns.install_mode),
        chain: chain,
        others: shown.others,
        chain_total: shown.total,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{}),
        scaffold_view: scaffold_view,
        signed_in?: assigns.account_control.kind in [:signed_in, :preview],
        tool_count: AgentTools.count(),
        tour: @tour
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <SiteChrome.top_bar brand_id="home-brand">
        <AgentTools.button id="home-agent-tools-button" dialog="home-agent-tools" />
        <Shell.account_control account_control={@account_control} menu={false} href={~p"/account"} />
      </SiteChrome.top_bar>

      <main id="home-content" class="home-main">
        <section class="home-hero" aria-labelledby="home-title">
          <div class="home-hero__inner">
            <h1 id="home-title" class="home-hero__title">{@headline}</h1>
            <p class="home-hero__subtitle">{@subtitle}</p>
            <TakeWorkbench.workbench
              id="home-workbench"
              take_text={@take_text}
              scaffold={@scaffold_view}
              signed_in?={@signed_in?}
              notice={@save_notice}
            />
          </div>
        </section>

        <section class="home-section home-public" aria-labelledby="home-public-heading">
          <div class="home-section__inner">
            <header class="home-section__head">
              <div>
                <h2 id="home-public-heading">Public Cause &amp; Effect Chains</h2>
                <p :if={@chain_total > 0} class="home-section__count">
                  <Primitives.figure value={to_string(@chain_total)} /> published
                </p>
              </div>
              <div class="home-section__actions">
                <Tour.start_button for="home-tour" />
                <.link navigate={~p"/explore"} class="home-text-link">
                  Explore all <Icons.icon name="arrow-right" />
                </.link>
              </div>
            </header>

            <Primitives.notice :if={@chains.state == :error} tone="error">
              Public C&amp;E Chains could not be loaded. Refresh to try again.
            </Primitives.notice>

            <div :if={@chains.state == :empty} id="home-empty" class="home-empty">
              <p>Public Cause &amp; Effect Chains appear here once someone publishes one.</p>
              <.link id="home-empty-new" navigate={~p"/app/chains"} class="home-text-link">
                New C&amp;E Chain <Icons.icon name="arrow-right" />
              </.link>
            </div>

            <article
              :if={@chain}
              id="home-chain"
              class="home-chain"
              aria-labelledby="home-chain-claim"
            >
              <div class="home-chain__head">
                <h3 id="home-chain-claim" class="home-chain__claim">
                  <.link navigate={~p"/chains/#{@chain.id}"}>{@chain.claim}</.link>
                </h3>
                <p class="chain-meta">
                  <span class="chain-meta__title">{@chain.title}</span>
                  <span>{ChainParts.span(@chain.first_on, @chain.last_on)}</span>
                  <span>
                    <ChainParts.count value={@chain.source_count} one="source" many="sources" />
                  </span>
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
                  <h4 id="home-spine-title">Spine</h4>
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
              <h3 id="home-recent-title" class="visually-hidden">Recent C&amp;E Chains</h3>
              <ul id="home-tiles" class="home-tiles">
                <li :for={c <- @others} class="home-tile-card">
                  <ChainParts.tile id={"home-#{c.id}"} chain={c} href={~p"/chains/#{c.id}"}>
                    <:meta>
                      <ChainParts.owner id={"home-#{c.id}-owner"} person={c.owner_person} />
                      <ChainParts.standing id={"home-#{c.id}"} chain={c} />
                    </:meta>
                  </ChainParts.tile>
                </li>
              </ul>
            </section>
          </div>
        </section>

        <section class="home-section home-agents" aria-labelledby="home-surfaces-title">
          <div class="home-section__inner home-agents__grid">
            <div class="home-agents__copy">
              <h2 id="home-surfaces-title">Works with your personal agent</h2>
              <p>
                Connect your agent across {@tool_count} WebMCP research tools, hosted MCP, or HTTP to scaffold Takes in plain English and keep your Cause &amp; Effect Chains up to date.
              </p>
              <.link navigate={~p"/agents"} class="home-text-link">
                Agent guide <Icons.icon name="arrow-right" />
              </.link>
            </div>

            <div class="home-install">
              <div class="home-install__modes" role="group" aria-label="Agent quickstart">
                <button
                  :for={mode <- @install_modes}
                  type="button"
                  aria-pressed={to_string(@install_mode == mode)}
                  phx-click="select_install_mode"
                  phx-value-mode={mode}
                >
                  {mode}
                </button>
              </div>
              <div id={"home-install-line-#{@install_mode}"} class="home-install__line">
                <code id="home-install-command">{@install_command}</code>
                <Primitives.copy_button
                  id="home-install-copy"
                  class="home-install__copy"
                  text={@install_command}
                >
                  Copy
                </Primitives.copy_button>
              </div>
            </div>
          </div>
        </section>
      </main>

      <SiteChrome.footer>
        <:theme><Shell.theme_toggle id="footer-theme-control" /></:theme>
      </SiteChrome.footer>
      <AgentTools.dialog id="home-agent-tools" />
      <Tour.tour id="home-tour" name="home" steps={@tour} />
    </div>
    """
  end

  defp human_actor(%{assigns: %{access_context: %{principal: {:human, account}}}}),
    do: Human.for_account(account)

  defp human_actor(_socket), do: nil

  defp picture(chain, series_closes) do
    ChainPicture.picture(chain,
      hidden: [],
      layers: [],
      closes: series_closes.value || %{},
      select: &{:navigate, ~p"/chains/#{chain.id}?#{[node: &1]}"}
    )
  end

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

  defp read_series(socket, []), do: socket

  defp read_series(socket, spans),
    do: Read.start(socket, :series_closes, :everyone, fn -> MarketPrice.series_closes(spans) end)

  defp newest([], _total), do: {:ok, nil}

  defp newest([first | others], total) do
    with {:ok, chain} <- Research.get_chain_for_display(first.id, actor: nil, load: @tile),
         do: {:ok, chain && %{chain: chain, others: others, total: total}}
  end
end
