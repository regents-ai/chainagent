defmodule ChainagentWeb.Components.MonitorDemo do
  @moduledoc """
  One fictional case for the Monitor and Inventory. Dates, actions and sources
  are replay data only. Nothing is written to a feed, a Take or a chain.
  """
  use ChainagentWeb, :html

  alias Chainagent.Research.DataCatalog
  alias ChainagentWeb.Components.{ChainMonitor, ResearchDesk, SemanticChain}

  @title "Will Meridian activate its upgrade on Friday?"
  @start ~U[2026-12-10 14:00:00Z]
  # Each row advances one of three threads: software, operators and timing.
  @observations [
    {"geth_releases", 1, "Release candidate signed", "Two maintainers signed the same build."},
    {"ethresearch", -1, "Operators split over the deadline",
     "Only 54% have confirmed. Activation requires 80%."},
    {"ethereum_blog", 1, "Friday window reserved",
     "The release calendar still lists Friday at noon."},
    {"lobsters", -1, "Rehearsal stalls at block 840",
     "The test network stopped after the first restart."},
    {"the_block", 1, "Three large operators commit",
     "Confirmed capacity rises to 72%, still short of quorum."},
    {"coindesk", -1, "A delay makes the headlines",
     "An operator requests another day to test the patch."},
    {"geth_releases", 1, "Restart patch lands", "The failing test passes on a fresh node."},
    {"base_blog", -1, "A relay misses the cutover",
     "One operator cannot confirm readiness until the relay catches up."},
    {"hn_frontpage", 0, "Delay story circulates again",
     "The post cites the same interview. Count it only once."},
    {"optimism_releases", 1, "Second client passes",
     "Two independent clients now reach the same block."},
    {"flashbots_writings", 1, "Relay traffic recovers",
     "The missing operator confirms. Coverage reaches 83%."},
    {"the_block", -1, "Final vote moved back",
     "A later vote leaves only two hours to distribute the build."},
    {"ethresearch", 1, "Full rehearsal completes",
     "All three test groups finish without a restart."},
    {"coindesk", 1, "Quorum holds through the vote",
     "Operators covering 87% approve the final build."},
    {"ethereum_blog", 1, "Friday activation confirmed",
     "The release team keeps the original slot. Execution is still pending."}
  ]

  def title, do: @title

  def observations do
    @observations
    |> Enum.with_index(1)
    |> Enum.map(fn {{key, direction, title, detail}, i} ->
      %{
        id: "ev-#{i}",
        input: key,
        delta: direction,
        title: title,
        detail: detail,
        at: DateTime.add(@start, i * 33, :second),
        order: i
      }
    end)
  end

  def story do
    records = observations()

    points =
      for row <- records do
        branch = rem(row.order - 1, 3)
        {:ok, input} = DataCatalog.fetch(row.input)
        verdict = %{1 => "Supports", -1 => "Challenges", 0 => "No change"}[row.delta]

        %{
          id: row.id,
          title: row.title,
          kind: Enum.at(["Software", "Operators", "Timing"], branch),
          lane: branch,
          tone: tone(row.delta),
          agent: true,
          detail: row.detail,
          date: Calendar.strftime(row.at, "%d %b · %H:%M:%S UTC"),
          href: nil,
          sources: [
            %{by: "Scout · Simulated input", title: input.publisher, href: nil},
            %{by: "Analyst · Link", title: "Trace " <> demo_node(row).code, href: nil},
            %{by: "Reviewer · Decision", title: verdict, href: nil}
          ],
          verdict: verdict
        }
      end

    links =
      for row <- records, row.order > 3, do: Map.take(demo_link(row), [:from, :to, :relation])

    %{points: points, links: links ++ dependencies(), responses: []}
  end

  # The three release conditions meet at the decision. These links carry no
  # extra activity records and never count as additional evidence.
  defp dependencies do
    for {from, to, relation} <- [
          {4, 6, "bears_on"},
          {7, 11, "supports"},
          {13, 15, "supports"},
          {14, 15, "supports"}
        ] do
      %{
        id: "cross-#{from}",
        from: "ev-#{from}",
        to: "ev-#{to}",
        relation: relation,
        tone: if(relation == "supports", do: "support", else: "fact")
      }
    end
  end

  def page(%{monitor?: false} = assigns) do
    chain = %{
      id: "demo",
      claim: @title,
      visibility: :public,
      source_count: length(@observations),
      description:
        "On track. Both clients passed, 87% of operators approved and the Friday slot is confirmed. Activation is still pending."
    }

    assigns = assign(assigns, chain: chain, graph: story())

    ~H"""
    <SemanticChain.page chain={@chain} graph={@graph} node_id={@node_id}>
      <:watch><ResearchDesk.watch id="watch-demo" chain="demo" /></:watch>
    </SemanticChain.page>
    """
  end

  def page(assigns) do
    records = observations()
    nodes = Enum.map(records, &demo_node/1)
    links = Enum.map(records, &demo_link/1) ++ dependencies()

    root = %{
      id: "claim",
      code: "CLM",
      title: @title,
      tone: "signal",
      hop: 0,
      importance: 3,
      href: nil,
      meta: "Fictional network upgrade · software, operators and timing"
    }

    selected = Enum.find_value(nodes, &(&1.id == assigns.node_id && &1.id))
    graph = %{nodes: [root | nodes], edges: links, hops: 5, selected_id: selected}

    chain = %{
      id: "de04ca5e",
      title: @title,
      claim:
        "A fictional release team needs two working clients, 80% operator support and a confirmed time slot.",
      visibility: :public,
      nodes: nodes,
      links: links,
      source_count: length(records),
      market: nil,
      supporting_count: Enum.count(records, &(&1.delta == 1)),
      disputing_count: Enum.count(records, &(&1.delta == -1))
    }

    assigns =
      assign(assigns,
        chain: chain,
        graph: graph,
        selected: selected,
        events: Enum.flat_map(records, &events/1)
      )

    ~H"""
    <article id="chain-monitor-page">
      <ChainMonitor.monitor
        chain={@chain}
        graph={@graph}
        demo_events={@events}
        attachments={[]}
        closes={%{}}
        back={if @selected, do: ~p"/chains/demo?#{[node: @selected]}", else: ~p"/chains/demo"}
        stale={false}
      />
    </article>
    """
  end

  defp demo_node(record) do
    %{
      id: record.id,
      title: record.title,
      meta: record.detail,
      href: nil,
      code:
        Enum.at(["BLD", "OPS", "ETA"], rem(record.order - 1, 3)) <> "-#{div(record.order + 2, 3)}",
      tone: tone(record.delta),
      importance: 1,
      hop: div(record.order + 2, 3)
    }
  end

  defp demo_link(%{order: i} = record) do
    id = "link-#{i}"

    %{
      id: id,
      raw_id: id,
      from: if(i <= 3, do: "claim", else: "ev-#{i - 3}"),
      to: record.id,
      tone: tone(record.delta),
      relation: "related"
    }
  end

  defp tone(1), do: "support"
  defp tone(-1), do: "dispute"
  defp tone(0), do: "fact"

  defp events(record) do
    link = demo_link(record)
    decision = %{1 => "Supports", -1 => "Challenges", 0 => "No change"}[record.delta]

    observation = %{
      id: record.id,
      node: record.id,
      from: nil,
      title: record.title,
      kind: "Scout · Input",
      at: record.at,
      machine: true,
      tone: "fact",
      detail: record.detail,
      source: nil
    }

    [
      observation,
      %{
        observation
        | id: link.id,
          kind: "Analyst · Link",
          at: DateTime.add(record.at, 9),
          from: link.from,
          tone: "signal",
          title: "Trace " <> demo_node(record).code
      },
      %{
        observation
        | id: "vote-#{record.order}",
          kind: "Reviewer · Decision",
          at: DateTime.add(record.at, 20),
          tone: link.tone,
          title: decision <> " · " <> record.title,
          detail: decision <> ". " <> record.detail
      }
    ]
  end
end
