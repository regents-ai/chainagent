import {prepareShader} from "@vgpu/wgsl/prepare"
import {describe, expect, it} from "vitest"
import {
  CHAMFER, DEPTH, HEIGHT, STILL_TIME, WIDTH, burstOrigin, chainPosition, framing,
  frontierIndices, intakePoint, nextTime, nodeAtRay, nodeScale, outputSign, palette, project,
  type FeedingChain, type FieldNode, type Vec3,
} from "../js/chain_field/model"
import {fieldCamera, rayThrough} from "../js/chain_field/camera"
import {capacity, writeChainGeometry, writeOutletGeometry} from "../js/chain_field/chain_field_renderer"
import * as shaders from "../js/chain_field/shaders"

const nodes = (count: number, lane = 0): FieldNode[] => Array.from({length: count}, (_, i) => ({
  lane, polarity: "bullish", effect: 1, id: `${lane}-${i}`, title: `Observation ${i + 1}`, tag: "fact", subtracted: false,
}))

describe("the observatory", () => {
  it.each(["dark", "light"] as const)("uses the source housing colour on every exit rail in %s mode", theme => {
    const colours = palette(theme)
    const tags = ["fact", "signal", "hype", "risk", "event"]
    const chain = nodes(tags.length).map((node, i) => ({...node, tag: tags[i]!, subtracted: i === 0 || i === 2}))
    const housings: number[][] = []
    const paths: number[][] = []
    writeChainGeometry(chain, [], 1, colours, {append: (...row) => housings.push(row)}, {append: (...row) => paths.push(row)})

    const tints = [colours.plus, colours.signal, colours.hype, colours.minus, colours.event]
    const active = housings.filter(row => row[8] === 0)
    for (const [i, housing] of active.entries()) {
      const expected = chain[i]!.subtracted ? colours.minus : tints[i]
      expect(housing.slice(4, 7)).toEqual(expected)
      // The GPU identifies intake segments by their station and bridges by their destination.
      const intake = paths.filter(row => row[12] === 0 && row[13] === i && row[15] === 0)
      const exits = paths.filter(row => row[12] === 0 && row[13] === i + 1 && row[15] === 1)
      expect(intake).toHaveLength(5 * 20)
      expect(exits).toHaveLength(i === chain.length - 1 ? 0 : 3 * 10)
      for (const segment of intake) expect(segment.slice(8, 11)).toEqual(tints[i])
      for (const segment of exits) expect(segment.slice(8, 11)).toEqual(housing.slice(4, 7))
    }
    expect(active).toHaveLength(chain.length)
  })

  it("prepares every scene and bloom pass with a reflected fragment entry point", () => {
    const passes = Object.entries(shaders).filter((entry): entry is [string, string] => typeof entry[1] === "string")
    expect(passes.map(([name]) => name).sort()).toEqual(["backdrop", "blur", "bright", "conduits", "emissions", "finish", "housing"])
    for (const [name, source] of passes) {
      const prepared = prepareShader(source, `chain_field_${name}.wgsl`)
      expect(prepared.version).toBe(2)
      expect(prepared.reflection.entryPoints.map(entry => entry.stage)).toContain("fragment")
    }
  })

  it("places both sibling chains farther away and makes their nodes smaller", () => {
    for (let i = 0; i < 5; i++) {
      for (const lane of [1, 2]) {
        expect(chainPosition(i, 5, lane)[2]).toBeLessThan(chainPosition(i, 5, lane - 1)[2])
        expect(nodeScale(i, 5, lane)).toBeLessThan(nodeScale(i, 5, lane - 1))
      }
    }
  })

  it("recedes into depth and keeps adjacent housings separate at maximum composition", () => {
    for (const count of [4, 5, 10, 11]) {
      for (let i = 1; i < count; i++) {
        const previous = chainPosition(i - 1, count)
        const current = chainPosition(i, count)
        const combinedWidth = WIDTH * (nodeScale(i - 1, count) + nodeScale(i, count))
        expect(current[0] - previous[0]).toBeGreaterThan(combinedWidth)
        expect(current[2]).toBeLessThan(previous[2])
      }
    }
  })

  it("brings distinct intake strands to the same node from below and in front", () => {
    for (let i = 0; i < 11; i++) {
      const node = chainPosition(i, 11)
      const origins = new Set<string>()
      for (let strand = 0; strand < 4; strand++) {
        const start = intakePoint(node, strand, 0)
        origins.add(start.toString())
        expect(start[1]).toBeLessThan(node[1])
        expect(start[2]).toBeGreaterThan(node[2])
        expect(intakePoint(node, strand, 1)).toEqual(node)
        let previous = Infinity
        for (let tick = 0; tick <= 20; tick++) {
          const point = intakePoint(node, strand, tick / 20)
          const distance = Math.hypot(...point.map((value, axis) => value - node[axis]!))
          expect(distance).toBeLessThan(previous)
          previous = distance
        }
      }
      expect(origins.size).toBe(4)
    }
  })

  it("emits persistent outputs only from the three most recent nodes, even for a short chain", () => {
    for (let count = 0; count <= 11; count++) {
      const ids = nodes(count).map((_, i) => i)
      expect(frontierIndices(count)).toEqual(ids.slice(-3))
    }
  })

  it("delivers an upstream edit at a frontier outlet and preserves the outlet of a recent edit", () => {
    for (let count = 1; count <= 11; count++) {
      const frontier = frontierIndices(count)
      for (let i = 0; i < count; i++) {
        const outlet = burstOrigin(i, count)
        expect(frontier).toContain(outlet)
        if (frontier.includes(i)) expect(outlet).toBe(i)
      }
    }
  })

  it("keeps a bearish fact, risk cap or subtraction negative regardless of tag", () => {
    const [node] = nodes(1)
    for (const tag of ["fact", "signal", "event", "prior"]) {
      expect(outputSign({...node!, tag})).toBe(1)
      expect(outputSign({...node!, tag, subtracted: true})).toBe(-1)
      expect(outputSign({...node!, tag, polarity: "bearish", effect: -1})).toBe(-1)
    }
    expect(outputSign({...node!, tag: "risk", polarity: "risk_cap", effect: -1})).toBe(-1)
    expect(outputSign({...node!, tag: "hype", polarity: "noise", effect: -1})).toBe(-1)
  })

  it.each([5, 11])("builds three live lanes and six continuous convergence rails with %i core stations", count => {
    const core = nodes(count)
    const colours = palette("dark")
    const feeding = [1, 2].map(lane => ({
      id: String(lane), title: "Feeder", lane, impact: lane === 1 ? 12 : -10,
      nodes: nodes(count, lane).map((node): FieldNode => lane === 1 ? node : {...node, polarity: "bearish", effect: -1}),
    }))
    const bodies: number[][] = []
    const paths: number[][] = []
    writeChainGeometry(core, feeding, -1, colours, {append: (...r) => bodies.push(r)}, {append: (...r) => paths.push(r)})
    expect(bodies).toHaveLength(count * 3)
    expect(paths).toHaveLength(count * 3 * 100 + (count - 1) * 3 * 30 + 168)
    expect(capacity.housings).toBe(33)
    expect(capacity.conduits).toBe(4368)
    for (const {lane, nodes: chain} of [{lane: 0, nodes: core}, ...feeding]) {
      for (const [i] of chain.entries()) {
        const center = chainPosition(i, chain.length, lane)
        const tint = lane === 2 ? colours.minus : colours.plus
        const housing = bodies.find(r => r[8] === lane && r[9] === i)!
        expect(housing.slice(4, 7)).toEqual(tint)
        const intake = paths.filter(r => r[12] === lane && r[13] === i && r[15] === 0)
        expect(intake).toHaveLength(100)
        expect(intake.filter(row => row[7] === 1).map(r => r.slice(4, 7))).toEqual(Array(5).fill(center))
        const exits = paths.filter(r => r[12] === lane && r[13] === i + 1 && r[15] === 1)
        expect(exits).toHaveLength(i === chain.length - 1 ? 0 : 30)
        for (const r of exits) expect(r.slice(8, 11)).toEqual(tint)
      }
    }
    const terminal = chainPosition(count - 1, count, 0)
    for (const {lane} of feeding) {
      const rails = paths.filter(r => r[12] === lane && r[15] === 2)
      expect(rails).toHaveLength(3 * 28)
      const midpoints = new Set<string>()
      for (let strand = 0; strand < 3; strand++) {
        const segments = rails.slice(strand * 28, (strand + 1) * 28)
        expect(segments[0]!.slice(0, 3)).toEqual(chainPosition(count - 1, count, lane))
        expect(segments[27]!.slice(4, 7)).toEqual(terminal)
        expect(segments[0]!.slice(8, 11)).toEqual(lane === 1 ? colours.plus : colours.minus)
        midpoints.add(segments[14]!.slice(0, 3).join())
        for (let i = 1; i < 28; i++) expect(segments[i]!.slice(0, 4)).toEqual(segments[i-1]!.slice(4, 8))
      }
      expect(midpoints.size).toBe(3)
    }
    expect(bodies.find(r => r[8] === 0 && r[9] === count - 1)!.slice(10)).toEqual([-1, 1])
  })

  it.each(["dark", "light"] as const)("powers down a disagreed drag fact independently of the chain impact in %s", theme => {
    const colours = palette(theme)
    const core = nodes(5)
    core[2] = {...core[2]!, polarity: "noise", effect: -1, tag: "hype"}
    const feeding = [1, 2].map(lane => ({
      id: String(lane), title: "", lane, impact: 0,
      nodes: nodes(5, lane).map((node, i): FieldNode => ({
        ...node, subtracted: i === 0, polarity: lane === 2 ? "risk_cap" : "bullish", effect: lane === 2 ? -1 : 1,
      })),
    }))
    const bodies: number[][] = []
    const paths: number[][] = []
    writeChainGeometry(core, feeding, -1, colours, {append: (...r) => bodies.push(r)}, {append: (...r) => paths.push(r)})
    const housing = (lane: number, i: number) => bodies.find(r => r[8] === lane && r[9] === i)!
    expect(housing(0, 2).slice(4, 7)).toEqual(colours.hype)
    expect(housing(0, 2)[10]).toBe(-1)
    expect(housing(1, 0).slice(4, 8)).toEqual([...colours.minus, 1])
    expect(housing(1, 1).slice(4, 8)).toEqual([...colours.plus, 1])
    const dormant = housing(2, 0)
    expect(dormant[7]).toBe(0)
    expect(dormant.slice(4, 7)).not.toEqual(colours.minus)
    expect(dormant[4]! - dormant[5]!).toBeLessThan(colours.minus[0] - colours.minus[1])
    expect(housing(2, 1).slice(4, 8)).toEqual([...colours.minus, 1])
    const paused = paths.filter(r => r[15] === 3)
    expect(paused).toHaveLength(2 * 3 * 28 + 5 * 20 + 3 * 10)
    expect(paused.filter(r => r[12] === 2 && r[13] === 1)).toHaveLength(30)
    for (const rail of paused) expect(rail.slice(8, 11)).toEqual(dormant.slice(4, 7))
  })

  it("scales convergence width and packet intensity and changes colour when counter-evidence flips the sign", () => {
    const colours = palette("dark")
    const rail = (impact: number) => {
      const paths: number[][] = []
      writeChainGeometry(nodes(5), [{id: "macro", title: "", lane: 1, impact, nodes: nodes(11, 1)}], 1,
        colours, {append() {}}, {append: (...r) => paths.push(r)})
      return paths[28]!
    }
    const [full, partial, off, reversed] = [12, 3, 0, -6].map(rail)
    expect(full![11]).toBeGreaterThan(partial![11]!)
    expect(partial![11]).toBeGreaterThan(off![11]!)
    expect(full![14]).toBeGreaterThan(partial![14]!)
    expect(off![15]).toBe(3)
    expect(reversed!.slice(8, 11)).toEqual(colours.minus)
    expect(reversed![15]).toBe(2)
  })

  it("emits all six edit bursts at the terminal with its latest verdict, even on a reversal", () => {
    const core = nodes(11).map((node): FieldNode => ({...node, effect: -1, polarity: "bearish"}))
    const terminal = core[10]!
    const marks: number[][] = []
    const bursts = Array(6).fill({id: terminal.id, sign: -1, born: 2})
    writeOutletGeometry(core, 1, bursts, {append: (...row) => marks.push(row)})
    expect(marks).toHaveLength(69)
    const full: number[][] = []
    const feeders = [1, 2].map(lane => ({id: String(lane), title: "", lane, impact: 3, nodes: nodes(11, lane)}))
    writeOutletGeometry(core, 1, bursts, {append: (...r) => full.push(r)}, feeders)
    expect(full).toHaveLength(capacity.glyphs)
    const origin = marks[14]!.slice(0, 3)
    expect(origin[0]).toBeGreaterThan(chainPosition(10, 11)[0])
    for (const mark of marks.slice(14)) {
      expect(mark.slice(0, 3)).toEqual(origin)
      expect(mark[3]).toBe(1)
    }
  })

  it("picks every housing on all three lanes in world space", () => {
    const core = nodes(5)
    const feeding: FeedingChain[] = [1, 2].map(lane => ({id: String(lane), title: "", lane, impact: 0, nodes: nodes(5, lane)}))
    for (const chain of [core, ...feeding.map(f => f.nodes)]) {
      for (const [index, node] of chain.entries()) {
        const [x, y, z] = chainPosition(index, chain.length, node.lane)
        expect(nodeAtRay([x, y + 10, z], [0, -1, 0], core, feeding)).toBe(node)
      }
    }
  })

  it("projects visible monoliths back to their workbench IDs at desktop and phone aspect ratios", () => {
    for (const perspective of ["public", "alpha", "beta"]) {
      for (const aspect of [0.85, 1.5, 2.4]) {
        const camera = fieldCamera(framing(perspective), aspect)
        const chain = nodes(perspective === "public" ? 4 : 5)
        for (const [index, node] of chain.entries()) {
          const center = project(camera.matrix, chainPosition(index, chain.length))
          expect(center.w).toBeGreaterThan(0)
          expect(center.u).toBeGreaterThan(0)
          expect(center.u).toBeLessThan(1)
          expect(center.v).toBeGreaterThan(0)
          expect(center.v).toBeLessThan(1)
          const ray = rayThrough(camera, center.u, center.v)
          expect(nodeAtRay(camera.eye, ray, chain)).toBe(node)
        }
      }
    }
  })

  it.each([5, 11])("picks all three lanes with %i stations each and brings each intake through the left edge", count => {
    const core = nodes(count)
    const feeding = [1, 2].map(lane => ({id: String(lane), title: "", lane, impact: 0, nodes: nodes(count, lane)}))
    for (const aspect of [1.35, 1.7, 2.45, 2.7]) {
      const camera = fieldCamera(framing("alpha"), aspect)
      for (const chain of [core, ...feeding.map(f => f.nodes)]) {
        for (const [i, node] of chain.entries()) {
          const center = chainPosition(i, chain.length, node.lane)
          const {u, v} = project(camera.matrix, center)
          expect([u, v].every(n => n > 0 && n < 1)).toBe(true)
          expect(nodeAtRay(camera.eye, rayThrough(camera, u, v), core, feeding)).toBe(node)
          for (let strand = 0; strand < 5; strand++) {
            expect(project(camera.matrix, intakePoint(center, strand, 0, node.lane)).u).toBeLessThan(0)
          }
        }
      }
    }
  })

  it("frames an ascending diagonal with room above the outlets in each default view", () => {
    for (const aspect of [0.9, 2.25]) {
      for (const perspective of ["alpha", "beta", "public"]) {
        const count = perspective === "public" ? 4 : 5
        const {matrix} = fieldCamera(framing(perspective), aspect)
        const first = project(matrix, chainPosition(0, count))
        const last = project(matrix, chainPosition(count - 1, count))
        expect(last.u - first.u).toBeGreaterThan(0.6)
        expect(first.v).toBeGreaterThan(last.v)
        expect(last.v).toBeGreaterThan(0.3)
      }
    }
  })

  it("hits the nearest solid on an overlapping ray and ignores solids behind the camera", () => {
    const chain = nodes(2)
    const [x, y, z] = chainPosition(0, 2)
    const end = chainPosition(1, 2)
    const direction: Vec3 = [x - end[0], y - end[1], z - end[2]]
    const eye: Vec3 = [end[0] - direction[0], end[1] - direction[1], end[2] - direction[2]]
    expect(nodeAtRay(eye, direction, chain)).toBe(chain[1])
    expect(nodeAtRay(eye, [-direction[0], -direction[1], -direction[2]], chain)).toBeNull()
    expect(nodeAtRay(eye, direction, [])).toBeNull()
  })

  it("picks the roof but misses the removed corner of its chamfered footprint", () => {
    const chain = nodes(1)
    const [x, y, z] = chainPosition(0, 1)
    const scale = nodeScale(0, 1)
    const fromAbove = (offset: number): Vec3 => [
      x + (WIDTH - offset) * scale, y + HEIGHT * scale + 1, z + (DEPTH - offset) * scale,
    ]
    expect(nodeAtRay(fromAbove(CHAMFER), [0, -1, 0], chain)).toBe(chain[0])
    expect(nodeAtRay(fromAbove(CHAMFER / 4), [0, -1, 0], chain)).toBeNull()
  })

  it("keeps signs legible on both grounds and preserves their red and green polarity", () => {
    const luminance = ([r, g, b]: Vec3) => 0.2126 * r + 0.7152 * g + 0.0722 * b
    for (const theme of ["dark", "light"] as const) {
      const {ground, plus, minus} = palette(theme)
      expect(plus[1]).toBeGreaterThan(plus[0])
      expect(minus[0]).toBeGreaterThan(minus[1])
      for (const glyph of [plus, minus]) {
        const difference = luminance(glyph) - luminance(ground)
        expect(theme === "dark" ? difference : -difference).toBeGreaterThan(0.25)
      }
    }
  })

  it("freezes reduced motion at a composed instant and bounds the first step after a suspension", () => {
    for (const elapsed of [0, 0.016, 10, 800]) expect(nextTime(0, elapsed, true)).toBe(STILL_TIME)
    expect(nextTime(5, -3, false)).toBe(5)
    expect(nextTime(5, 0.016, false)).toBeCloseTo(5.016)
    expect(nextTime(5, 800, false)).toBeLessThan(5.1)
  })

  it("returns independent camera poses so a drag never changes the next perspective's framing", () => {
    const camera = framing("alpha")
    camera.yaw += 0.3
    expect(framing("alpha").yaw).not.toBe(camera.yaw)
    const views = ["public", "alpha", "beta"].map(framing)
    expect(new Set(views.map(view => view.yaw)).size).toBe(3)
    for (const view of views) {
      expect(view.pitch).toBeGreaterThan(0)
      expect(view.pitch).toBeLessThan(Math.PI / 2)
      expect(view.distance).toBeGreaterThan(0)
    }
  })
})
