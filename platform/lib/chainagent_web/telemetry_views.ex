defmodule ChainagentWeb.TelemetryViews do
  @moduledoc """
  Builds JSON-ready telemetry payloads for Chainagent's three dark-ground
  instrument stages (`ChainagentWeb.Components.TelemetryStage`):

    * `pipeline_payload/5` (`PACKET.FLOW // data.pipeline`) on the Feed
      (and secondary mode on the Public Lake): a five-stage flow from
      Streams through the Input Lake, Jev's labels, curation hubs, and
      published Chains & Takes, with per-node sparklines and flagged items.

    * `chain_payload/4` (`CHAIN.RECON // causal.layered`) on a Chain page:
      a left-to-right layered causal graph rooted at the chain's Claim,
      layered by causal hops, with attached Supporting and Disputing chains
      and a synchronized discovery rail.

    * `lake_payload/5` (`LIDAR.SCAN // lake.terrain`) on the Public Lake:
      an isometric 3D point-cloud heightfield, wireframe stream/publisher
      towers sized by signal and citation volume, a signal histogram, and an
      embedded `pipeline` view for instant switching.

  Every payload reads real Chainagent records when present and falls back to
  `ChainagentWeb.AgentShowcase` only when an active slice is empty, marking
  `sample: true` so the HUD labels illustrative data explicitly.
  """

  alias Chainagent.Research.Slice
  alias ChainagentWeb.{AgentShowcase, TimeZone}
  alias ChainagentWeb.Components.ChainParts

  @max_streams 5
  @max_outputs 6
  @max_findings 12
  @terrain_size 18
  @histogram_bins 14

  @doc """
  Builds the five-stage `PACKET.FLOW` payload for `/feed`.
  """
  def pipeline_payload(placed_items, takes, chains, slice, opts \\ []) do
    showcase? = Keyword.get(opts, :showcase?, false)
    time_zone = Keyword.get(opts, :time_zone, "UTC")

    if showcase? or (placed_items == [] and takes == [] and chains == []) do
      sample_pipeline_payload(slice)
    else
      live_pipeline_payload(placed_items, takes, chains, slice, time_zone)
    end
  end

  @doc """
  Builds a sample `CHAIN.RECON` causal graph payload from `AgentShowcase` when
  no public chains exist yet (`sample: true`).
  """
  def sample_chain_payload(order \\ "newest") do
    chains = AgentShowcase.research_chains(order)
    chain = List.first(chains)
    by_key = Map.new(chains, &{&1.key, &1})

    evidence_nodes = sample_evidence_nodes(chain)
    point_node = sample_point_node(chain)

    links =
      Enum.map(evidence_nodes, fn ev ->
        %{from_node_id: ev.id, to_node_id: point_node.id, relation: :supports}
      end)

    attached =
      sample_attached_chains(chain.supports, :supports, by_key) ++
        sample_attached_chains(chain.disputes, :disputes, by_key)

    synthetic = %{
      id: "sample-#{chain.key}",
      title: chain.title,
      claim: chain.claim,
      first_on: chain.first_on,
      nodes: evidence_nodes ++ [point_node],
      links: links
    }

    synthetic
    |> chain_payload(attached, point_node.id, [])
    |> Map.put(:sample, true)
    |> Map.update!(:nodes, &Enum.map(&1, fn n -> rewrite_sample_href(n) end))
    |> Map.update!(:discovered, &Enum.map(&1, fn d -> rewrite_sample_href(d) end))
  end

  defp sample_evidence_nodes(chain) do
    (chain.sources || [])
    |> Enum.with_index(1)
    |> Enum.map(fn {src, idx} ->
      %{
        id: "sample-ev-#{src.id}",
        kind: :evidence,
        title: src.title,
        event_on: chain.first_on,
        importance: if(idx == 1, do: 5, else: 4),
        citations: [
          %{source: %{label: src.label, publisher: src.publisher, published_on: chain.first_on}}
        ]
      }
    end)
  end

  defp sample_point_node(chain) do
    %{
      id: "sample-pt-#{chain.key}",
      kind: :point,
      title: chain.title,
      event_on: chain.last_on,
      importance: 5,
      citations: []
    }
  end

  defp sample_attached_chains(keys, stance, by_key) do
    prefix = if stance == :supports, do: "sup", else: "dis"

    Enum.map(keys || [], fn key ->
      target = Map.get(by_key, key)

      %{
        id: "#{prefix}-#{key}",
        stance: stance,
        counted: true,
        hidden: false,
        attached_chain: target && Map.put(target, :id, "sample-#{key}")
      }
    end)
  end

  defp rewrite_sample_href(%{id: "att-sup-" <> key} = item),
    do: %{item | href: "/feed#sample-chain-#{key}"}

  defp rewrite_sample_href(%{id: "att-dis-" <> key} = item),
    do: %{item | href: "/feed#sample-chain-#{key}"}

  defp rewrite_sample_href(item), do: item

  @doc """
  Builds the layered `CHAIN.RECON` causal graph payload for `/chains/:id`.
  """
  def chain_payload(chain, attached, selected_id, hidden_relations, opts \\ []) do
    to_path = Keyword.get(opts, :to_path)
    hidden = MapSet.new(hidden_relations || [])
    nodes = chain.nodes || []
    links = Enum.reject(chain.links || [], &MapSet.member?(hidden, &1.relation))
    counted_attached = Enum.filter(attached || [], &(&1.counted and not &1.hidden))

    node_hops = assign_hops(nodes, links)
    max_inner_hop = node_hops |> Map.values() |> Enum.max(fn -> 1 end)
    attached_hop = max_inner_hop + 1

    root_node = build_claim_root_node(chain, nodes, links)

    inner_nodes =
      nodes
      |> Enum.with_index(1)
      |> Enum.map(fn {node, idx} ->
        build_chain_node(node, idx, Map.get(node_hops, node.id, 1), to_path)
      end)

    top_attached = Enum.take(counted_attached, 8)

    attached_nodes =
      top_attached
      |> Enum.with_index(1)
      |> Enum.map(fn {att, idx} -> build_attached_node(att, idx, attached_hop) end)

    all_nodes = [root_node | inner_nodes] ++ attached_nodes
    edges = build_chain_edges(nodes, links, top_attached, node_hops)
    total_hops = if attached_nodes == [], do: max_inner_hop, else: attached_hop
    hop_dates = build_hop_dates(nodes, node_hops, total_hops)
    discovered = build_discovered_rail(inner_nodes ++ attached_nodes)
    counts = count_chain_node_kinds(inner_nodes)

    %{
      kind: "chain",
      sample: false,
      editable: Keyword.get(opts, :editable?, false),
      title: "CHAIN.RECON // causal.layered",
      root_label: truncate_slug(chain.title || "chain", 26),
      selected_id: selected_id,
      hops: total_hops,
      hop_dates: hop_dates,
      nodes: all_nodes,
      edges: edges,
      discovered: discovered,
      summary: %{
        nodes: length(all_nodes),
        edges: length(edges),
        hops: total_hops,
        evidence: counts.evidence,
        points: counts.point,
        series: counts.series,
        supporting: Enum.count(counted_attached, &(&1.stance == :supports)),
        disputing: Enum.count(counted_attached, &(&1.stance == :disputes))
      },
      cmd:
        "recon --chain #{short_ref(chain.id)} --layout layered --hops #{total_hops} --links #{length(links)}"
    }
  end

  defp build_claim_root_node(chain, nodes, links) do
    %{
      id: "claim",
      raw_id: nil,
      code: "CLM-00",
      hop: 0,
      kind: "claim",
      label: truncate_slug(chain.title || chain.claim || "claim", 22),
      title: chain.claim || chain.title || "Claim",
      date: first_date_label(chain),
      importance: 5,
      tone: "fact",
      badge: "CLAIM",
      meta:
        "#{ChainagentWeb.Format.count(length(nodes), "node", "nodes")} · #{ChainagentWeb.Format.count(length(links), "link", "links")}",
      href: nil,
      patch: false
    }
  end

  defp build_discovered_rail(items) do
    items
    |> Enum.sort_by(fn n -> {n.hop, n.date, n.code} end, :desc)
    |> Enum.with_index()
    |> Enum.map(fn {n, idx} ->
      %{
        id: n.id,
        raw_id: n.raw_id,
        code: n.code,
        hop: n.hop,
        kind: n.kind,
        badge: n.badge,
        tone: n.tone,
        title: n.title,
        meta: n.meta,
        stamp: format_step_stamp(idx),
        href: n.href,
        patch: n.patch
      }
    end)
  end

  defp count_chain_node_kinds(inner_nodes) do
    Enum.reduce(inner_nodes, %{evidence: 0, point: 0, series: 0, chain: 0}, fn n, acc ->
      case n.kind do
        "evidence" -> Map.update!(acc, :evidence, &(&1 + 1))
        "point" -> Map.update!(acc, :point, &(&1 + 1))
        "series" -> Map.update!(acc, :series, &(&1 + 1))
        "chain" -> Map.update!(acc, :chain, &(&1 + 1))
        _other -> acc
      end
    end)
  end

  @doc """
  Builds the 3D `LIDAR.SCAN` spatial scanner payload (with an embedded
  `PACKET.FLOW` view) for `/lake`.
  """
  def lake_payload(items, streams, counts, slice, opts \\ []) do
    showcase? = Keyword.get(opts, :showcase?, false)
    sample_stream = Keyword.get(opts, :sample_stream)
    label_filter = Keyword.get(opts, :label)
    time_zone = Keyword.get(opts, :time_zone, "UTC")

    {records, sample?} =
      if showcase? do
        {normalize_sample_lake_items(AgentShowcase.lake_sources(sample_stream, label_filter)),
         true}
      else
        {normalize_live_lake_items(items || [], time_zone), false}
      end

    clusters = build_lake_clusters(records, streams || [], sample?)
    towers = position_towers(clusters)
    terrain = build_terrain_grid(towers, records)
    histogram = build_signal_histogram(records, towers)

    totals =
      if sample? do
        %{
          arrived: length(records),
          signal: Enum.count(records, &(&1.label == :signal)),
          fact: Enum.count(records, &(&1.label == :fact)),
          hype: Enum.count(records, &(&1.label == :hype))
        }
      else
        c = counts || %{arrived: length(records), signal: 0, fact: 0, hype: 0}

        %{
          arrived: Map.get(c, :arrived, length(records)),
          signal: Map.get(c, :signal, 0),
          fact: Map.get(c, :fact, 0),
          hype: Map.get(c, :hype, 0)
        }
      end

    logs =
      towers
      |> Enum.with_index(1)
      |> Enum.map(fn {tower, idx} ->
        %{
          id: tower.id,
          code: tower.code,
          stamp: format_step_stamp(idx - 1),
          line:
            "LOCK #{tower.code} #{tower.name} · #{tower.items} src · #{tower.signal} SIG / #{tower.fact} FACT",
          tone: tower.tone,
          href: tower.href
        }
      end)

    embedded_pipeline = build_lake_pipeline(records, slice, sample?)

    %{
      kind: "lake",
      sample: sample?,
      title: "LIDAR.SCAN // lake.terrain",
      slice: slice_label(slice),
      terrain: %{
        size: @terrain_size,
        heights: terrain
      },
      towers: towers,
      histogram: histogram,
      logs: logs,
      summary: %{
        points: @terrain_size * @terrain_size * 4,
        objects: length(towers),
        arrived: totals.arrived,
        signal: totals.signal,
        fact: totals.fact,
        hype: totals.hype,
        p95: histogram.p95,
        avg: histogram.avg
      },
      pipeline: embedded_pipeline,
      cmd:
        "lidar --lake #{slice_size_word(slice)} --clusters #{length(towers)} --arrived #{totals.arrived}"
    }
  end

  # ---- Live & Sample Pipeline Builders ----

  defp live_pipeline_payload(placed_items, takes, chains, slice, _time_zone) do
    items = Enum.map(placed_items, & &1.item)

    stream_groups =
      items
      |> Enum.group_by(&origin_name/1)
      |> Enum.sort_by(fn {_name, list} -> -length(list) end)
      |> Enum.take(@max_streams)

    stream_nodes =
      if stream_groups == [] do
        [
          pipeline_node(
            "str-public",
            0,
            "STR-01",
            "public.streams",
            "Public Streams",
            max(length(chains) + length(takes), 1),
            "fact",
            "/lake"
          )
        ]
      else
        stream_groups
        |> Enum.with_index(1)
        |> Enum.map(fn {{name, list}, idx} ->
          pipeline_node(
            "str-#{idx}",
            0,
            pad_code("STR", idx),
            slugify_dot(name),
            name,
            length(list),
            dominant_label_tone(list),
            "/lake"
          )
        end)
      end

    stream_id_by_name =
      stream_groups
      |> Enum.with_index(1)
      |> Map.new(fn {{name, _list}, idx} -> {name, "str-#{idx}"} end)

    lake_buckets = [
      {"lake-stream", "LAK-01", "stream.ingest", "Stream intake",
       Enum.count(items, &(&1.stream != nil)), "fact"},
      {"lake-saved", "LAK-02", "saved.links", "Saved links",
       Enum.count(items, &(&1.stream == nil and is_nil(&1.market_id))), "signal"},
      {"lake-cited", "LAK-03", "cited.pool", "Cited sources", max(length(placed_items), 1),
       "support"}
    ]

    lake_nodes =
      Enum.map(lake_buckets, fn {id, code, label, title, count, tone} ->
        pipeline_node(id, 1, code, label, title, count, tone, "/lake")
      end)

    fact_count = Enum.count(items, &(&1.label == :fact))
    signal_count = Enum.count(items, &(&1.label == :signal))
    hype_count = Enum.count(items, &(&1.label == :hype))
    unlabelled_count = Enum.count(items, &is_nil(&1.label))

    jev_nodes =
      [
        pipeline_node(
          "jev-signal",
          2,
          "JEV-01",
          "jev.signal",
          "Jev · Signal",
          signal_count,
          "signal",
          "/lake?label=signal"
        ),
        pipeline_node(
          "jev-fact",
          2,
          "JEV-02",
          "jev.fact",
          "Jev · Fact",
          fact_count,
          "fact",
          "/lake?label=fact"
        ),
        pipeline_node(
          "jev-hype",
          2,
          "JEV-03",
          "jev.hype",
          "Jev · Hype",
          hype_count,
          "hype",
          "/lake?label=hype"
        ),
        pipeline_node(
          "jev-queue",
          2,
          "JEV-04",
          "jev.queue",
          "Jev · Intake",
          unlabelled_count,
          "neutral",
          "/lake"
        )
      ]
      |> Enum.reject(&(&1.id == "jev-queue" and &1.count == 0))

    curation_nodes = [
      pipeline_node(
        "cur-chains",
        3,
        "CUR-01",
        "chain.place",
        "Chain placement",
        max(length(placed_items), length(chains)),
        "support",
        "/feed"
      ),
      pipeline_node(
        "cur-takes",
        3,
        "CUR-02",
        "take.desk",
        "Autotake desk",
        max(length(takes), 1),
        "signal",
        "/board"
      ),
      pipeline_node(
        "cur-verify",
        3,
        "CUR-03",
        "evidence.ref",
        "Evidence checks",
        max(fact_count + signal_count, 1),
        "fact",
        "/feed"
      )
    ]

    output_nodes = build_live_output_nodes(chains, takes)
    all_nodes = stream_nodes ++ lake_nodes ++ jev_nodes ++ curation_nodes ++ output_nodes

    edges =
      build_pipeline_edges(
        stream_nodes,
        lake_nodes,
        jev_nodes,
        curation_nodes,
        output_nodes
      )

    findings =
      build_live_findings(
        placed_items,
        chains,
        takes,
        stream_id_by_name,
        edges
      )

    finalize_pipeline(
      all_nodes,
      edges,
      findings,
      %{
        signal: signal_count,
        fact: fact_count,
        hype: hype_count,
        chains: length(chains),
        takes: length(takes)
      },
      slice,
      false
    )
  end

  defp sample_pipeline_payload(slice) do
    sources = AgentShowcase.lake_sources(nil, nil)
    chains = AgentShowcase.research_chains("newest")
    takes = AgentShowcase.takes()

    stream_groups =
      sources
      |> Enum.group_by(& &1.stream)
      |> Enum.sort_by(fn {_name, list} -> -length(list) end)

    stream_nodes =
      stream_groups
      |> Enum.with_index(1)
      |> Enum.map(fn {{name, list}, idx} ->
        pipeline_node(
          "str-#{idx}",
          0,
          pad_code("STR", idx),
          slugify_dot(name),
          name,
          length(list) * 14,
          dominant_sample_tone(list),
          "/lake"
        )
      end)

    stream_id_by_name =
      stream_groups
      |> Enum.with_index(1)
      |> Map.new(fn {{name, _list}, idx} -> {name, "str-#{idx}"} end)

    lake_nodes = [
      pipeline_node(
        "lake-stream",
        1,
        "LAK-01",
        "stream.ingest",
        "Stream intake",
        48,
        "fact",
        "/lake"
      ),
      pipeline_node(
        "lake-saved",
        1,
        "LAK-02",
        "saved.links",
        "Saved links",
        19,
        "signal",
        "/lake"
      ),
      pipeline_node(
        "lake-cited",
        1,
        "LAK-03",
        "cited.pool",
        "Cited sources",
        28,
        "support",
        "/lake"
      )
    ]

    signal_count = Enum.count(sources, &(&1.label == :signal))
    fact_count = Enum.count(sources, &(&1.label == :fact))
    hype_count = Enum.count(sources, &(&1.label == :hype))

    jev_nodes = [
      pipeline_node(
        "jev-signal",
        2,
        "JEV-01",
        "jev.signal",
        "Jev · Signal",
        signal_count * 12,
        "signal",
        "/lake?label=signal"
      ),
      pipeline_node(
        "jev-fact",
        2,
        "JEV-02",
        "jev.fact",
        "Jev · Fact",
        fact_count * 16,
        "fact",
        "/lake?label=fact"
      ),
      pipeline_node(
        "jev-hype",
        2,
        "JEV-03",
        "jev.hype",
        "Jev · Hype",
        hype_count * 9,
        "hype",
        "/lake?label=hype"
      )
    ]

    curation_nodes = [
      pipeline_node(
        "cur-chains",
        3,
        "CUR-01",
        "chain.place",
        "Chain placement",
        length(chains) * 7,
        "support",
        "/feed"
      ),
      pipeline_node(
        "cur-takes",
        3,
        "CUR-02",
        "take.desk",
        "Autotake desk",
        length(takes) * 5,
        "signal",
        "/board"
      ),
      pipeline_node(
        "cur-verify",
        3,
        "CUR-03",
        "evidence.ref",
        "Evidence checks",
        24,
        "fact",
        "/feed"
      )
    ]

    chain_outs =
      chains
      |> Enum.take(3)
      |> Enum.with_index(1)
      |> Enum.map(fn {chain, idx} ->
        pipeline_node(
          "out-ch-#{chain.key}",
          4,
          pad_code("CHN", idx),
          slugify_dot(chain.title),
          chain.claim,
          max(chain.source_count, 1) * 4,
          "support",
          "/feed#sample-chain-#{chain.key}"
        )
      end)

    take_outs =
      takes
      |> Enum.take(3)
      |> Enum.with_index(1)
      |> Enum.map(fn {take, idx} ->
        pipeline_node(
          "out-tk-#{take.id}",
          4,
          pad_code("TAK", idx),
          slugify_dot(take.id),
          take.title,
          round(take.return),
          "signal",
          "/board"
        )
      end)

    output_nodes = chain_outs ++ take_outs
    all_nodes = stream_nodes ++ lake_nodes ++ jev_nodes ++ curation_nodes ++ output_nodes

    edges =
      build_pipeline_edges(
        stream_nodes,
        lake_nodes,
        jev_nodes,
        curation_nodes,
        output_nodes
      )

    findings =
      sources
      |> Enum.take(@max_findings)
      |> Enum.with_index(1)
      |> Enum.map(fn {src, idx} ->
        str_id = Map.get(stream_id_by_name, src.stream, "str-1")
        jev_id = "jev-#{src.label}"
        cur_id = if src.chains == [], do: "cur-verify", else: "cur-chains"
        out_id = sample_target_output(src, output_nodes)
        edge = find_preferred_edge(edges, jev_id, cur_id) || List.first(edges)

        %{
          id: "find-#{src.id}",
          code: pad_code("F", idx),
          title: src.title,
          sub: "#{src.publisher} · #{src.stream}",
          tone: label_tone(src.label),
          badge: label_badge(src.label),
          edge_id: edge && edge.id,
          hop_label: "hop 03 > #{cur_id}",
          path_nodes: Enum.reject([str_id, "lake-stream", jev_id, cur_id, out_id], &is_nil/1),
          href: "/lake"
        }
      end)

    finalize_pipeline(
      all_nodes,
      edges,
      findings,
      %{
        signal: signal_count,
        fact: fact_count,
        hype: hype_count,
        chains: length(chains),
        takes: length(takes)
      },
      slice,
      true
    )
  end

  defp build_lake_pipeline(records, slice, sample?) do
    by_stream =
      records
      |> Enum.group_by(& &1.stream)
      |> Enum.sort_by(fn {_name, list} -> -length(list) end)
      |> Enum.take(@max_streams)

    stream_nodes =
      if by_stream == [] do
        [pipeline_node("str-1", 0, "STR-01", "lake.inbox", "Input Lake", 0, "fact", "/lake")]
      else
        by_stream
        |> Enum.with_index(1)
        |> Enum.map(fn {{name, list}, idx} ->
          pipeline_node(
            "str-#{idx}",
            0,
            pad_code("STR", idx),
            slugify_dot(name),
            name,
            length(list),
            dominant_record_tone(list),
            "/lake"
          )
        end)
      end

    lake_nodes = [
      pipeline_node(
        "lake-stream",
        1,
        "LAK-01",
        "stream.ingest",
        "Stream intake",
        length(records),
        "fact",
        "/lake"
      ),
      pipeline_node(
        "lake-cited",
        1,
        "LAK-02",
        "cited.pool",
        "Cited sources",
        Enum.count(records, &(&1.chains > 0)),
        "support",
        "/feed"
      )
    ]

    signal_count = Enum.count(records, &(&1.label == :signal))
    fact_count = Enum.count(records, &(&1.label == :fact))
    hype_count = Enum.count(records, &(&1.label == :hype))

    jev_nodes = [
      pipeline_node(
        "jev-signal",
        2,
        "JEV-01",
        "jev.signal",
        "Jev · Signal",
        signal_count,
        "signal",
        nil
      ),
      pipeline_node("jev-fact", 2, "JEV-02", "jev.fact", "Jev · Fact", fact_count, "fact", nil),
      pipeline_node("jev-hype", 2, "JEV-03", "jev.hype", "Jev · Hype", hype_count, "hype", nil)
    ]

    curation_nodes = [
      pipeline_node(
        "cur-chains",
        3,
        "CUR-01",
        "chain.place",
        "Public chains",
        Enum.sum(Enum.map(records, & &1.chains)),
        "support",
        "/feed"
      ),
      pipeline_node(
        "cur-verify",
        3,
        "CUR-02",
        "source.queue",
        "Ready for review",
        Enum.count(records, &(&1.chains == 0)),
        "fact",
        "/lake"
      )
    ]

    output_nodes = [
      pipeline_node(
        "out-feed",
        4,
        "OUT-01",
        "public.feed",
        "Public Feed",
        length(records),
        "fact",
        "/feed"
      ),
      pipeline_node(
        "out-chains",
        4,
        "OUT-02",
        "explore.chains",
        "Explore Chains",
        max(signal_count + fact_count, 1),
        "support",
        "/feed"
      ),
      pipeline_node(
        "out-board",
        4,
        "OUT-03",
        "autotake.board",
        "Autotake Board",
        max(signal_count, 1),
        "signal",
        "/board"
      )
    ]

    all_nodes = stream_nodes ++ lake_nodes ++ jev_nodes ++ curation_nodes ++ output_nodes

    edges =
      build_pipeline_edges(stream_nodes, lake_nodes, jev_nodes, curation_nodes, output_nodes)

    findings =
      records
      |> Enum.take(8)
      |> Enum.with_index(1)
      |> Enum.map(fn {rec, idx} ->
        jev_id = "jev-#{rec.label || :fact}"
        cur_id = if rec.chains > 0, do: "cur-chains", else: "cur-verify"
        edge = find_preferred_edge(edges, jev_id, cur_id) || List.first(edges)

        %{
          id: "lf-#{rec.id}",
          code: pad_code("S", idx),
          title: rec.title,
          sub: "#{rec.publisher} · #{rec.stream}",
          tone: label_tone(rec.label),
          badge: label_badge(rec.label),
          edge_id: edge && edge.id,
          hop_label: "hop 03 > #{cur_id}",
          path_nodes: ["str-1", "lake-stream", jev_id, cur_id, "out-feed"],
          href: rec.href
        }
      end)

    finalize_pipeline(
      all_nodes,
      edges,
      findings,
      %{
        signal: signal_count,
        fact: fact_count,
        hype: hype_count,
        chains: Enum.sum(Enum.map(records, & &1.chains)),
        takes: 0
      },
      slice,
      sample?
    )
  end

  defp build_live_output_nodes(chains, takes) do
    chain_outs =
      chains
      |> Enum.take(3)
      |> Enum.with_index(1)
      |> Enum.map(fn {chain, idx} ->
        pipeline_node(
          "out-ch-#{chain.id}",
          4,
          pad_code("CHN", idx),
          slugify_dot(chain.title || chain.claim),
          chain.claim || chain.title,
          max(chain.source_count || 1, 1),
          "support",
          "/chains/#{chain.id}"
        )
      end)

    take_outs =
      takes
      |> Enum.take(@max_outputs - length(chain_outs))
      |> Enum.with_index(1)
      |> Enum.map(fn {take, idx} ->
        pipeline_node(
          "out-tk-#{take.id}",
          4,
          pad_code("TAK", idx),
          slugify_dot(take.title),
          take.title,
          max(length(take.strategies || []), 1),
          "signal",
          "/takes/#{take.id}"
        )
      end)

    case chain_outs ++ take_outs do
      [] ->
        [
          pipeline_node(
            "out-explore",
            4,
            "OUT-01",
            "explore.chains",
            "Public Chains",
            1,
            "support",
            "/feed"
          )
        ]

      list ->
        list
    end
  end

  defp build_pipeline_edges(streams, lakes, jevs, curations, outputs) do
    pairs =
      stream_lake_pairs(streams, lakes) ++
        lake_jev_pairs(lakes, jevs) ++
        jev_curation_pairs(jevs, curations) ++
        curation_output_pairs(curations, outputs)

    pairs
    |> Enum.uniq_by(fn {a, b, _w, _t} -> {a.id, b.id} end)
    |> Enum.with_index(1)
    |> Enum.map(fn {{a, b, weight, tone}, idx} ->
      %{id: "e-#{idx}", from: a.id, to: b.id, weight: min(weight, 18), tone: tone}
    end)
  end

  defp stream_lake_pairs(streams, lakes) do
    for s <- streams, l <- lakes, do: {s, l, max(div(s.count + l.count, 4), 1), s.tone}
  end

  defp lake_jev_pairs(lakes, jevs) do
    for l <- lakes, j <- jevs, do: {l, j, max(div(j.count + 2, 2), 1), j.tone}
  end

  defp jev_curation_pairs(jevs, curations) do
    for j <- jevs, c <- curations do
      {j, c, jev_curation_weight(j, c), j.tone}
    end
  end

  defp jev_curation_weight(%{id: "jev-hype"}, %{id: "cur-chains"}), do: 1
  defp jev_curation_weight(%{id: "jev-signal", count: n}, %{id: "cur-takes"}), do: max(n + 3, 2)
  defp jev_curation_weight(j, c), do: max(div(j.count + c.count, 3), 1)

  defp curation_output_pairs(curations, outputs) do
    for c <- curations, o <- outputs, curation_matches_output?(c.id, o.id) do
      {c, o, max(o.count + 1, 1), o.tone}
    end
  end

  defp curation_matches_output?("cur-chains", "out-ch-" <> _), do: true
  defp curation_matches_output?("cur-takes", "out-tk-" <> _), do: true
  defp curation_matches_output?("cur-verify", _out_id), do: true
  defp curation_matches_output?(_cur_id, "out-" <> _), do: true
  defp curation_matches_output?(_cur_id, _out_id), do: false

  defp build_live_findings(placed_items, chains, takes, stream_id_by_name, edges) do
    source_findings = build_source_findings(placed_items, stream_id_by_name, edges)
    take_findings = build_take_findings(takes, length(source_findings), edges)

    chain_findings =
      if source_findings == [] do
        build_chain_findings(chains, length(take_findings), edges)
      else
        []
      end

    Enum.take(source_findings ++ take_findings ++ chain_findings, @max_findings)
  end

  defp build_source_findings(placed_items, stream_id_by_name, edges) do
    placed_items
    |> Enum.take(8)
    |> Enum.with_index(1)
    |> Enum.map(fn {placed, idx} ->
      item = placed.item
      str_id = Map.get(stream_id_by_name, origin_name(item), "str-1")
      jev_id = if item.label, do: "jev-#{item.label}", else: "jev-queue"
      first_chain = List.first(placed.chains || [])
      out_id = if first_chain, do: "out-ch-#{first_chain.id}", else: nil
      edge = find_preferred_edge(edges, jev_id, "cur-chains") || List.first(edges)

      %{
        id: "find-src-#{item.id}",
        code: pad_code("F", idx),
        title: item.title,
        sub:
          "#{ChainParts.publisher(item)} · #{ChainagentWeb.Format.count(placed.chain_count || 0, "chain", "chains")}",
        tone: label_tone(item.label),
        badge: label_badge(item.label),
        edge_id: edge && edge.id,
        hop_label: "hop 03 > chain.place",
        path_nodes: Enum.reject([str_id, "lake-cited", jev_id, "cur-chains", out_id], &is_nil/1),
        href: "/sources/#{item.id}"
      }
    end)
  end

  defp build_take_findings(takes, offset, edges) do
    takes
    |> Enum.take(4)
    |> Enum.with_index(offset + 1)
    |> Enum.map(fn {take, idx} ->
      out_id = "out-tk-#{take.id}"
      edge = find_preferred_edge(edges, "cur-takes", out_id) || List.first(edges)

      %{
        id: "find-tk-#{take.id}",
        code: pad_code("T", idx),
        title: take.title,
        sub: "#{take.category} · Autotake",
        tone: "signal",
        badge: "TAKE",
        edge_id: edge && edge.id,
        hop_label: "hop 04 > take.desk",
        path_nodes: ["str-1", "lake-stream", "jev-signal", "cur-takes", out_id],
        href: "/takes/#{take.id}"
      }
    end)
  end

  defp build_chain_findings(chains, offset, edges) do
    chains
    |> Enum.take(4)
    |> Enum.with_index(offset + 1)
    |> Enum.map(fn {chain, idx} ->
      out_id = "out-ch-#{chain.id}"
      edge = find_preferred_edge(edges, "cur-chains", out_id) || List.first(edges)

      %{
        id: "find-ch-#{chain.id}",
        code: pad_code("C", idx),
        title: chain.claim || chain.title,
        sub:
          "#{chain.title} · #{ChainagentWeb.Format.count(chain.source_count || 0, "source", "sources")}",
        tone: "support",
        badge: "CHAIN",
        edge_id: edge && edge.id,
        hop_label: "hop 04 > chain.place",
        path_nodes: ["str-1", "lake-cited", "jev-fact", "cur-chains", out_id],
        href: "/chains/#{chain.id}"
      }
    end)
  end

  defp finalize_pipeline(nodes, edges, findings, counts, slice, sample?) do
    stage_titles = [
      "01 STREAMS",
      "02 INPUT LAKE",
      "03 JEV LABEL",
      "04 CURATION",
      "05 CHAINS & TAKES"
    ]

    stages =
      stage_titles
      |> Enum.with_index()
      |> Enum.map(fn {label, idx} ->
        stage_nodes = Enum.filter(nodes, &(&1.stage == idx))
        total = Enum.sum(Enum.map(stage_nodes, & &1.count))
        %{index: idx, label: label, count: length(stage_nodes), volume: total}
      end)

    throughput =
      for i <- 0..31 do
        seed = :erlang.phash2({i, length(nodes), length(edges), counts.signal, counts.fact}, 1000)
        base = 0.22 + 0.56 * abs(:math.sin(i * 0.42 + seed / 220))
        Float.round(min(base + rem(seed, 25) / 110, 0.98), 3)
      end

    total_volume = Enum.sum(Enum.map(nodes, & &1.count))

    %{
      kind: "pipeline",
      sample: sample?,
      title: "PACKET.FLOW // data.pipeline",
      slice: slice_label(slice),
      stages: stages,
      nodes: nodes,
      edges: edges,
      findings: findings,
      throughput: throughput,
      summary: %{
        nodes: length(nodes),
        lanes: length(edges),
        stages: length(stages),
        volume: total_volume,
        flagged: length(findings),
        counts: counts
      },
      cmd:
        "pipeline --slice #{slice_size_word(slice)} --stages 5 --lanes #{length(edges)} --flagged #{length(findings)}"
    }
  end

  defp pipeline_node(id, stage, code, label, title, count, tone, href) do
    spark =
      for i <- 0..11 do
        h = :erlang.phash2({id, i, count}, 100) / 100
        scale = if count == 0, do: 0.14, else: 0.24 + 0.72 * h
        Float.round(scale, 2)
      end

    %{
      id: id,
      stage: stage,
      code: code,
      label: truncate_slug(label, 18),
      title: title,
      count: count,
      tone: tone,
      spark: spark,
      href: href
    }
  end

  # ---- Chain Graph Helpers ----

  defp assign_hops([], _links), do: %{}

  defp assign_hops(nodes, links) do
    node_ids = MapSet.new(nodes, & &1.id)

    valid_links =
      Enum.filter(links, fn l ->
        MapSet.member?(node_ids, l.from_node_id) and MapSet.member?(node_ids, l.to_node_id) and
          l.from_node_id != l.to_node_id
      end)

    incoming =
      Enum.reduce(valid_links, %{}, fn l, acc ->
        Map.update(acc, l.to_node_id, [l.from_node_id], &[l.from_node_id | &1])
      end)

    outgoing =
      Enum.reduce(valid_links, %{}, fn l, acc ->
        Map.update(acc, l.from_node_id, [l.to_node_id], &[l.to_node_id | &1])
      end)

    # Sort nodes chronologically so disconnected chains still progress left-to-right by date.
    ordered =
      Enum.sort_by(nodes, fn n ->
        day = node_day(n)
        {is_nil(day), day && Date.to_iso8601(day), n.id}
      end)

    roots = Enum.filter(ordered, &(Map.get(incoming, &1.id, []) == []))
    queue = if roots == [], do: [hd(ordered)], else: roots
    initial = Map.new(queue, &{&1.id, 1})

    raw_hops = bfs_hops(Enum.map(queue, & &1.id), outgoing, initial, MapSet.new(), 0)

    # Spread any completely unlinked nodes cleanly across 1..3 by date quartile so the
    # causal canvas looks balanced rather than stacking everything onto one vertical line.
    if valid_links == [] and match?([_, _, _, _ | _], ordered) do
      total = length(ordered)

      ordered
      |> Enum.with_index()
      |> Map.new(fn {n, idx} ->
        hop = min(1 + div(idx * 3, total), 3)
        {n.id, hop}
      end)
    else
      linked_ids =
        Enum.reduce(valid_links, MapSet.new(), fn l, acc ->
          acc |> MapSet.put(l.from_node_id) |> MapSet.put(l.to_node_id)
        end)

      linked_hops =
        Map.new(ordered, fn n -> {n.id, min(Map.get(raw_hops, n.id, 1), 6)} end)

      place_unlinked_nodes_by_date(ordered, linked_ids, linked_hops)
    end
  end

  defp place_unlinked_nodes_by_date(ordered, linked_ids, linked_hops) do
    linked_nodes = Enum.filter(ordered, &MapSet.member?(linked_ids, &1.id))
    anchor_dates = Enum.reduce(linked_nodes, %{}, &record_anchor_date(&1, &2, linked_hops))

    max_linked_hop =
      linked_nodes
      |> Enum.map(&Map.get(linked_hops, &1.id, 1))
      |> Enum.max(fn -> 1 end)

    if map_size(anchor_dates) == 0 do
      place_undated_or_unlinked(ordered, linked_hops)
    else
      max_anchor_date = anchor_dates |> Map.values() |> Enum.max(Date)

      Map.new(ordered, fn n ->
        {n.id,
         resolve_node_hop(
           n,
           linked_ids,
           linked_hops,
           anchor_dates,
           max_anchor_date,
           max_linked_hop
         )}
      end)
    end
  end

  defp record_anchor_date(node, acc, linked_hops) do
    case node_day(node) do
      %Date{} = day ->
        hop = Map.get(linked_hops, node.id, 1)
        Map.update(acc, hop, day, &earliest_date(day, &1))

      nil ->
        acc
    end
  end

  defp earliest_date(day, current), do: if(Date.before?(day, current), do: day, else: current)

  defp resolve_node_hop(node, linked_ids, linked_hops, anchor_dates, max_anchor_date, max_hop) do
    if MapSet.member?(linked_ids, node.id) do
      Map.get(linked_hops, node.id, 1)
    else
      hop_for_unlinked_date(node_day(node), anchor_dates, max_anchor_date, max_hop)
    end
  end

  defp place_undated_or_unlinked(ordered, linked_hops) do
    distinct_days =
      ordered
      |> Enum.map(&node_day/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort(Date)

    case distinct_days do
      [_, _ | _] ->
        day_to_hop =
          distinct_days
          |> Enum.with_index(1)
          |> Map.new(fn {day, idx} -> {day, min(idx, 6)} end)

        Map.new(ordered, &{&1.id, hop_from_day(&1, day_to_hop, linked_hops)})

      _single_or_none ->
        linked_hops
    end
  end

  defp hop_from_day(node, day_to_hop, linked_hops) do
    case node_day(node) do
      %Date{} = day -> Map.get(day_to_hop, day, 1)
      nil -> Map.get(linked_hops, node.id, 1)
    end
  end

  defp hop_for_unlinked_date(nil, _anchor_dates, _max_date, _max_hop), do: 1

  defp hop_for_unlinked_date(%Date{} = day, anchor_dates, max_anchor_date, max_linked_hop) do
    if Date.after?(day, max_anchor_date) do
      min(max_linked_hop + 1, 6)
    else
      anchor_dates
      |> Enum.min_by(fn {hop, anchor_day} -> {abs(Date.diff(day, anchor_day)), hop} end)
      |> elem(0)
    end
  end

  defp build_hop_dates(nodes, node_hops, total_hops) do
    by_hop =
      Enum.reduce(nodes, %{}, fn n, acc ->
        case node_day(n) do
          %Date{} = day ->
            hop = Map.get(node_hops, n.id, 1)
            Map.update(acc, hop, [day], &[day | &1])

          nil ->
            acc
        end
      end)

    today = Date.utc_today()

    base_day =
      nodes
      |> Enum.map(&node_day/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.min(Date, fn -> today end)

    last_day =
      nodes
      |> Enum.map(&node_day/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.max(Date, fn -> today end)

    next_hop = min(max(total_hops, 1) + 1, 6)

    for hop <- 0..next_hop, into: %{} do
      date =
        cond do
          hop == 0 ->
            base_day

          days = Map.get(by_hop, hop) ->
            Enum.min(days, Date)

          hop > total_hops ->
            Date.add(last_day, 1)

          true ->
            Date.add(base_day, max(hop - 1, 0))
        end

      {Integer.to_string(hop), Date.to_iso8601(date)}
    end
  end

  defp bfs_hops([], _outgoing, hops, _visited, _steps), do: hops
  defp bfs_hops(_queue, _outgoing, hops, _visited, steps) when steps > 200, do: hops

  defp bfs_hops([id | rest], outgoing, hops, visited, steps) do
    current_hop = Map.get(hops, id, 1)
    next_ids = Map.get(outgoing, id, [])

    {hops, enqueue} =
      Enum.reduce(next_ids, {hops, []}, fn target, {acc, q} ->
        candidate = min(current_hop + 1, 6)
        existing = Map.get(acc, target, 0)

        if candidate > existing and not MapSet.member?(visited, {id, target}) do
          {Map.put(acc, target, candidate), [target | q]}
        else
          {acc, q}
        end
      end)

    visited = Enum.reduce(next_ids, visited, &MapSet.put(&2, {id, &1}))
    bfs_hops(rest ++ Enum.reverse(enqueue), outgoing, hops, visited, steps + 1)
  end

  defp build_chain_node(node, idx, hop, to_path) do
    kind_str = Atom.to_string(node.kind || :point)
    {prefix, badge, default_tone} = node_kind_style(node.kind)
    title = ChainParts.label(node)
    tone = node_tone(node, default_tone)
    day = node_day(node)

    %{
      id: node.id,
      raw_id: node.id,
      code: pad_code(prefix, idx),
      hop: hop,
      kind: kind_str,
      label: truncate_slug(title, 22),
      title: title,
      date: if(day, do: Date.to_iso8601(day), else: "undated"),
      importance: node.importance || 3,
      tone: tone,
      badge: badge,
      meta: node_meta(node, day),
      href: if(is_function(to_path, 1), do: to_path.(node_id: node.id), else: nil),
      patch: is_function(to_path, 1)
    }
  end

  defp build_attached_node(attachment, idx, hop) do
    chain = attachment.attached_chain
    {prefix, kind, badge, tone} = attached_stance_style(attachment.stance)
    {label, title, source_count, href} = attached_chain_details(chain)

    %{
      id: "att-#{attachment.id}",
      raw_id: nil,
      code: pad_code(prefix, idx),
      hop: hop,
      kind: kind,
      label: truncate_slug(label, 22),
      title: title,
      date: first_date_label(chain),
      importance: 4,
      tone: tone,
      badge: badge,
      meta:
        "#{ChainParts.stance(attachment.stance)} · #{ChainagentWeb.Format.int(source_count)} src",
      href: href,
      patch: false
    }
  end

  defp attached_stance_style(:supports), do: {"SUP", "supports", "SUP", "support"}
  defp attached_stance_style(:disputes), do: {"DIS", "disputes", "DIS", "dispute"}
  defp attached_stance_style(_other), do: {"ATT", "other", "ATT", "neutral"}

  defp attached_chain_details(nil), do: {"Attached chain", "Attached chain", 0, nil}

  defp attached_chain_details(chain) do
    label = chain.title || chain.claim || "Attached chain"
    title = chain.claim || label
    {label, title, chain.source_count || 0, "/chains/#{chain.id}"}
  end

  defp build_chain_edges(nodes, links, attached, node_hops) do
    node_ids = MapSet.new(nodes, & &1.id)

    valid_links =
      Enum.filter(links, fn l ->
        MapSet.member?(node_ids, l.from_node_id) and MapSet.member?(node_ids, l.to_node_id)
      end)

    has_incoming = MapSet.new(valid_links, & &1.to_node_id)
    has_outgoing = MapSet.new(valid_links, & &1.from_node_id)

    entry_nodes =
      case Enum.filter(nodes, &(not MapSet.member?(has_incoming, &1.id))) do
        [] -> Enum.take(nodes, 3)
        list -> list
      end

    anchor_edges =
      entry_nodes
      |> Enum.with_index(1)
      |> Enum.map(fn {node, idx} ->
        %{
          id: "anc-#{idx}",
          raw_id: nil,
          editable: false,
          from: "claim",
          to: node.id,
          relation: "anchor",
          tone: "fact"
        }
      end)

    causal_edges =
      valid_links
      |> Enum.with_index(1)
      |> Enum.map(fn {link, idx} ->
        raw_id = Map.get(link, :id)

        %{
          id: "lnk-#{idx}",
          raw_id: raw_id,
          editable: not is_nil(raw_id),
          from: link.from_node_id,
          to: link.to_node_id,
          relation: Atom.to_string(link.relation),
          tone: relation_tone(link.relation)
        }
      end)

    leaves =
      nodes
      |> Enum.filter(&(not MapSet.member?(has_outgoing, &1.id)))
      |> Enum.sort_by(&Map.get(node_hops, &1.id, 1), :desc)

    att_anchor_ids =
      case leaves do
        [] -> ["claim"]
        list -> Enum.map(list, & &1.id)
      end

    attached_edges =
      attached
      |> Enum.with_index(1)
      |> Enum.map(fn {att, idx} ->
        source_id = Enum.at(att_anchor_ids, rem(idx - 1, length(att_anchor_ids)))

        %{
          id: "att-e-#{idx}",
          raw_id: nil,
          editable: false,
          from: source_id,
          to: "att-#{att.id}",
          relation: "stance_#{att.stance}",
          tone: stance_tone(att.stance)
        }
      end)

    anchor_edges ++ causal_edges ++ attached_edges
  end

  defp node_kind_style(:evidence), do: {"EV", "EVID", "fact"}
  defp node_kind_style(:point), do: {"PT", "POINT", "neutral"}
  defp node_kind_style(:series), do: {"SR", "SERIES", "signal"}
  defp node_kind_style(:chain), do: {"CH", "CHAIN", "support"}
  defp node_kind_style(_other), do: {"ND", "NODE", "neutral"}

  defp node_tone(%{kind: :series, reading: %{side: :supports}}, _default), do: "support"
  defp node_tone(%{kind: :series, reading: %{side: :disputes}}, _default), do: "dispute"

  defp node_tone(%{citations: citations}, default) when is_list(citations) do
    first_label =
      citations
      |> Enum.find_value(fn
        %{source: %{label: label}} when not is_nil(label) -> label
        _other -> nil
      end)

    if first_label, do: label_tone(first_label), else: default
  end

  defp node_tone(_node, default), do: default

  defp node_meta(%{kind: :series, reading: %{} = reading}, _day) do
    "#{reading.side} · #{ChainParts.move(reading)}"
  end

  defp node_meta(%{citations: citations}, day) when is_list(citations) and citations != [] do
    first = hd(citations)
    pub = if first.source, do: ChainParts.publisher(first.source), else: "source"
    date_part = if day, do: " · #{Date.to_iso8601(day)}", else: ""
    "#{pub}#{date_part}"
  end

  defp node_meta(_node, %Date{} = day), do: Date.to_iso8601(day)
  defp node_meta(_node, _day), do: "undated"

  defp node_day(%{event_on: %Date{} = d}), do: d

  defp node_day(%{citations: citations}) when is_list(citations) do
    citations
    |> Enum.map(fn
      %{source: %{published_on: %Date{} = d}} -> d
      _other -> nil
    end)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(Date, fn -> nil end)
  end

  defp node_day(_node), do: nil

  defp first_date_label(%{first_on: %Date{} = d}), do: Date.to_iso8601(d)
  defp first_date_label(_chain), do: "undated"

  defp relation_tone(:supports), do: "support"
  defp relation_tone(:contradicts), do: "dispute"
  defp relation_tone(:led_to), do: "fact"
  defp relation_tone(:bears_on), do: "signal"
  defp relation_tone(_other), do: "neutral"

  defp stance_tone(:supports), do: "support"
  defp stance_tone(:disputes), do: "dispute"
  defp stance_tone(_other), do: "neutral"

  # ---- Lake 3D Scanner Helpers ----

  defp normalize_sample_lake_items(items) do
    Enum.map(items, fn item ->
      %{
        id: item.id,
        title: item.title,
        publisher: item.publisher,
        stream: item.stream,
        label: item.label,
        chains: length(item.chains || []),
        minutes_ago: item.minutes || 10,
        href: "/lake"
      }
    end)
  end

  defp normalize_live_lake_items(items, _time_zone) do
    now = DateTime.utc_now()

    Enum.map(items, fn item ->
      mins =
        if item.inserted_at do
          max(div(DateTime.diff(now, item.inserted_at, :second), 60), 0)
        else
          15
        end

      %{
        id: item.id,
        title: item.title,
        publisher: ChainParts.publisher(item) || "source",
        stream: origin_name(item),
        label: item.label,
        chains: item.public_chain_count || 0,
        minutes_ago: mins,
        href: "/sources/#{item.id}"
      }
    end)
  end

  defp build_lake_clusters([], streams, _sample?) do
    case Enum.take(streams, 6) do
      [] ->
        [
          %{
            key: "lake-idle",
            name: "lake.inbox",
            title: "Input Lake",
            items: 0,
            citations: 0,
            signal: 0,
            fact: 0,
            hype: 0,
            score: 0.28,
            tone: "fact",
            top_title: "Waiting for incoming sources",
            href: "/lake"
          }
        ]

      list ->
        Enum.map(list, fn stream ->
          %{
            key: stream.id,
            name: slugify_dot(stream.name),
            title: stream.name,
            items: 0,
            citations: 0,
            signal: 0,
            fact: 0,
            hype: 0,
            score: 0.3,
            tone: "fact",
            top_title: "Monitoring #{stream.name}",
            href: "/lake"
          }
        end)
    end
  end

  defp build_lake_clusters(records, _streams, _sample?) do
    grouped = Enum.group_by(records, & &1.stream)

    # If everything shares a single stream bucket (for example when filtered to one stream),
    # split towers by publisher so the 3D field still reveals per-source structure!
    buckets =
      if map_size(grouped) <= 1 and match?([_, _ | _], records) do
        Enum.group_by(records, & &1.publisher)
      else
        grouped
      end

    buckets
    |> Enum.map(fn {name, list} ->
      signal = Enum.count(list, &(&1.label == :signal))
      fact = Enum.count(list, &(&1.label == :fact))
      hype = Enum.count(list, &(&1.label == :hype))
      citations = Enum.sum(Enum.map(list, & &1.chains))
      weight = signal * 3.0 + fact * 2.1 + hype * 0.9 + citations * 1.8 + length(list) * 0.6
      top = Enum.max_by(list, fn r -> {label_weight(r.label), r.chains} end)

      %{
        key: slugify_dot(name),
        name: slugify_dot(name),
        title: name,
        items: length(list),
        citations: citations,
        signal: signal,
        fact: fact,
        hype: hype,
        raw_weight: weight,
        tone: dominant_record_tone(list),
        top_title: top.title,
        href: top.href
      }
    end)
    |> Enum.sort_by(&(-&1.raw_weight))
    |> Enum.take(8)
    |> normalize_cluster_scores()
  end

  defp normalize_cluster_scores(clusters) do
    max_w = clusters |> Enum.map(& &1.raw_weight) |> Enum.max(fn -> 1.0 end) |> max(1.0)

    Enum.map(clusters, fn c ->
      score = Float.round(0.28 + 0.70 * (c.raw_weight / max_w), 3)
      Map.put(c, :score, score)
    end)
  end

  defp position_towers(clusters) do
    # Deterministic well-spaced isometric slots echoing the tall central/side tower composition.
    slots = [
      {0.02, -0.30},
      {0.46, 0.08},
      {-0.46, -0.18},
      {-0.52, 0.36},
      {0.34, -0.44},
      {-0.10, 0.32},
      {0.58, -0.28},
      {-0.22, -0.54}
    ]

    clusters
    |> Enum.with_index(1)
    |> Enum.map(fn {c, idx} ->
      {x, z} = Enum.at(slots, idx - 1, {0.0, 0.0})
      footprint = Float.round(min(0.14 + c.items * 0.024, 0.27), 3)
      code = "T-#{1580 + idx * 7}"
      sig_pct = round(c.score * 100)

      %{
        id: "tower-#{idx}",
        code: code,
        name: c.name,
        title: c.title,
        x: x,
        z: z,
        width: footprint,
        depth: footprint,
        height: c.score,
        elevation_label:
          "SIG +#{String.pad_leading(Integer.to_string(sig_pct), 3, "0")}  N #{String.pad_leading(Integer.to_string(c.items), 2, "0")}",
        items: c.items,
        citations: c.citations,
        signal: c.signal,
        fact: c.fact,
        hype: c.hype,
        tone: c.tone,
        top_title: c.top_title,
        href: c.href
      }
    end)
  end

  defp build_terrain_grid(towers, records) do
    seed = :erlang.phash2(Enum.map(records, & &1.id), 1000)

    for gz <- 0..(@terrain_size - 1), gx <- 0..(@terrain_size - 1) do
      nx = gx / (@terrain_size - 1) * 2.0 - 1.0
      nz = gz / (@terrain_size - 1) * 2.0 - 1.0
      dist_center = :math.sqrt(nx * nx + nz * nz)

      # Concentric scanning ring ripple plus Gaussian elevation halos under each tower.
      ring = 0.24 * :math.exp(-:math.pow((dist_center - 0.56) * 5.2, 2))

      tower_lift =
        Enum.reduce(towers, 0.0, fn t, acc ->
          dx = nx - t.x
          dz = nz - t.z
          d2 = dx * dx + dz * dz
          acc + t.height * 0.42 * :math.exp(-d2 * 10.5)
        end)

      wave = 0.07 * :math.sin(nx * 4.5 + seed / 80) * :math.cos(nz * 4.5)
      Float.round(min(max(0.06 + ring + tower_lift + wave, 0.03), 1.0), 3)
    end
  end

  defp build_signal_histogram(records, towers) do
    scores =
      case records do
        [] ->
          Enum.map(towers, & &1.height)

        list ->
          Enum.map(list, fn r ->
            min(label_weight(r.label) * 0.65 + min(r.chains, 4) * 0.09, 0.99)
          end)
      end

    bins =
      for i <- 0..(@histogram_bins - 1) do
        lo = i / @histogram_bins
        hi = (i + 1) / @histogram_bins

        count =
          Enum.count(scores, fn s ->
            s >= lo and (s < hi or (i == @histogram_bins - 1 and s <= 1.0))
          end)

        count
      end

    max_bin = Enum.max(bins, fn -> 1 end) |> max(1)
    normalized = Enum.map(bins, &Float.round(&1 / max_bin, 3))
    sorted = Enum.sort(scores)
    p95_val = if sorted == [], do: 0.0, else: Enum.at(sorted, trunc((length(sorted) - 1) * 0.95))
    avg_val = if sorted == [], do: 0.0, else: Enum.sum(sorted) / length(sorted)

    %{
      bins: normalized,
      p95: round(p95_val * 100),
      avg: round(avg_val * 100)
    }
  end

  # ---- Shared Formatting Helpers ----

  defp origin_name(%{stream: %{name: name}}) when is_binary(name) and name != "", do: name
  defp origin_name(%{market_id: id}) when is_binary(id), do: "Market feeds"
  defp origin_name(_item), do: "Saved links"

  defp dominant_label_tone(items) do
    cond do
      Enum.any?(items, &(&1.label == :signal)) -> "signal"
      Enum.any?(items, &(&1.label == :fact)) -> "fact"
      Enum.any?(items, &(&1.label == :hype)) -> "hype"
      true -> "fact"
    end
  end

  defp dominant_sample_tone(items), do: dominant_label_tone(items)
  defp dominant_record_tone(items), do: dominant_label_tone(items)

  defp label_tone(:signal), do: "signal"
  defp label_tone(:fact), do: "fact"
  defp label_tone(:hype), do: "hype"
  defp label_tone(_other), do: "neutral"

  defp label_badge(:signal), do: "SIGNAL"
  defp label_badge(:fact), do: "FACT"
  defp label_badge(:hype), do: "HYPE"
  defp label_badge(_other), do: "INTAKE"

  defp label_weight(:signal), do: 0.95
  defp label_weight(:fact), do: 0.72
  defp label_weight(:hype), do: 0.34
  defp label_weight(_other), do: 0.48

  defp sample_target_output(%{chains: [key | _]}, _outputs), do: "out-ch-#{key}"
  defp sample_target_output(_src, [first | _]), do: first.id
  defp sample_target_output(_src, []), do: nil

  defp find_preferred_edge(edges, from_id, to_id) do
    Enum.find(edges, &(&1.from == from_id and &1.to == to_id)) ||
      Enum.find(edges, &(&1.from == from_id)) ||
      Enum.find(edges, &(&1.to == to_id))
  end

  defp pad_code(prefix, n) do
    "#{prefix}-#{n |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp format_step_stamp(idx) do
    mins = div(idx, 60)
    secs = rem(idx, 60)

    "#{mins |> Integer.to_string() |> String.pad_leading(2, "0")}:#{secs |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  defp slugify_dot(nil), do: "stream"

  defp slugify_dot(text) do
    slug =
      text
      |> to_string()
      |> String.downcase()
      |> String.replace(~r/[^\p{L}\p{N}]+/u, ".")
      |> String.trim(".")

    fallback = text |> to_string() |> String.trim()
    chosen = if slug == "", do: if(fallback == "", do: "node", else: fallback), else: slug
    truncate_slug(chosen, 18)
  end

  defp truncate_slug(text, max) do
    text = to_string(text || "")

    if String.length(text) > max do
      String.slice(text, 0, max - 1) <> "…"
    else
      text
    end
  end

  defp short_ref(id) when is_binary(id), do: String.slice(id, 0, 8)
  defp short_ref(_id), do: "public"

  defp slice_size_word(%Slice{size: size}), do: Atom.to_string(size)
  defp slice_size_word(_slice), do: "day"

  defp slice_label(%Slice{} = slice), do: TimeZone.slice_name(slice, "UTC")
  defp slice_label(_slice), do: "Current"
end
