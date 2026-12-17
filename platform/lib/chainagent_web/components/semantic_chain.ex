defmodule ChainagentWeb.Components.SemanticChain do
  @moduledoc "Chronological map of a chain, its evidence and competing claims."
  use ChainagentWeb, :html
  alias ChainagentWeb.Components.{ChainParts, GraphViews, ResearchDesk}
  alias ChainagentWeb.Format
  alias Regent.Icons

  def graph(chain, attached) do
    nodes = Map.new(chain.nodes, &{&1.id, &1})

    points = Enum.map(ResearchDesk.events(chain), &point/1)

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

  defp point(node) do
    %{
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

  defp sources(node) do
    for citation <- node.citations, source = citation.source do
      %{
        title: source.title || source.url,
        by: publisher(source),
        quote: citation.quote,
        status: citation.quote_status,
        href: ~p"/sources/#{source.id}"
      }
    end
  end

  defp publisher(%{label: nil} = s), do: ChainParts.publisher(s)

  defp publisher(s) do
    {name, _icon} = ChainParts.label_mark(s.label)
    "#{ChainParts.publisher(s)} · Jev · #{name} · #{ChainParts.label_reason(s.label_reason)}"
  end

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
        demo?: id == "demo",
        route: ~p"/chains/#{id}",
        private?: assigns.chain.visibility == :private
      )

    ~H"""
    <article id="chain-page" class="rd rd-chain">
      <div class="rd-crumb">
        <a href="/">Pulse</a>
        /
        <span>{if @demo?,
          do: "Fictional demo",
          else: if(@private?, do: "Private draft", else: "Public chain")}</span>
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
        phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["data-graph"])}
        data-map-data={Jason.encode!(@graph)}
        data-selected={@node_id}
        data-route={@route}
      >
        <div class="sm-toolbar">
          <div id={"graph-views-#{@chain.id}"} phx-update="ignore"><GraphViews.controls /></div>
          <div class="sm-steps" role="group" aria-label="Map detail">
            <button
              :for={{name, level} <- [{"Overview", 0}, {"Events", 1}, {"Evidence", 2}]}
              type="button"
              data-level={level}
            >{name}</button>
          </div>
          <span class="sm-meta">
            {Format.count(length(@graph.points), "event", "events")} · {if @demo?,
              do: "3 agents",
              else: Format.count(@chain.source_count, "source", "sources")}
          </span>
          <div class="sm-zoom">
            <button type="button" data-scale="-1" aria-label="Zoom out">−</button>
            <button type="button" data-fit aria-label="Fit map">Fit</button>
            <button type="button" data-scale="1" aria-label="Zoom in">+</button>
          </div>
        </div>
        <div class="sm-stage" id={"map-stage-#{@chain.id}"} phx-update="ignore">
          <div class="sm-field">
            <GraphViews.stage id={"map-" <> @chain.id} points={@graph.points} />
            <a class="sm-selection" href="#event-inspector" data-selection></a>
            <div class="sm-bottom">
              <span>Earlier</span><svg role="img" data-overview aria-label="Timeline overview"></svg><span>Latest</span>
            </div>
          </div>
          <aside id="event-inspector" class="sm-detail">
            <div class="sm-index">
              <span data-position></span>
              <button type="button" data-move="-1" aria-label="Previous event">←</button>
              <button type="button" data-move="1" aria-label="Next event">→</button>
            </div>
            <select aria-label="Jump to an event" data-jump></select>
            <div class="sm-reading" data-reading aria-live="polite"></div>
            <a href={@route} data-permalink>Link to event ↗</a>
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
        <.link :if={!@demo?} patch={@route <> "?show=workbench"} class="rd-action">Timeline &amp; tools ↗</.link>
        <a :if={@demo?} href="/inventory?show=riders" class="rd-action">Explore inputs ↗</a>
        <a href="/watching" class="rd-end">Watching →</a>
      </div>
      <section :if={@graph.responses != []} class="rd-section">
        <h2>Other readings</h2>
        <a :for={reply <- @graph.responses} class="rd-row" href={reply.href}><small>{reply.relation}</small>{reply.title} ↗</a>
      </section>
      <details :if={@graph.points != []} class="rd-list">
        <summary>All events · {length(@graph.points)}</summary>
        <div :for={point <- @graph.points} class="rd-entry">
          <small>{point.date}</small>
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
