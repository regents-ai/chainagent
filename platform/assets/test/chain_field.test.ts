import {prepareShader} from "@vgpu/wgsl/prepare"
import {describe, expect, it} from "vitest"
import {
  CHAMFER, DEPTH, HEIGHT, STILL_TIME, WIDTH, burstOrigin, chainPosition, framing,
  frontierIndices, intakePoint, nextTime, nodeAtRay, nodeScale, outputSign, palette, project,
  type FieldNode, type Vec3,
} from "../js/chain_field/model"
import {fieldCamera, rayThrough} from "../js/chain_field/camera"
import {writeChainGeometry} from "../js/chain_field/chain_field_renderer"
import * as shaders from "../js/chain_field/shaders"

const nodes = (count: number): FieldNode[] => Array.from({length: count}, (_, i) => ({
  id: String(i), title: `Observation ${i + 1}`, tag: "fact", subtracted: false,
}))

describe("the observatory", () => {
  it.each(["dark", "light"] as const)("uses the source housing colour on every exit rail in %s mode", theme => {
    const colours = palette(theme)
    const tags = ["fact", "signal", "hype", "risk", "event"]
    const chain = nodes(tags.length).map((node, i) => ({...node, tag: tags[i]!, subtracted: i === 0 || i === 2}))
    const housings: number[][] = []
    const paths: number[][] = []
    writeChainGeometry(chain, colours, {append: (...row) => housings.push(row)}, {append: (...row) => paths.push(row)})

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

  it("switches a supporting node's output sign on subtraction and gives a risk cap a minus", () => {
    const [node] = nodes(1)
    for (const tag of ["fact", "signal", "hype", "event", "prior"]) {
      expect(outputSign({...node!, tag})).toBe(1)
      expect(outputSign({...node!, tag, subtracted: true})).toBe(-1)
    }
    expect(outputSign({...node!, tag: "risk"})).toBe(-1)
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
