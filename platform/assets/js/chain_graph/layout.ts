/**
 * Where everything in a chain's picture stands, worked out in one place: the same
 * chain gives the same picture every time.
 *
 * The world has three axes. Time (t) runs from plane to plane; each dated plane is
 * a sheet standing across it, in date order, with the undated nodes on a last
 * sheet. On a sheet, u runs across and v up. The Spine stands on the sheet's
 * centre line (u = 0) in spine order; every other node takes the next free place
 * on its side, Evidence on the near side (u < 0) and Points and Chains on the far
 * side (u > 0), in the order the site learned of them, three rows to a column
 * and columns outward. A node added later therefore never moves one already
 * placed, and a node on a later plane never moves an earlier one.
 *
 * A chain node that is open unfolds the chain it refers to in place: that chain's
 * own planes, smaller, on slices of their own straight after the open node's
 * plane, the planes after it standing back to make room. The words drawn over the
 * picture are the page's own; nothing here holds any.
 */

export type Kind = "evidence" | "point" | "chain"
export type Relation = "led_to" | "supports" | "contradicts" | "related"
export const RELATIONS: readonly Relation[] = ["led_to", "supports", "contradicts", "related"]

/** A chain node's reference: shut, open in place, or not available to this reader. */
export type Reference = "closed" | "open" | "gone"

/** A chain as the page states it: no words, only its structure. */
export type ChainShape = {
  /** In the order the site learned of them; `on` is the ISO day, or null when undated. */
  nodes: {id: string; kind: Kind; on: string | null; reference?: Reference}[]
  links: {id: string; from: string; to: string; relation: Relation}[]
  /** Each led-to path to a final node, first cause first. */
  spine: string[][]
}

/** The reader's chain and, by chain node, each chain open in place at its pinned revision. */
export type GraphData = ChainShape & {opened: Record<string, ChainShape>}

/** The key of the plane a node stands on: its day, or "undated". */
export const UNDATED = "undated"
export const planeKey = (on: string | null) => on ?? UNDATED

export type PlaneSpot = {
  /** "<key>" on the reader's chain, "<chain node id>/<key>" inside an open one. */
  id: string
  key: string
  /** "" on the reader's chain, else the chain node it is open in. */
  group: string
  /** Where the sheet stands in time, and its middle across and up. */
  t: number
  u: number
  v: number
  /** Half the sheet across and up, in world units. */
  halfU: number
  halfV: number
}

export type NodeSpot = {
  /** The node's id on the reader's chain, "<chain node id>/<node id>" inside an open one. */
  id: string
  kind: Kind
  reference: Reference | null
  group: string
  plane: string
  t: number
  u: number
  v: number
  /** 1 on the reader's chain, smaller inside an open one. */
  size: number
  spine: boolean
  /** On the Spine, or the first node of a plane with none of it: labelled at Middle. */
  headline: boolean
}

export type LinkSpot = {
  id: string
  from: string
  to: string
  relation: Relation
  /** A step along the Spine, drawn heaviest. */
  spine: boolean
  group: string
}

export type Layout = {planes: PlaneSpot[]; nodes: NodeSpot[]; links: LinkSpot[]}

/** World units between one plane and the next. */
export const PITCH = 230
/** World units between columns across a sheet, and between rows up it. */
export const STEP_U = 46
export const STEP_V = 40
/** Rows in each side column, from the middle out. */
export const SIDE_ROWS = [0, 1, -1] as const
/** How much smaller a chain open in place is drawn. */
export const NESTED = 0.5
/** World units from a plane to the first slice of a chain open on it, and from the last slice on. */
export const NESTED_LEAD = PITCH * 0.6
/** A sheet's edge stands this many steps past its outermost node, and never nearer the middle than the minimum. */
const MARGIN = 0.75
const LEAST_HALF = 1.75

/** The planes of a chain, in date order with the undated plane last; each plane's nodes in the order the site learned of them. */
export function planesOf(shape: ChainShape): {key: string; nodes: ChainShape["nodes"]}[] {
  const byKey = new Map<string, ChainShape["nodes"]>()
  for (const node of shape.nodes) {
    const key = planeKey(node.on)
    const plane = byKey.get(key)
    if (plane) plane.push(node)
    else byKey.set(key, [node])
  }
  // ISO days sort as text; the undated plane goes last.
  const keys = [...byKey.keys()].sort((a, b) =>
    a === UNDATED ? 1 : b === UNDATED ? -1 : a < b ? -1 : a > b ? 1 : 0,
  )
  return keys.map(key => ({key, nodes: byKey.get(key)!}))
}

/** The node ids on the Spine, each once, in the order its paths list them. */
export function spineOrder(spine: string[][]): string[] {
  return [...new Set(spine.flat())]
}

/** The steps along the Spine, as "from>to". */
function spineSteps(spine: string[][]): Set<string> {
  const steps = new Set<string>()
  for (const path of spine) for (let i = 1; i < path.length; i++) steps.add(`${path[i - 1]}>${path[i]}`)
  return steps
}

/** The n-th row from the middle out: 0, 1, -1, 2, -2, ... */
const centreRow = (n: number) => (n % 2 === 1 ? (n + 1) / 2 : -n / 2)

/**
 * One chain's planes, nodes and links, its first plane standing at `origin` and
 * drawn at `size`. After each plane, `afterPlane` says where in time the next one
 * stands, so the caller can make room behind a plane.
 */
function placeChain(
  shape: ChainShape,
  origin: {t: number; u: number; v: number},
  size: number,
  group: string,
  out: Layout,
  afterPlane: (plane: PlaneSpot, nodes: NodeSpot[], t: number) => number,
): void {
  const prefix = group === "" ? "" : `${group}/`
  const onSpine = spineOrder(shape.spine)
  const spineRank = new Map(onSpine.map((id, index) => [id, index]))
  const steps = spineSteps(shape.spine)
  let t = origin.t

  for (const plane of planesOf(shape)) {
    const spot: PlaneSpot = {
      id: `${prefix}${plane.key}`,
      key: plane.key,
      group,
      t,
      u: origin.u,
      v: origin.v,
      halfU: 0,
      halfV: 0,
    }
    const spine = plane.nodes.filter(node => spineRank.has(node.id))
    spine.sort((a, b) => spineRank.get(a.id)! - spineRank.get(b.id)!)
    const placed: NodeSpot[] = []
    const at = (node: ChainShape["nodes"][number], u: number, v: number, headline: boolean) =>
      placed.push({
        id: `${prefix}${node.id}`,
        kind: node.kind,
        reference: node.kind === "chain" ? (node.reference ?? "closed") : null,
        group,
        plane: spot.id,
        t,
        u: origin.u + u * STEP_U * size,
        v: origin.v + v * STEP_V * size,
        size,
        spine: spineRank.has(node.id),
        headline,
      })

    spine.forEach((node, index) => at(node, 0, centreRow(index), true))
    const sides = {near: 0, far: 0}
    let headline = spine.length === 0
    let reach = {u: 1, v: 1}
    for (const node of plane.nodes) {
      if (spineRank.has(node.id)) continue
      const side = node.kind === "evidence" ? "near" : "far"
      const slot = sides[side]++
      const column = 1 + Math.floor(slot / SIDE_ROWS.length)
      const row = SIDE_ROWS[slot % SIDE_ROWS.length]
      at(node, side === "near" ? -column : column, row, headline)
      headline = false
      reach = {u: Math.max(reach.u, column), v: Math.max(reach.v, Math.abs(row))}
    }
    for (const index of spine.keys()) reach.v = Math.max(reach.v, Math.abs(centreRow(index)))

    spot.halfU = Math.max(reach.u + MARGIN, LEAST_HALF) * STEP_U * size
    spot.halfV = Math.max(reach.v + MARGIN, LEAST_HALF) * STEP_V * size
    out.planes.push(spot)
    out.nodes.push(...placed)
    t = afterPlane(spot, placed, t)
  }

  for (const link of shape.links) {
    out.links.push({
      id: `${prefix}${link.id}`,
      from: `${prefix}${link.from}`,
      to: `${prefix}${link.to}`,
      relation: link.relation,
      spine: link.relation === "led_to" && steps.has(`${link.from}>${link.to}`),
      group,
    })
  }
}

/** The whole picture of a chain, with each chain open in it unfolded in place. */
export function layout(data: GraphData): Layout {
  const out: Layout = {planes: [], nodes: [], links: []}
  placeChain(data, {t: 0, u: 0, v: 0}, 1, "", out, (_plane, placed, t) => {
    let next = t
    let unfolded = false
    for (const node of placed) {
      const nested = node.reference === "open" ? data.opened[node.id] : undefined
      if (!nested) continue
      unfolded = true
      next += NESTED_LEAD
      const start = next
      placeChain(nested, {t: start, u: node.u, v: node.v}, NESTED, node.id, out, (_p, _n, nestedT) => {
        next = nestedT
        return nestedT + PITCH * NESTED
      })
    }
    return next + (unfolded ? NESTED_LEAD : PITCH)
  })
  return out
}
