import {prepareShader} from "@vgpu/wgsl/prepare"
import {describe, expect, it} from "vitest"
import {
  computeChainLayout,
  cubicBezierPathD,
  cubicBezierPoint,
  pointToSegmentDistance,
} from "../js/telemetry/chain_graph"
import {chainReconWgsl} from "../js/telemetry/chain_vgpu"
import type {ChainPayload} from "../js/telemetry/palette"

const samplePayload: ChainPayload = {
  kind: "chain",
  sample: false,
  editable: true,
  title: "CHAIN.RECON // causal.layered",
  root_label: "Cryptography",
  selected_id: null,
  hops: 3,
  hop_dates: {"0": "2026-12-01", "1": "2026-12-01", "2": "2026-12-03", "3": "2026-12-05", "4": "2026-12-06"},
  nodes: [
    {
      id: "claim",
      raw_id: null,
      code: "CLM-00",
      hop: 0,
      kind: "claim",
      label: "Cryptography",
      title: "Cryptography claim",
      date: "2026-12-01",
      importance: 5,
      tone: "fact",
      badge: "CLAIM",
      meta: "3 nodes",
    },
    {
      id: "n1",
      raw_id: "n1",
      code: "PT-01",
      hop: 1,
      kind: "point",
      label: "Rumors surface",
      title: "Rumors surface",
      date: "2026-12-01",
      importance: 5,
      tone: "neutral",
      badge: "POINT",
      meta: "2026-12-01",
    },
    {
      id: "n2",
      raw_id: "n2",
      code: "PT-02",
      hop: 2,
      kind: "point",
      label: "Confidence weakens",
      title: "Confidence weakens",
      date: "2026-12-03",
      importance: 4,
      tone: "neutral",
      badge: "POINT",
      meta: "2026-12-03",
    },
    {
      id: "n3",
      raw_id: "n3",
      code: "PT-03",
      hop: 3,
      kind: "point",
      label: "Cyber demand rises",
      title: "Cyber demand rises",
      date: "2026-12-05",
      importance: 4,
      tone: "neutral",
      badge: "POINT",
      meta: "2026-12-05",
    },
  ],
  edges: [
    {id: "lnk-1", raw_id: "link-1", editable: true, from: "n1", to: "n2", relation: "led_to", tone: "fact"},
    {id: "lnk-2", raw_id: "link-2", editable: true, from: "n2", to: "n3", relation: "led_to", tone: "fact"},
  ],
  discovered: [],
  summary: {nodes: 4, edges: 2, hops: 3, evidence: 0, points: 3, series: 0, supporting: 0, disputing: 0},
  cmd: "recon --chain test",
}

describe("chain_graph edit geometry", () => {
  it("adds an extra clickable hop lane on the right in edit mode", () => {
    const viewLayout = computeChainLayout(samplePayload, 800, 420, false)
    const editLayout = computeChainLayout(samplePayload, 800, 420, true)

    expect(viewLayout.hopCount).toBe(3)
    expect(viewLayout.hopXs).toHaveLength(4)
    expect(editLayout.hopCount).toBe(4)
    expect(editLayout.hopXs).toHaveLength(5)
    expect(editLayout.positions.get("n1")?.x).toBe(editLayout.hopXs[1])
    expect(editLayout.positions.get("n3")?.x).toBe(editLayout.hopXs[3])
  })

  it("computes exact point-to-segment distance for edge click hit-testing", () => {
    const mid = pointToSegmentDistance({x: 50, y: 105}, {x: 0, y: 100}, {x: 100, y: 100})
    expect(mid.dist).toBeCloseTo(5, 4)
    expect(mid.t).toBeCloseTo(0.5, 4)

    const outside = pointToSegmentDistance({x: 120, y: 100}, {x: 0, y: 100}, {x: 100, y: 100})
    expect(outside.dist).toBeCloseTo(20, 4)
    expect(outside.t).toBe(1)
  })

  it("prepares the chain_recon.wgsl vgpu 0.6 shader as a valid v2 artifact", () => {
    const artifact = prepareShader(chainReconWgsl, "chain_recon.wgsl")
    expect(artifact.version).toBe(2)
    expect(artifact.producer).toBe("@vgpu/wgsl/prepare-v2")
    expect(artifact.wgsl).toContain("fs_main")
  })

  it("produces smooth horizontal-tangent cubic S-curves between ports", () => {
    const path = cubicBezierPathD({x: 100, y: 40}, {x: 300, y: 140})
    expect(path).toMatch(/^M 100\.0 40\.0 C /)
    const mid = cubicBezierPoint({x: 100, y: 40}, {x: 300, y: 140}, 0.5)
    expect(mid.x).toBeCloseTo(200, 1)
    expect(mid.y).toBeCloseTo(90, 1)
  })
})
