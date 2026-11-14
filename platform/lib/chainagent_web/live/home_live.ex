defmodule ChainagentWeb.HomeLive do
  @moduledoc """
  The home page shows what a chain is by showing one. Under the line that says
  what the site is, and the ways on (New, Explore and the agent guide), stands
  the newest public chain (`Chainagent.Research`): its claim, its Spine and a
  still picture of its Graph (`assets/js/hooks/chain_graph.ts`), whose nodes open
  the chain's page. The next newest follow as tiles. With no public chain yet,
  one line says so beside New.

  Anyone reads it, as nobody in particular, once for the page. Its bar carries the
  name and the count of tools agents see, which opens their list
  (`ChainagentWeb.Components.AgentTools`); the shared public footer follows it
  (`ChainagentWeb.Layouts.product_links/1`).
  """

  use ChainagentWeb, :live_view

  alias Chainagent.Research
  alias ChainagentWeb.Components.{AgentTools, ChainParts}
  alias ChainagentWeb.{PublicDocuments, Read}
  alias Regent.Primitives

  # The site's one line, on the page and in the agent copy.
  @line "Cause and effect, built from sources"
  @tile [:first_on, :last_on, :source_count, :owner_person]
  # The newest chain, then the tiles after it.
  @shown 4

  @doc "A public text representation saying what the page says, in the page's order."
  def agent_markdown do
    """
    # Chainagent

    #{@line}.

    [Feed](#{PublicDocuments.url("/feed")}) · [New](#{PublicDocuments.url("/app/chains")}) · [Explore](#{PublicDocuments.url("/explore")}) · [Agent guide](#{PublicDocuments.url("/agents")})

    © 2026 Regents Labs
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(PublicDocuments.page("/"))
     |> assign(line: @line, chains: %Read{})
     |> read()}
  end

  # A read that fails shows here as such; the page has no bar of its own to tell.
  @impl true
  def handle_info({Read, :failed}, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    shown = assigns.chains.value || %{chain: nil, others: []}
    chain = shown.chain

    assigns =
      assign(assigns,
        chain: chain,
        others: shown.others,
        nodes: if(chain, do: Map.new(chain.nodes, &{&1.id, &1}), else: %{})
      )

    ~H"""
    <div id="public-home" class="home">
      <a class="shell-skip" href="#home-content">Skip to content</a>

      <header class="home-bar">
        <.link navigate={~p"/"} id="home-brand" class="home-bar__brand" aria-label="Chainagent home">
          <span class="shell-brand__mark" aria-hidden="true">
            <img class="shell-brand__mark-light" src={~p"/images/brand/mark-flat-light.svg"} alt="" />
            <img class="shell-brand__mark-dark" src={~p"/images/brand/mark-flat-dark.svg"} alt="" />
          </span>
          <span class="home-bar__name">Chainagent</span>
        </.link>
        <AgentTools.button id="home-agent-tools-button" dialog="home-agent-tools" />
      </header>

      <main id="home-content" class="home-main">
        <section class="home-hero" aria-labelledby="home-title">
          <h1 id="home-title" class="home-hero__title">{@line}</h1>
          <div class="home-hero__actions">
            <ChainParts.link_button id="home-feed" navigate={~p"/feed"}>
              Feed
            </ChainParts.link_button>
            <ChainParts.link_button id="home-new" navigate={~p"/app/chains"} variant="primary">
              New
            </ChainParts.link_button>
            <ChainParts.link_button id="home-explore" navigate={~p"/explore"}>
              Explore
            </ChainParts.link_button>
            <.link id="home-agents" navigate={~p"/agents"} class="home-hero__agents">
              Agent guide
            </.link>
          </div>
        </section>

        <Primitives.notice :if={@chains.state == :error} tone="error">
          The chains couldn’t be loaded. Refresh the page to try again.
        </Primitives.notice>

        <Primitives.empty_state
          :if={@chains.state == :empty}
          id="home-empty"
          class="home-empty"
          title="No chains"
        >
          Public chains show here once someone publishes one.
          <:action>
            <ChainParts.link_button id="home-empty-new" navigate={~p"/app/chains"}>
              New
            </ChainParts.link_button>
          </:action>
        </Primitives.empty_state>

        <article :if={@chain} id="home-chain" class="home-chain" aria-labelledby="home-chain-claim">
          <div class="home-chain__head">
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

            <.graph :if={@chain.nodes != []} chain={@chain} nodes={@nodes} />
          </div>
        </article>

        <section
          :if={@others != []}
          id="home-recent"
          class="home-recent"
          aria-labelledby="home-recent-title"
        >
          <h2 id="home-recent-title">Recent</h2>
          <ul class="home-tiles">
            <li :for={chain <- @others}>
              <ChainParts.tile id={"home-#{chain.id}"} chain={chain} href={~p"/chains/#{chain.id}"}>
                <:meta>
                  <ChainParts.owner id={"home-#{chain.id}-owner"} person={chain.owner_person} />
                </:meta>
              </ChainParts.tile>
            </li>
          </ul>
        </section>
      </main>

      <AgentTools.dialog id="home-agent-tools" />
    </div>
    """
  end

  attr :chain, :map, required: true
  attr :nodes, :map, required: true

  # The chain's Graph as a still picture at Middle, words and all, hidden from
  # assistive tech, which reads the Spine and the chain's page instead. Pressing a
  # node opens the chain's page with that node open. Where it cannot be drawn it
  # is not shown (home.css).
  defp graph(assigns) do
    ~H"""
    <div
      id="home-graph"
      class="chain-graph home-chain__graph"
      aria-hidden="true"
      phx-hook="ChainGraph"
      phx-mounted={JS.ignore_attributes(["data-chain-graph-ready"])}
      data-graph={ChainParts.graph_data(@chain, @nodes, %{})}
      data-href={~p"/chains/#{@chain.id}"}
    >
      <div class="chain-graph__stage">
        <div id="home-graph-surface" class="chain-graph__surface" phx-update="ignore">
          <canvas class="chain-graph__canvas" data-chain-graph-canvas></canvas>
        </div>
        <div class="chain-graph__words">
          <ChainParts.graph_words planes={@chain.planes} nodes={@nodes} />
        </div>
      </div>
    </div>
    """
  end

  # The newest public chains: the first read whole, the rest as tiles.
  defp read(socket) do
    Read.now(socket, :chains, :everyone, fn ->
      with {:ok, page} <- Research.list_public_chains(page: [limit: @shown], load: @tile) do
        newest(page.results)
      end
    end)
  end

  defp newest([]), do: {:ok, nil}

  defp newest([first | others]) do
    with {:ok, chain} <- Research.get_chain_for_display(first.id, actor: nil, load: @tile),
         do: {:ok, chain && %{chain: chain, others: others}}
  end
end
