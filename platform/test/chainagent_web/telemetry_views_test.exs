defmodule ChainagentWeb.TelemetryViewsTest do
  use ExUnit.Case, async: true

  alias Chainagent.Research.Slice
  alias ChainagentWeb.TelemetryViews

  describe "pipeline_payload/5" do
    test "builds a five-stage sample pipeline when the slice is empty" do
      slice = Slice.at(:day, DateTime.utc_now())
      payload = TelemetryViews.pipeline_payload([], [], [], slice, showcase?: true)

      assert payload.kind == "pipeline"
      assert payload.sample == true
      assert length(payload.stages) == 5
      assert Enum.map(payload.stages, & &1.index) == [0, 1, 2, 3, 4]
      assert payload.nodes != []
      assert payload.edges != []
      assert payload.findings != []
      assert length(payload.throughput) == 32
      assert Enum.all?(payload.nodes, &(length(&1.spark) == 12))
    end

    test "builds a live pipeline from real placed sources, chains, and takes" do
      slice = Slice.at(:day, DateTime.utc_now())

      placed = [
        %{
          item: %{
            id: "src-1",
            title: "Treasury bill cash drain hits repo",
            publisher: "newyorkfed.org",
            stream: %{name: "Macro Desk"},
            market_id: nil,
            label: :signal
          },
          people_count: 3,
          chain_count: 2,
          chains: [%{id: "ch-1", title: "Settlement lag"}]
        }
      ]

      chains = [
        %{
          id: "ch-1",
          title: "Settlement lag",
          claim: "Bill settlements tighten repo after five sessions",
          source_count: 4
        }
      ]

      takes = [
        %{
          id: "tk-1",
          title: "Short-end repo steepener",
          category: "Macro",
          strategies: [%{strategy_type: :event_driven}]
        }
      ]

      payload = TelemetryViews.pipeline_payload(placed, takes, chains, slice, showcase?: false)

      assert payload.sample == false
      assert Enum.any?(payload.nodes, &(&1.title == "Macro Desk" and &1.stage == 0))
      assert Enum.any?(payload.nodes, &(&1.id == "out-ch-ch-1" and &1.stage == 4))
      assert Enum.any?(payload.nodes, &(&1.id == "out-tk-tk-1" and &1.stage == 4))
      assert Enum.any?(payload.findings, &(&1.href == "/sources/src-1" and &1.badge == "SIGNAL"))
    end
  end

  describe "chain_payload/5" do
    test "assigns causal hops from root claim through linked nodes and attached chains" do
      chain = %{
        id: "chain-12345678",
        title: "Settlement lag",
        claim: "Treasury cash refills tighten repo",
        first_on: ~D[2026-11-20],
        nodes: [
          %{
            id: "n1",
            kind: :evidence,
            title: "DTS cash balance",
            event_on: ~D[2026-11-20],
            importance: 4,
            citations: [%{source: %{label: :fact, publisher: "treasury.gov", published_on: ~D[2026-11-20]}}]
          },
          %{
            id: "n2",
            kind: :point,
            title: "RRP buffer drains",
            event_on: ~D[2026-11-23],
            importance: 3,
            citations: []
          },
          %{
            id: "n3",
            kind: :evidence,
            title: "SOFR widens 7bp",
            event_on: ~D[2026-11-25],
            importance: 5,
            citations: [%{source: %{label: :signal, publisher: "newyorkfed.org", published_on: ~D[2026-11-25]}}]
          }
        ],
        links: [
          %{from_node_id: "n1", to_node_id: "n2", relation: :led_to},
          %{from_node_id: "n2", to_node_id: "n3", relation: :supports},
          %{from_node_id: "n3", to_node_id: "n1", relation: :related}
        ]
      }

      attached = [
        %{
          id: "att-1",
          stance: :supports,
          counted: true,
          hidden: false,
          attached_chain: %{
            id: "chain-sup",
            title: "Dealer funding spread",
            claim: "Funding spreads confirm cash drain",
            first_on: ~D[2026-11-26],
            source_count: 3
          }
        },
        %{
          id: "att-2",
          stance: :disputes,
          counted: true,
          hidden: true,
          attached_chain: %{
            id: "chain-hid",
            title: "Hidden dispute",
            claim: "Should stay excluded",
            first_on: ~D[2026-11-27],
            source_count: 1
          }
        }
      ]

      # Hide :related so the cycle edge is excluded and verify hidden relation filtering.
      payload =
        TelemetryViews.chain_payload(chain, attached, "n2", [:related],
          to_path: fn [node_id: id] -> "/chains/chain-12345678?node=#{id}" end
        )

      assert payload.kind == "chain"
      assert payload.selected_id == "n2"
      by_id = Map.new(payload.nodes, &{&1.id, &1})

      assert by_id["claim"].hop == 0
      assert by_id["n1"].hop == 1
      assert by_id["n2"].hop == 2
      assert by_id["n3"].hop == 3
      assert by_id["att-att-1"].hop == 4
      assert by_id["att-att-1"].kind == "supports"
      refute Map.has_key?(by_id, "att-att-2")

      assert by_id["n2"].href == "/chains/chain-12345678?node=n2"
      assert by_id["n2"].patch == true
      refute Enum.any?(payload.edges, &(&1.relation == "related"))
      assert payload.summary.supporting == 1
      assert payload.summary.disputing == 0
    end

    test "builds a sample CHAIN.RECON preview payload from AgentShowcase" do
      payload = TelemetryViews.sample_chain_payload("newest")

      assert payload.kind == "chain"
      assert payload.sample == true
      assert payload.hops >= 3
      assert Enum.any?(payload.nodes, &(&1.kind == "claim" and &1.hop == 0))
      assert Enum.any?(payload.nodes, &(&1.kind == "supports"))
      assert Enum.any?(payload.nodes, &(&1.kind == "disputes"))
      assert payload.discovered != []
    end
  end

  describe "lake_payload/5" do
    test "builds 3D terrain, positioned stream towers, histogram, and embedded pipeline" do
      slice = Slice.at(:hour, DateTime.utc_now())
      payload = TelemetryViews.lake_payload([], [], nil, slice, showcase?: true)

      assert payload.kind == "lake"
      assert payload.sample == true
      assert payload.terrain.size == 18
      assert length(payload.terrain.heights) == 18 * 18
      assert payload.towers != []
      assert length(payload.histogram.bins) == 14
      assert payload.pipeline.kind == "pipeline"
      assert length(payload.pipeline.stages) == 5
    end

    test "splits single-stream live lake slices into publisher towers" do
      slice = Slice.at(:day, DateTime.utc_now())
      now = DateTime.utc_now()

      items = [
        %{
          id: "s1",
          title: "Feed one",
          publisher: "newyorkfed.org",
          stream: %{name: "Macro Desk"},
          market_id: nil,
          label: :signal,
          public_chain_count: 2,
          inserted_at: now
        },
        %{
          id: "s2",
          title: "Feed two",
          publisher: "ercot.com",
          stream: %{name: "Macro Desk"},
          market_id: nil,
          label: :fact,
          public_chain_count: 1,
          inserted_at: now
        }
      ]

      counts = %{arrived: 2, signal: 1, fact: 1, hype: 0}
      payload = TelemetryViews.lake_payload(items, [], counts, slice, showcase?: false)

      assert payload.sample == false
      assert length(payload.towers) == 2
      assert Enum.any?(payload.towers, &(&1.href == "/sources/s1"))
      assert payload.summary.arrived == 2
    end
  end
end
