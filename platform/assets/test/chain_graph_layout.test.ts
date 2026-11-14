// Invariant: a chain's picture stands the same way every time it is drawn. Its
// dated planes run in date order with the undated plane last; the Spine stands on
// each plane's centre line in spine order; no two nodes share a place, and each
// stands inside its own sheet; a node added later, or on a later plane, moves
// nothing already placed; and a chain open in place stands between its plane and
// the next, which stands back to make room.
import {describe, expect, it} from "vitest"
import {
  NESTED_LEAD,
  PITCH,
  UNDATED,
  layout,
  type ChainShape,
  type GraphData,
  type Kind,
  type Layout,
  type Relation,
} from "../js/chain_graph/layout"

const node = (id: string, kind: Kind, on: string | null, reference?: "closed" | "open" | "gone") => ({
  id,
  kind,
  on,
  ...(reference ? {reference} : {}),
})

const link = (from: string, to: string, relation: Relation = "led_to") => ({id: `${from}-${to}`, from, to, relation})

const drought: GraphData = {
  nodes: [
    node("prices", "point", "2026-08-01"),
    node("rain", "evidence", "2026-05-02"),
    node("note", "point", null),
    node("harvest", "evidence", "2026-07-14"),
    node("report", "evidence", "2026-07-14"),
  ],
  links: [link("rain", "harvest"), link("harvest", "prices", "supports"), link("report", "prices", "related")],
  spine: [["rain", "harvest"]],
  opened: {},
}

const place = (shown: Layout, id: string) => {
  const spot = shown.nodes.find(node => node.id === id)!
  return [spot.t, spot.u, spot.v]
}

/** Every node's place by id, for comparing two pictures. */
const places = (shown: Layout) => new Map(shown.nodes.map(node => [node.id, [node.t, node.u, node.v]]))

describe("the layout", () => {
  it("gives the same picture for the same chain", () => {
    expect(layout(drought)).toEqual(layout(structuredClone(drought)))
  })

  it("stands the dated planes in date order and the undated plane last", () => {
    const shown = layout(drought)
    expect(shown.planes.map(plane => plane.key)).toEqual(["2026-05-02", "2026-07-14", "2026-08-01", UNDATED])
    expect(shown.planes.map(plane => plane.t)).toEqual([0, PITCH, 2 * PITCH, 3 * PITCH])
  })

  it("stands the Spine on each plane's centre line, in spine order", () => {
    const shown = layout(drought)
    for (const id of ["rain", "harvest"]) expect(place(shown, id)[1]).toBe(0)
    expect(shown.nodes.find(node => node.id === "report")!.u).not.toBe(0)
    expect(shown.links.find(link => link.id === "rain-harvest")!.spine).toBe(true)
    expect(shown.links.find(link => link.id === "harvest-prices")!.spine).toBe(false)
  })

  it("puts Evidence on one side and Points and Chains on the other", () => {
    const shown = layout({
      ...drought,
      nodes: [...drought.nodes, node("ref", "chain", "2026-07-14", "closed"), node("why", "point", "2026-07-14")],
    })
    expect(place(shown, "report")[1]).toBeLessThan(0)
    expect(place(shown, "ref")[1]).toBeGreaterThan(0)
    expect(place(shown, "why")[1]).toBeGreaterThan(0)
  })

  it("marks the Spine and the first node of a plane without it as headlines", () => {
    const headlines = layout(drought).nodes.filter(node => node.headline).map(node => node.id)
    expect(headlines.sort()).toEqual(["harvest", "note", "prices", "rain"])
  })

  it("moves nothing already placed when a node is added to a later plane", () => {
    const before = places(layout(drought))
    const after = places(layout({...drought, nodes: [...drought.nodes, node("later", "evidence", "2026-09-30")]}))
    for (const [id, at] of before) {
      if (id !== "note") expect(after.get(id)).toEqual(at)
    }
  })

  it("unfolds an open chain between its plane and the next, which stands back", () => {
    const closed = layout({...drought, nodes: [...drought.nodes, node("ref", "chain", "2026-07-14", "closed")]})
    const nested: ChainShape = {
      nodes: [node("a", "evidence", "2025-01-01"), node("b", "point", "2025-02-01")],
      links: [link("a", "b")],
      spine: [["a", "b"]],
    }
    const open = layout({
      ...drought,
      nodes: [...drought.nodes, node("ref", "chain", "2026-07-14", "open")],
      opened: {ref: nested},
    })
    const inside = open.planes.filter(plane => plane.group === "ref")
    expect(inside.map(plane => plane.id)).toEqual(["ref/2025-01-01", "ref/2025-02-01"])
    expect(inside[0]!.t).toBe(PITCH + NESTED_LEAD)
    // Earlier planes stay; later ones stand back by what the open chain takes.
    expect(place(open, "rain")).toEqual(place(closed, "rain"))
    expect(place(open, "harvest")).toEqual(place(closed, "harvest"))
    expect(place(open, "prices")[0]).toBeGreaterThan(inside[1]!.t)
    expect(open.nodes.filter(node => node.group === "ref").map(node => node.id)).toEqual(["ref/a", "ref/b"])
    expect(open.links.find(link => link.id === "ref/a-b")).toMatchObject({from: "ref/a", to: "ref/b", spine: true})
    // A closed or unavailable chain node unfolds nothing.
    expect(closed.planes.every(plane => plane.group === "")).toBe(true)
    const gone = layout({
      ...drought,
      nodes: [...drought.nodes, node("ref", "chain", "2026-07-14", "gone")],
      opened: {ref: nested},
    })
    expect(gone.planes.every(plane => plane.group === "")).toBe(true)
  })
})

// ---- Generated chains ----

/** A small seeded random source, so a failing chain can be made again. */
function random(seed: number) {
  let state = seed >>> 0
  return () => {
    state = (state + 0x6d2b79f5) >>> 0
    let t = state
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}

const KINDS: Kind[] = ["evidence", "point", "chain"]
const RELATIONS: Relation[] = ["led_to", "supports", "contradicts", "related"]

/** A chain of up to 50 nodes on up to 6 planes with up to 100 links, and its Spine. */
function generated(seed: number, prefix = ""): ChainShape {
  const next = random(seed)
  const pick = <T>(from: readonly T[]) => from[Math.floor(next() * from.length)]!
  const days = Array.from({length: 1 + Math.floor(next() * 5)}, (_, i) => `2026-0${1 + i}-1${Math.floor(next() * 9)}`)
  const dates = [...days, null]
  const nodes = Array.from({length: 1 + Math.floor(next() * 50)}, (_, i) =>
    node(`${prefix}n${i}`, pick(KINDS), pick(dates), "closed"),
  )
  const order = (on: string | null) => (on === null ? "~" : on)
  const links = Array.from({length: Math.floor(next() * 100)}, (_, i) => {
    const [a, b] = [pick(nodes), pick(nodes)]
    return {id: `${prefix}l${i}`, from: a.id, to: b.id, relation: pick(RELATIONS)}
  }).filter(link => link.from !== link.to)
  // A Spine as the server would send one: led-to runs forward in time.
  const ledTo = links.filter(link => {
    const [a, b] = [nodes.find(n => n.id === link.from)!, nodes.find(n => n.id === link.to)!]
    return link.relation === "led_to" && order(a.on) < order(b.on)
  })
  const spine = ledTo.slice(0, 3).map(link => [link.from, link.to])
  return {nodes, links, spine}
}

describe("the layout of generated chains", () => {
  const seeds = Array.from({length: 200}, (_, i) => i + 1)

  it("holds every rule for each of them", () => {
    for (const seed of seeds) {
      const chain = generated(seed)
      const chainNode = chain.nodes.find(n => n.kind === "chain")
      const data: GraphData = {
        ...chain,
        nodes: chain.nodes.map(n => (n === chainNode ? {...n, reference: "open" as const} : n)),
        opened: chainNode ? {[chainNode.id]: generated(seed * 7919, "x")} : {},
      }
      const shown = layout(data)
      const context = `seed ${seed}`

      expect(layout(structuredClone(data)), context).toEqual(shown)

      // Planes in date order, the undated plane last, each standing after the one before.
      const top = shown.planes.filter(plane => plane.group === "")
      const keys = top.map(plane => plane.key)
      const dated = keys.filter(key => key !== UNDATED)
      expect(dated, context).toEqual([...dated].sort())
      if (keys.includes(UNDATED)) expect(keys.at(-1), context).toBe(UNDATED)
      for (let i = 1; i < shown.planes.length; i++) {
        expect(shown.planes[i]!.t, context).toBeGreaterThan(shown.planes[i - 1]!.t)
      }

      // The Spine on the centre line; no two nodes in one place; each inside its sheet.
      const onSpine = new Set(data.spine.flat())
      const seen = new Set<string>()
      for (const spot of shown.nodes) {
        if (spot.group === "" && onSpine.has(spot.id)) expect(spot.u, `${context} ${spot.id}`).toBe(0)
        const key = `${spot.t}|${spot.u}|${spot.v}`
        expect(seen.has(key), `${context} ${spot.id} at ${key}`).toBe(false)
        seen.add(key)
        const sheet = shown.planes.find(plane => plane.id === spot.plane)!
        expect(Math.abs(spot.u - sheet.u), context).toBeLessThan(sheet.halfU)
        expect(Math.abs(spot.v - sheet.v), context).toBeLessThan(sheet.halfV)
      }
      expect(shown.nodes.length, context).toBe(
        data.nodes.length + (chainNode ? data.opened[chainNode.id]!.nodes.length : 0),
      )

      // A node added on a plane after every other, or after every node on the last, moves nothing.
      const before = places(shown)
      for (const on of ["2027-12-31", dated.at(-1) ?? null]) {
        const after = places(layout({...data, nodes: [...data.nodes, node("added", "evidence", on)]}))
        for (const [id, at] of before) {
          // Only the undated plane, and a chain open on it, stand behind a new dated one.
          const spot = shown.nodes.find(n => n.id === id)!
          const owner = spot.group === "" ? spot : shown.nodes.find(n => n.id === spot.group)!
          if (!(on === "2027-12-31" && owner.plane === UNDATED)) expect(after.get(id), `${context} ${id}`).toEqual(at)
        }
      }
    }
  })
})
