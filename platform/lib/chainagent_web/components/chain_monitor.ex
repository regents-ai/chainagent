defmodule ChainagentWeb.Components.ChainMonitor do
  @moduledoc """
  A full-screen reading of the same chain as CHAIN.RECON. The activity strip
  traces the current graph's records, not past versions of the owner's draft.
  """
  use ChainagentWeb, :html

  alias Chainagent.Research.MarketPrice
  alias ChainagentWeb.Components.{ChainParts, MarketTrail}
  alias Regent.{Charts, Icons}

  attr :chain, :map, required: true
  attr :graph, :map, required: true
  attr :attachments, :list, required: true
  attr :closes, :map, required: true
  attr :back, :string, required: true
  attr :series, :map, default: nil
  attr :arrivals, :map, default: nil
  attr :quotes, :map, default: nil
  attr :demo_events, :list, default: nil
  attr :stale, :boolean, required: true

  def monitor(assigns) do
    chain = assigns.chain
    graph = assigns.graph
    nodes = Map.new(graph.nodes, &{&1.id, &1})
    events = assigns.demo_events || activity(chain, nodes, assigns.attachments, assigns)
    agents = Enum.count(events, & &1.machine)

    counts = [
      {"Nodes", length(chain.nodes)},
      {"Links", length(chain.links)},
      {"Sources", chain.source_count},
      {"Agent / Jev", agents},
      {"Supporting", chain.supporting_count},
      {"Disputing", chain.disputing_count}
    ]

    assigns =
      assign(assigns,
        events: events,
        counts: counts,
        agents: agents,
        prices: price_points(chain.market, assigns.closes),
        scene: %{
          nodes: Enum.map(graph.nodes, &Map.take(&1, [:id, :hop, :tone, :code, :importance])),
          edges:
            Enum.map(graph.edges, &Map.take(&1, [:id, :raw_id, :from, :to, :tone, :relation])),
          selected: graph.selected_id
        }
      )

    ~H"""
    <dialog
      id={"monitor-#{@chain.id}"}
      class="cm"
      open
      aria-labelledby="cm-title"
      phx-hook="ChainMonitor"
      phx-mounted={JS.ignore_attributes(["open", "data-glass-ready"])}
      data-demo={@demo_events && "true"}
      data-scene={Jason.encode!(@scene)}
      data-stale={to_string(@stale)}
    >
      <header class="cm-top">
        <div class="cm-brand"><Icons.icon name="activity" /> Chain Monitor</div>
        <span :if={@demo_events} class="cm-private">Simulated demo</span>
        <span :if={!@demo_events} class="cm-ref">REV {String.pad_leading(
          to_string(@chain.revision),
          3,
          "0"
        )}</span>
        <h1 id="cm-title">{@chain.title}</h1>
        <span :if={@chain.visibility == :private} class="cm-private">Private</span>
        <span class="cm-status" data-status>{if @stale, do: "Stale", else: "Connecting"}</span>
        <button type="button" class="cm-action cm-full" data-full hidden aria-label="Enter fullscreen">
          <Icons.icon name="maximize" />
        </button>
        <.link
          class="cm-action"
          patch={(!@demo_events && @back) || nil}
          navigate={@demo_events && @back}
          data-exit
          aria-label="Close monitor"
          title="Close monitor (Esc)"
        >
          <Icons.icon name="x" />
        </.link>
      </header>
      <div class="cm-body">
        <aside class="cm-left">
          <section class="cm-summary">
            <h2><Icons.icon name="scan-line" /> Chain snapshot</h2>
            <p>{@chain.claim}</p>
            <dl>
              <div :for={{label, value} <- @counts}>
                <dt>{label}</dt>
                <dd>{value}</dd>
              </div>
            </dl>
          </section>
          <MarketTrail.panel :if={@series} series={@series} arrivals={@arrivals} quotes={@quotes} />
          <section class="cm-graph">
            <h2>
              <Icons.icon name="network" /> Causal map
              <span>{ChainagentWeb.Format.count(
                if(@chain.nodes == [], do: 0, else: @graph.hops),
                "hop",
                "hops"
              )}</span>
            </h2>
            <svg viewBox="0 0 300 105" data-map aria-hidden="true" phx-update="ignore" id="cm-map"></svg>
            <div class="cm-key">
              <span data-tone="fact">Evidence</span><span data-tone="support">Support</span><span data-tone="dispute">Dispute</span>
            </div>
          </section>
          <section class="cm-index">
            <h2><Icons.icon name="layers" /> Node index <span>{length(@graph.nodes)}</span></h2>
            <div class="cm-list">
              <button
                :for={node <- @graph.nodes}
                type="button"
                data-node={node.id}
                data-href={node.href}
                data-meta={node.meta}
                data-tone={node.tone}
                title={node.title}
              >
                <b>{node.code}</b>
                <span>{node.title}</span>
              </button>
            </div>
          </section>
        </aside>
        <div class="cm-centre">
          <div class="cm-stage-head">
            <h2><Icons.icon name="layers" /> Time map</h2>
            <div class="cm-scale" role="group" aria-label="Time scale">
              <button
                type="button"
                data-scale="elapsed"
                aria-pressed="true"
                title="Space events by time between records"
              >
                Elapsed
              </button>
              <button
                type="button"
                data-scale="order"
                aria-pressed="false"
                title="Give each event equal space"
              >
                Order
              </button>
            </div>
            <button
              type="button"
              class="cm-reset"
              data-reset
              aria-label="Reset view"
              title="Reset view"
            >
              <Icons.icon name="rotate-ccw" /><span>Reset</span>
            </button>
          </div>
          <div class="cm-stage">
            <div class="cm-coordinate">
              <span data-clock></span>
              <span data-angles aria-hidden="true"></span>
            </div>
            <div
              class="cm-object"
              data-stage
              tabindex="0"
              role="group"
              aria-label="Time map. Newer events are higher. Drag or use the arrow keys to rotate. Drag the time ruler or select a mark to inspect an event."
            >
              <canvas id="cm-glass-canvas" phx-update="ignore" aria-hidden="true"></canvas>
              <svg
                id="cm-volume"
                data-volume
                phx-update="ignore"
                aria-hidden="true"
              ></svg>
              <div class="cm-tooltip" data-tooltip hidden></div>
            </div>
            <div class="cm-hint">
              <span><i></i> Node</span><span><i></i> Action</span>
              <span :if={length(@events) > 1} data-ruler-hint>Drag ruler to scrub</span>
              <span><Icons.icon name="rotate-3d" /> Drag to rotate</span>
            </div>
          </div>
          <label class="cm-spread">
            Time depth
            <input type="range" min="0" max="100" value="70" data-spread /><output>70%</output>
          </label>
          <section class="cm-detail" aria-label="Selection">
            <div class="cm-context">
              <b data-code></b><span data-info></span>
              <a data-inspect hidden>Open node ↗</a>
            </div>
            <h3 data-title></h3>
            <p data-detail></p>
            <a data-source hidden></a>
          </section>
        </div>
        <aside class="cm-right">
          <section class="cm-activity">
            <h2><Icons.icon name="audio-lines" /> Activity <span>UTC</span></h2>
            <div class="cm-tabs" role="group" aria-label="Activity filter">
              <button type="button" data-filter="all" aria-pressed="true">All {length(@events)}</button>
              <button :if={!@demo_events} type="button" data-filter="agents" aria-pressed="false">Agents &amp; Jev {@agents}</button>
              <button :if={@demo_events} type="button" data-filter="decisions" aria-pressed="false">Decisions {@chain.source_count}</button>
            </div>
            <div class="cm-list" data-log>
              <button
                :for={event <- Enum.reverse(@events)}
                type="button"
                id={"cm-#{event.id}"}
                data-event={event.id}
                data-at={DateTime.to_unix(event.at, :microsecond)}
                data-target={event.node}
                data-origin={event.from}
                data-tone={event.tone}
                data-machine={to_string(event.machine)}
                data-decision={@demo_events && event.kind == "Reviewer · Decision" && "true"}
                data-description={event.detail}
                data-source-path={event.source && ~p"/sources/#{event.source.id}"}
                title={event.title}
              >
                <b>{event.kind}</b>
                <time datetime={DateTime.to_iso8601(event.at)}>{Calendar.strftime(
                  event.at,
                  "%d %b %H:%M:%S.%f"
                )
                |> String.slice(0, 19)}</time>
                <span>{event.title}</span>
              </button>
              <p class="cm-empty" data-no-events hidden>
                No agent actions or labels on this chain yet.
              </p>
              <p :if={@events == []} class="cm-empty">Activity starts when a node is added.</p>
            </div>
          </section>
          <section :if={@chain.market} class="cm-market">
            <.link navigate={~p"/markets/#{@chain.market.id}"}>{@chain.market.outcome} ↗</.link>
            <Charts.line
              id="cm-prices"
              label="Market · daily closes"
              series={[%{name: @chain.market.outcome, points: @prices}]}
              trend
              fill
              phx-hook="ParticleChart"
            />
          </section>
          <section :if={@demo_events} class="cm-sources">
            <h2>Decision log</h2>
            <div class="cm-list">
              <button
                :for={event <- Enum.reverse(@demo_events)}
                :if={event.kind == "Reviewer · Decision"}
                type="button"
                data-jump={event.id}
                data-tone={event.tone}
              >
                <span>{event.title}</span>
              </button>
            </div>
          </section>
          <section :if={!@demo_events} class="cm-sources">
            <h2><Icons.icon name="radio" /> Sources <span>{@chain.source_count}</span></h2>
            <div class="cm-list">
              <.link
                :for={src <- sources(@chain)}
                navigate={~p"/sources/#{src.id}"}
                title={src.title || src.url}
              >
                <span>{src.title || src.url}<small>{ChainParts.publisher(src)}</small></span>
                <b>{elem(ChainParts.label_mark(src.label), 0)}</b>
              </.link>
              <p :if={@chain.source_count == 0} class="cm-empty">No citations yet.</p>
            </div>
          </section>
        </aside>
      </div>
      <footer :if={@events != []} class="cm-transport">
        <button type="button" data-play class="cm-play" disabled={length(@events) == 1}>
          <Icons.icon name="play" /><Icons.icon name="pause" /><span>Replay</span>
        </button>
        <button type="button" data-step="-1" aria-label="Previous event"><Icons.icon name="chevron-left" /></button>
        <div class="cm-history">
          <div class="cm-bars" aria-hidden="true">
            <i :for={event <- @events} data-tone={event.tone} data-kind={event.kind}></i>
          </div>
          <input
            type="range"
            min="0"
            max={length(@events) - 1}
            value={length(@events) - 1}
            aria-label="Recorded activity, oldest to newest"
            data-seek
          />
        </div>
        <button type="button" data-step="1" aria-label="Next event"><Icons.icon name="chevron-right" /></button>
        <output data-position></output>
        <button type="button" data-latest>Latest</button>
      </footer>
    </dialog>
    """
  end

  defp sources(chain) do
    chain.nodes
    |> Enum.flat_map(& &1.citations)
    |> Enum.map(& &1.source)
    |> Enum.uniq_by(& &1.id)
  end

  defp price_points(nil, _), do: []

  defp price_points(market, closes) do
    closes
    |> Map.values()
    |> Enum.sort_by(& &1.hour, DateTime)
    |> Enum.map(fn price ->
      %{
        at: price.hour,
        value: Decimal.to_float(price.price),
        figure: MarketPrice.figure(price.price, market.unit),
        time: Calendar.strftime(price.hour, "%d %b")
      }
    end)
  end

  defp activity(chain, nodes, attachments, assigns) do
    changes =
      for node <- chain.nodes do
        entry(node, node.id, "Node added", nodes[node.id].title, nodes[node.id].tone,
          agent: node.via_agent_id != nil,
          detail: nodes[node.id].meta
        )
      end

    links =
      for link <- chain.links do
        relation =
          if link.relation == :related,
            do: "relates to",
            else: String.replace(to_string(link.relation), "_", " ")

        from = nodes[link.from_node_id]
        to = nodes[link.to_node_id]
        tone = Map.get(%{contradicts: "dispute", supports: "support"}, link.relation, "fact")

        entry(link, to.id, "Link", "#{from.code} #{relation} #{to.code}", tone,
          from: from.id,
          detail: "“#{from.title}” #{relation} “#{to.title}”"
        )
      end

    related =
      for att <- attachments, node = nodes["att-#{att.id}"] do
        entry(att, node.id, "Attached", node.title, node.tone,
          agent: att.via_agent_id != nil,
          detail: node.meta
        )
      end

    fresh =
      for s <- (assigns.arrivals && assigns.arrivals.value) || [], s.labelled_at do
        entry(s, assigns.series.node, "Jev", MarketTrail.reading(s), to_string(s.label),
          at: s.labelled_at,
          source: s,
          detail:
            "#{ChainParts.label_reason(s.label_reason)} · #{s.label_model} · New market observation"
        )
      end

    Enum.sort_by(
      changes ++ links ++ related ++ source_activity(chain) ++ fresh,
      & &1.at,
      DateTime
    )
  end

  defp source_activity(chain) do
    cited = for n <- chain.nodes, c <- n.citations, do: c

    citations =
      for c <- cited do
        entry(c, c.node_id, "Citation", c.source.title || c.source.url, "fact",
          agent: c.via_agent_id != nil,
          source: c.source,
          detail: ChainParts.publisher(c.source)
        )
      end

    labels =
      for c <- Enum.uniq_by(cited, & &1.source_id),
          src = c.source,
          src.labelled_at && src.label do
        {word, _} = ChainParts.label_mark(src.label)

        entry(src, c.node_id, "Jev", "#{word} · #{src.title || src.url}", to_string(src.label),
          at: src.labelled_at,
          source: src,
          detail:
            "#{ChainParts.label_reason(src.label_reason)} · #{src.label_model} · #{ChainParts.label_basis(src.label_basis)}"
        )
      end

    citations ++ labels
  end

  defp entry(record, node, kind, title, tone, opts) do
    %{
      id: record.id,
      node: node,
      kind: if(opts[:agent], do: "Agent · " <> kind, else: kind),
      title: title,
      tone: tone,
      at: opts[:at] || record.inserted_at,
      from: opts[:from],
      machine: opts[:agent] || kind == "Jev",
      detail: opts[:detail],
      source: opts[:source]
    }
  end
end
