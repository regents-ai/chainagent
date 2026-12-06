import {describe, expect, it} from "vitest"
import {computeChainLayout} from "./chain_graph"
import {projectLakeTower} from "./lake_scanner"
import {
  cubicPoint,
  parseCssRgb,
  projectIso3D,
  type ChainPayload,
  type LakeTower,
  type PipelinePayload,
} from "./palette"
import {computePipelineLayout} from "./pipeline"

const samplePipeline: PipelinePayload = {
  kind: "pipeline",
  sample: true,
  title: "PACKET.FLOW // data.pipeline",
  slice: "Today",
  stages: [
    {index: 0, label: "01 STREAMS", count: 2, volume: 20},
    {index: 1, label: "02 INPUT LAKE", count: 1, volume: 20},
    {index: 2, label: "03 JEV LABEL", count: 2, volume: 20},
    {index: 3, label: "04 CURATION", count: 1, volume: 12},
    {index: 4, label: "05 CHAINS & TAKES", count: 2, volume: 8},
  ],
  nodes: [
    {id: "str-1", stage: 0, code: "STR-01", label: "macro.desk", title: "Macro Desk", count: 12, tone: "fact", spark: [0.2, 0.8]},
    {id: "str-2", stage: 0, code: "STR-02", label: "grid.watch", title: "Grid Watch", count: 8, tone: "signal", spark: [0.5, 0.9]},
    {id: "lake-1", stage: 1, code: "LAK-01", label: "stream.ingest", title: "Stream intake", count: 20, tone: "fact", spark: [0.4, 0.6]},
    {id: "jev-1", stage: 2, code: "JEV-01", label: "jev.signal", title: "Jev Signal", count: 9, tone: "signal", spark: [0.7, 0.8]},
    {id: "jev-2", stage: 2, code: "JEV-02", label: "jev.fact", title: "Jev Fact", count: 11, tone: "fact", spark: [0.3, 0.5]},
    {id: "cur-1", stage: 3, code: "CUR-01", label: "chain.place", title: "Chain placement", count: 12, tone: "support", spark: [0.6, 0.9]},
    {id: "out-1", stage: 4, code: "CHN-01", label: "sunset.ramp", title: "The sunset ramp", count: 5, tone: "support", spark: [0.8, 0.7]},
    {id: "out-2", stage: 4, code: "TAK-01", label: "repo.lag", title: "Repo lag", count: 3, tone: "signal", spark: [0.4, 0.6]},
  ],
  edges: [
    {id: "e-1", from: "str-1", to: "lake-1", weight: 5, tone: "fact"},
    {id: "e-2", from: "lake-1", to: "jev-1", weight: 4, tone: "signal"},
    {id: "e-3", from: "jev-1", to: "cur-1", weight: 4, tone: "signal"},
    {id: "e-4", from: "cur-1", to: "out-1", weight: 3, tone: "support"},
  ],
  findings: [],
  throughput: [0.2, 0.6, 0.8, 0.4],
  summary: {nodes: 8, lanes: 4, stages: 5, volume: 80, flagged: 0, counts: {signal: 1, fact: 1, hype: 0, chains: 1, takes: 1}},
  cmd: "pipeline --slice day",
}

describe("telemetry palette & math", () => {
  it("parses hex and rgb CSS color values with fallback", () => {
    expect(parseCssRgb("#4cc2cf", [0, 0, 0])).toEqual([76, 194, 207])
    expect(parseCssRgb("rgb(240, 164, 66)", [0, 0, 0])).toEqual([240, 164, 66])
    expect(parseCssRgb("", [1, 2, 3])).toEqual([1, 2, 3])
  })

  it("evaluates cubic Bezier endpoints and midpoint accurately", () => {
    const p0 = {x: 0, y: 0}
    const p1 = {x: 50, y: 0}
    const p2 = {x: 50, y: 100}
    const p3 = {x: 100, y: 100}
    expect(cubicPoint(p0, p1, p2, p3, 0)).toEqual(p0)
    expect(cubicPoint(p0, p1, p2, p3, 1)).toEqual(p3)
    const mid = cubicPoint(p0, p1, p2, p3, 0.5)
    expect(mid.x).toBeCloseTo(50)
    expect(mid.y).toBeCloseTo(50)
  })

  it("projects higher elevation points above ground in isometric 3D space", () => {
    const ground = projectIso3D(0, 0, 0, 0.5, 0.5, 200, 400, 300)
    const peak = projectIso3D(0, 0.8, 0, 0.5, 0.5, 200, 400, 300)
    expect(peak.y).toBeLessThan(ground.y)
  })
})

describe("pipeline layout", () => {
  it("orders stages strictly left to right in bezier mode within viewport bounds", () => {
    const layout = computePipelineLayout(samplePipeline, 960, 440, "bezier")
    const s0 = layout.boxes.get("str-1")!
    const s2 = layout.boxes.get("jev-1")!
    const s4 = layout.boxes.get("out-1")!
    expect(s0.x).toBeLessThan(s2.x)
    expect(s2.x).toBeLessThan(s4.x)
    for (const box of layout.boxes.values()) {
      expect(box.x - box.w * 0.5).toBeGreaterThanOrEqual(0)
      expect(box.x + box.w * 0.5).toBeLessThanOrEqual(960)
    }
  })

  it("places all nodes inside the canvas in radial hub-and-spoke mode", () => {
    const layout = computePipelineLayout(samplePipeline, 960, 440, "radial")
    expect(layout.boxes.size).toBe(samplePipeline.nodes.length)
    for (const box of layout.boxes.values()) {
      expect(box.x).toBeGreaterThan(0)
      expect(box.x).toBeLessThan(960)
      expect(box.y).toBeGreaterThan(0)
      expect(box.y).toBeLessThan(440)
    }
  })
})

describe("chain recon layout", () => {
  it("layers claim at hop 0 through downstream evidence and attached chains", () => {
    const chainPayload: ChainPayload = {
      kind: "chain",
      sample: false,
      title: "CHAIN.RECON // causal.layered",
      root_label: "settlement.lag",
      selected_id: "n2",
      hops: 3,
      nodes: [
        {id: "claim", raw_id: null, code: "CLM-00", hop: 0, kind: "claim", label: "settlement.lag", title: "Claim", date: "2026-11-20", importance: 5, tone: "fact", badge: "CLAIM", meta: "3 nodes"},
        {id: "n1", raw_id: "n1", code: "EV-01", hop: 1, kind: "evidence", label: "dts.cash", title: "DTS cash", date: "2026-11-20", importance: 4, tone: "fact", badge: "EVID", meta: "treasury.gov"},
        {id: "n2", raw_id: "n2", code: "PT-02", hop: 2, kind: "point", label: "rrp.drains", title: "RRP drains", date: "2026-11-23", importance: 3, tone: "neutral", badge: "POINT", meta: "2026-11-23"},
        {id: "att-1", raw_id: null, code: "SUP-01", hop: 3, kind: "supports", label: "funding.spread", title: "Funding spread", date: "2026-11-26", importance: 4, tone: "support", badge: "SUP", meta: "Supports"},
      ],
      edges: [
        {id: "e1", from: "claim", to: "n1", relation: "anchor", tone: "fact"},
        {id: "e2", from: "n1", to: "n2", relation: "led_to", tone: "fact"},
        {id: "e3", from: "n2", to: "att-1", relation: "stance_supports", tone: "support"},
      ],
      discovered: [],
      summary: {nodes: 4, edges: 3, hops: 3, evidence: 1, points: 1, series: 0, supporting: 1, disputing: 0},
      cmd: "recon --hops 3",
    }

    const layout = computeChainLayout(chainPayload, 900, 420)
    expect(layout.positions.get("claim")!.x).toBeLessThan(layout.positions.get("n1")!.x)
    expect(layout.positions.get("n1")!.x).toBeLessThan(layout.positions.get("n2")!.x)
    expect(layout.positions.get("n2")!.x).toBeLessThan(layout.positions.get("att-1")!.x)
  })
})

describe("lake 3D tower projection", () => {
  it("projects tower top corners above base corners with valid hit bounds", () => {
    const tower: LakeTower = {
      id: "tower-1",
      code: "T-1587",
      name: "macro.desk",
      title: "Macro Desk",
      x: 0.1,
      z: -0.2,
      width: 0.2,
      depth: 0.2,
      height: 0.85,
      elevation_label: "SIG +085  N 04",
      items: 4,
      citations: 6,
      signal: 2,
      fact: 2,
      hype: 0,
      tone: "signal",
      top_title: "Repo clears 7 bp above fixing",
      href: "/lake",
    }

    const proj = projectLakeTower(tower, 0.54, 0.52, 220, 450, 300)
    expect(proj.topCorners).toHaveLength(4)
    expect(proj.baseCorners).toHaveLength(4)
    expect(proj.anchor.y).toBeLessThan(proj.bounds.maxY)
    expect(proj.bounds.maxX).toBeGreaterThan(proj.bounds.minX)
  })
})
