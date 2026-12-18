defmodule ChainagentWeb.Components.SemanticChain do
  @moduledoc "Chronological map of a chain, its evidence and competing claims."
  use ChainagentWeb, :html
  alias Chainagent.Autotake.Evidence
  alias Chainagent.Research.{FeaturedReports, Market}
  alias ChainagentWeb.Components.{ChainParts, GraphViews, ResearchDesk}
  alias ChainagentWeb.Format
  alias Regent.Icons

  def graph(chain, attached, reports \\ []) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})

    authored = Enum.map(ResearchDesk.events(chain), &point/1)

    points =
      case FeaturedReports.topic(chain.id) do
        nil -> authored
        topic -> combine(authored, reports, topic)
      end

    links =
      for link <- chain.links do
        %{
          from: link.from_node_id,
          to: link.to_node_id,
          relation: link.relation,
          leaving: ChainParts.leaving(link, nodes),
          reaching: ChainParts.reaching(link, nodes)
        }
      end

    responses =
      for a <- attached, a.counted && !a.hidden, c = a.attached_chain do
        %{title: c.claim, relation: a.stance, href: ~p"/chains/#{c.id}"}
      end

    %{points: points, links: links, responses: responses}
  end

  # Incoming reports remain public Lake records. They have no editable node,
  # causal link, or bearing in the owner's version of the chain.
  defp combine(authored, reports, topic) do
    incoming =
      for s <- reports do
        %{
          id: s.id,
          kind: "Public feed",
          group: :report,
          feed: true,
          title: s.title,
          date: Date.to_iso8601(s.published_on),
          detail: nil,
          agent: false,
          href: nil,
          sources: [reference(s, nil, nil)]
        }
      end

    (authored ++ incoming)
    |> Enum.sort_by(& &1.date)
    |> Enum.map(fn
      %{group: :report} = point ->
        Map.put(point, :factor, FeaturedReports.factor(topic, point.title))

      point ->
        point
    end)
    |> FeaturedReports.spotlight(topic)
  end

  # These citations have a specific role in the published questions. A page
  # for checking the result later and a local forecast are not observations.
  # The vendor announcement documents a release, not its eventual ranking.
  @fund_flow "2079428a-302c-4256-a347-ae9bb35214a1"
  @editorial %{
    {"c9050f06-b299-4b03-bb29-b5deee639413", ~D[2026-12-17]} => :context,
    {"d471a03b-0cc5-46ac-98f4-d8f252dd2a56", ~D[2026-12-17]} => :context,
    {"6326b89b-f945-4172-91e3-49a953153e92", ~D[2026-12-11]} => :report,
    # Checked against the publishers, including two that declined a page preview.
    {"7051fcd9-640c-476c-903f-4a2eadba4f60", ~D[2026-12-15]} => :report,
    {"aafcb664-e8ea-41af-a9dd-cabd891022ba", ~D[2026-12-17]} => :report,
    {"cd09d234-c44d-4492-bc55-7aa26272b798", ~D[2026-11-12]} => :report,
    {"c3dde0cd-43f9-42c4-9851-0416143e754c", ~D[2026-12-17]} => :report,
    # Spot ETF redemptions are fund flows, distinct from the price in the headline.
    {@fund_flow, ~D[2026-12-16]} => :report
  }

  defp group(%{kind: :series}), do: :market

  defp group(node) do
    roles = for citation <- node.citations, s = citation.source, do: role(s, node.event_on)

    cond do
      :market in roles -> :market
      :report in roles -> :report
      true -> :context
    end
  end

  defp role(source, day) do
    cond do
      market_source?(source) -> :market
      is_nil(day) or Date.after?(day, Date.utc_today()) -> :context
      role = @editorial[{source.id, day}] -> role
      source.label == :fact and source.label_basis in [:page, :feed] -> :report
      true -> :context
    end
  end

  @doc "Identifies market data on Pulse and in the graph, including links awaiting a label."
  def market_source?(source) do
    host = String.downcase(URI.parse(source.url).host || "")

    source.market_id != nil or (source.label_reason == :market_move and source.id != @fund_flow) or
      String.downcase(source.publisher || "") in ~w(polymarket kalshi hyperliquid) or
      Enum.any?(~w(polymarket.com kalshi.com hyperliquid.xyz), fn domain ->
        host == domain or String.ends_with?(host, "." <> domain)
      end)
  end

  defp point(node) do
    %{
      group: group(node),
      id: node.id,
      kind: ChainParts.kind(node.kind),
      title: ChainParts.label(node) || "Reference",
      date:
        if(node.event_on,
          do: Date.to_iso8601(node.event_on),
          else: "Added " <> Date.to_iso8601(DateTime.to_date(node.inserted_at))
        ),
      detail: node.comment || if(node.kind == :series, do: ChainParts.sentence(node)),
      agent: not is_nil(node.via_agent_id),
      sources: sources(node),
      href:
        if(node.kind == :chain and node.referenced_chain,
          do: ~p"/chains/#{node.referenced_chain.id}"
        )
    }
  end

  defp sources(%{kind: :series, market: %Market{} = market}) do
    [
      %{
        title: market.name,
        by: Market.venue_name(market.venue),
        url: if(Evidence.web_url?(market.url), do: market.url),
        href: ~p"/markets/#{market.id}"
      }
    ]
  end

  defp sources(node) do
    for citation <- node.citations,
        source = citation.source,
        do: reference(source, citation.quote, citation.quote_status)
  end

  defp reference(source, quote, status) do
    %{
      title: source.title || source.url,
      by: publisher(source),
      publisher: ChainParts.publisher(source),
      domain: URI.parse(source.url).host,
      url: if(Evidence.web_url?(source.url), do: source.url),
      excerpt: source.excerpt || source.summary,
      published: source.published_on,
      quote: quote,
      status: status,
      unavailable: source.fetch_state == :unavailable,
      href: ~p"/sources/#{source.id}"
    }
  end

  defp publisher(%{label: nil} = s), do: ChainParts.publisher(s)

  defp publisher(s) do
    {name, _icon} = ChainParts.label_mark(s.label)
    "#{ChainParts.publisher(s)} · Jev · #{name} · #{ChainParts.label_reason(s.label_reason)}"
  end

  defp group_name(%{feed: true, factor: factor}), do: "Public feed · " <> factor
  defp group_name(%{factor: factor}), do: "Report · " <> factor
  defp group_name(%{group: :report}), do: "Report"
  defp group_name(%{group: :market}), do: "Market data"
  defp group_name(%{group: :context}), do: "Background"
  defp group_name(point), do: point.kind

  slot :context
  slot :watch
  attr :chain, :map, required: true
  attr :graph, :map, required: true
  attr :node_id, :string, default: nil
  attr :editable?, :boolean, default: false
  attr :stale?, :boolean, default: false

  def page(assigns) do
    id = assigns.chain.id

    assigns =
      assign(assigns,
        route: ~p"/chains/#{id}",
        private?: assigns.chain.visibility == :private
      )

    ~H"""
    <article id="chain-page" class="rd rd-chain">
      <div class="rd-crumb">
        <a href="/">Pulse</a> / <span>{if @private?, do: "Private draft", else: "Public chain"}</span>
        <a href="/app/chains" class="rd-end">My chains ↗</a>
      </div>
      <div class="rd-heading">
        <div>
          <h1>{@chain.claim}</h1>
          <p :if={@chain.description} class="rd-sub">{@chain.description}</p>
        </div>
        <div class="rd-actions">
          {render_slot(@watch)}
          <.link
            :if={@editable?}
            id="chain-edit"
            class="rd-action"
            navigate={~p"/app/chains/#{@chain.id}/edit"}
          >Edit chain</.link>
          <.link id="chain-monitor-open" patch={@route <> "?show=monitor"} class="rd-action rd-main">
            <Icons.icon name="activity" /> 3D Monitor
          </.link>
        </div>
      </div>
      {render_slot(@context)}
      <p :if={@stale?} role="status">
        Showing the last available version. The latest changes could not be loaded.
      </p>
      <section
        :if={@graph.points != []}
        id={"map-#{@chain.id}"}
        class="sm"
        phx-hook="SemanticMap"
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-graph", "data-expanded"])}
        data-map-data={Jason.encode!(@graph)}
        data-selected={@node_id}
        data-route={@route}
      >
        <GraphViews.toolbar id={"graph-views-#{@chain.id}"}>
          <span class="sm-meta">
            {Format.count(length(@graph.points), "entry", "entries")} · {Format.count(
              @chain.source_count + Enum.count(@graph.points, & &1[:feed]),
              "source",
              "sources"
            )}
          </span>
        </GraphViews.toolbar>
        <div class="sm-stage" id={"map-stage-#{@chain.id}"} phx-update="ignore">
          <div class="sm-field">
            <GraphViews.stage id={"map-" <> @chain.id} points={@graph.points} inspectable />
            <a class="sm-selection" href="#event-inspector" data-selection></a>
            <GraphViews.overview />
          </div>
          <GraphViews.source_dialog id={"source-dialog-" <> @chain.id} />
          <aside id="event-inspector" class="sm-detail">
            <div class="sm-index">
              <span data-position></span>
              <button type="button" data-move="-1" aria-label="Previous entry">←</button>
              <button type="button" data-move="1" aria-label="Next entry">→</button>
            </div>
            <select aria-label="Jump to an entry" data-jump></select>
            <div class="sm-reading" data-reading aria-live="polite"></div>
            <a :if={@editable?} data-edit-step={~p"/app/chains/#{@chain.id}/edit"}>Edit selected entry ↗</a>
            <a href={@route} data-permalink>Link to entry ↗</a>
          </aside>
        </div>
        <div class="sm-key">
          <span><i></i> Selected</span><span class="rd-up">+ Supports</span>
          <span class="rd-down">− Challenges</span><span>· Context</span>
          <span class="rd-end">Drag to pan · Pinch or scroll to zoom</span>
        </div>
      </section>
      <div :if={@graph.points == []} class="rd-empty">
        This chain is waiting for its first event. {if @editable?, do: "Open Edit chain to add one."}
      </div>
      <div class="rd-footline">
        <ResearchDesk.copy
          :if={!@private?}
          id="chain-question-copy"
          text={ResearchDesk.chain_brief(@chain.id, @chain.claim)}
        >
          Copy agent brief
        </ResearchDesk.copy>
        <.link patch={@route <> "?show=workbench"} class="rd-action">Timeline &amp; tools ↗</.link>
        <a href="/watching" class="rd-end">Watching →</a>
      </div>
      <section :if={@graph.responses != []} class="rd-section">
        <h2>Other readings</h2>
        <a :for={reply <- @graph.responses} class="rd-row" href={reply.href}><small>{reply.relation}</small>{reply.title} ↗</a>
      </section>
      <details :if={@graph.points != []} class="rd-list">
        <summary>All entries · {length(@graph.points)}</summary>
        <div :for={point <- @graph.points} class="rd-entry">
          <small>{point.date} · {group_name(point)}</small>
          <strong :if={point[:personal]}>{point.title}</strong>
          <.link :if={!point[:personal]} patch={@route <> "?node=" <> point.id}>{point.title}</.link>
          <p :if={point.detail}>{point.detail}</p>
          <div :for={source <- point.sources}>
            <a :if={source.href} href={source.href}>{source.title} ↗</a>
            <span :if={!source.href}>{source.by} · {source.title}</span>
          </div>
        </div>
      </details>
    </article>
    """
  end
end
