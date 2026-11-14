/**
 * What the chain's picture shows at this moment, from where everything stands
 * (layout.ts): the camera, the zoom level, the open node, the relations turned
 * off, and the moves between one state and the next. Each frame it gives the
 * renderer a list of flat shapes in CSS pixels and the hook the place of every
 * word, so both are drawn from the same numbers in the same frame.
 *
 * The camera is fixed isometric: time runs right and down, a sheet's across runs
 * right and up, and up is up. Far stacks the planes into one deck beside the
 * chain's claim; Middle fits every plane and shows the Spine and each plane's
 * headline nodes; Near comes closer and shows every node and link. Moves take
 * BASE milliseconds and start from wherever the picture is, so a new one simply
 * takes over; a move asked for at once is simply there.
 *
 * A node or link of the reader's chain with open disputes carries a small diamond:
 * a node at its shoulder, a link at its middle. Its shape marks it, not its colour.
 */
import {layout, type GraphData, type Layout, type LinkSpot, type NodeSpot, type PlaneSpot, type Relation} from "./layout"

/** Far, Middle and Near. */
export type Level = 0 | 1 | 2
export type Rgb = readonly [number, number, number]
export type Ease = (progress: number) => number

/** The theme's colours, as the page states them (css/pages/chains.css). */
export type Palette = {
  ground: Rgb
  sheet: Rgb
  edge: Rgb
  ink: Rgb
  quiet: Rgb
  faint: Rgb
  tile: Rgb
  signal: Rgb
}

/** A word on the picture: what it names, where its anchor stands, and how much of it shows. */
export type Word = {
  key: string
  kind: "node" | "plane" | "tile"
  x: number
  y: number
  /** Which point of the word stands on (x, y), as a share of its width and height. */
  anchorX: number
  anchorY: number
  alpha: number
  /** Which word stays when two would overlap: the higher. */
  rank: number
  /** The tile's width, in CSS pixels. */
  width?: number
}

/** The chain as the page states it, with the ids of its nodes and links that have open disputes. */
export type Picture = GraphData & {disputed: string[]}

export type Frame = {
  items: Float32Array<ArrayBuffer>
  count: number
  words: Word[]
}

/** Floats per shape: five vec4s (shader.ts). */
export const FLOATS = 20
const QUAD = 0
const LINE = 1
const SHAPE = 2
const CIRCLE = 0
const DIAMOND = 1
const SQUARE = 2
const ARROW = 3

const COS = Math.cos(Math.PI / 6)
const SIN = 0.5

/** A world point on the flat picture before the camera: x right, y down. */
export const iso = (t: number, u: number, v: number): [number, number] => [COS * (t + u), SIN * (t - u) - v]

/** At Far the planes stand this much of their distance apart, as a deck. */
const DECK = 0.07
/** A node's radius in CSS pixels at scale 1, and a node inside an open chain's share of it. */
const RADIUS = 7
const NESTED_RADIUS = 0.7
/** A dispute's diamond, in CSS pixels at scale 1. */
const MARK = 4
/**
 * Room kept round the picture at Middle, in CSS pixels: the left, the right for the names of the
 * last planes' nodes, the top, and the bottom for the plane names.
 */
const PAD_LEFT = 28
const PAD_RIGHT = 128
const PAD_TOP = 32
const PAD_BOTTOM = 44
/** How near Near comes, against the scale that fits every plane. */
const NEAR_GAIN = 1.5
const NEAR_LEAST = 1.2
const NEAR_MOST = 1.9
/** Where a node is worth bringing into view: this far inside the picture's edge, in CSS pixels. */
const INSET = 40
/**
 * The start of a node's name, in CSS pixels: as far along as is weighed for a line
 * running through it, and one line of caption text tall.
 */
const NAME_REACH = 80
const NAME_LINE = 18
/** Which links are drawn over which: the heavier on top, and a step of the Spine over all. */
const LINK_WEIGHT: Record<Relation, number> = {related: 0, supports: 1, contradicts: 2, led_to: 3}

type Pose = {t: number; u: number; v: number; a: number; b: number; alpha: number}
type Camera = [x: number, y: number, scale: number]

/** Whether the line from (x0, y0) to (x1, y1) runs through the box from (left, top) to (right, bottom). */
export function crosses([x0, y0, x1, y1]: readonly number[], [left, top, right, bottom]: readonly number[]) {
  const [dx, dy] = [x1! - x0!, y1! - y0!]
  let [enter, leave] = [0, 1]
  for (const [p, q] of [[-dx, x0! - left!], [dx, right! - x0!], [-dy, y0! - top!], [dy, bottom! - y0!]] as const) {
    if (p === 0) {
      if (q < 0) return false
      continue
    }
    if (p < 0) enter = Math.max(enter, q / p)
    else leave = Math.min(leave, q / p)
    if (enter > leave) return false
  }
  return true
}

const mix = (from: number, to: number, k: number) => from + (to - from) * k
const clamp = (value: number, least: number, most: number) => Math.min(most, Math.max(least, value))

/** A move of a few numbers together, from wherever they are to where they are asked to go. */
class Move {
  private from: number[]
  private to: number[]
  private start = 0
  private duration = 0
  private ease: Ease = k => k

  constructor(at: number[]) {
    this.from = [...at]
    this.to = [...at]
  }

  at(now: number): number[] {
    if (this.duration <= 0 || now >= this.start + this.duration) return this.to
    const k = this.ease((now - this.start) / this.duration)
    return this.from.map((from, i) => mix(from, this.to[i]!, k))
  }

  target(): number[] {
    return this.to
  }

  go(to: number[], now: number, duration: number, ease: Ease) {
    this.from = [...this.at(now)]
    this.to = [...to]
    this.start = now
    this.duration = duration
    this.ease = ease
  }

  jump(to: number[]) {
    this.from = [...to]
    this.to = [...to]
    this.duration = 0
  }

  /** Stops where it is now. */
  halt(now: number) {
    this.jump(this.at(now))
  }

  moving(now: number) {
    return this.duration > 0 && now < this.start + this.duration
  }
}

/** The shapes of one frame, written into one growing row of floats. */
class Shapes {
  data: Float32Array<ArrayBuffer> = new Float32Array(FLOATS * 512)
  count = 0

  private slot(): number {
    if ((this.count + 1) * FLOATS > this.data.length) {
      const grown = new Float32Array(this.data.length * 2)
      grown.set(this.data)
      this.data = grown
    }
    return this.count++ * FLOATS
  }

  private paint(at: number, colour: Rgb, alpha: number, fill: Rgb, fillAlpha: number) {
    const d = this.data
    d[at + 8] = colour[0] * alpha
    d[at + 9] = colour[1] * alpha
    d[at + 10] = colour[2] * alpha
    d[at + 11] = alpha
    d[at + 12] = fill[0] * fillAlpha
    d[at + 13] = fill[1] * fillAlpha
    d[at + 14] = fill[2] * fillAlpha
    d[at + 15] = fillAlpha
  }

  /** A filled four-sided shape, its corners in drawing order: two along one edge, then the two across from them. */
  quad(corners: readonly number[], colour: Rgb, alpha: number) {
    const at = this.slot()
    this.data.set(corners, at)
    this.paint(at, colour, alpha, colour, 0)
    this.data.set([QUAD, 0, 0, 0], at + 16)
  }

  line(x0: number, y0: number, x1: number, y1: number, width: number, dash: number, colour: Rgb, alpha: number) {
    const at = this.slot()
    this.data.set([x0, y0, x1, y1, width, dash, 0, 0], at)
    this.paint(at, colour, alpha, colour, 0)
    this.data.set([LINE, 0, 0, 0], at + 16)
  }

  shape(
    x: number,
    y: number,
    kind: number,
    radius: number,
    stroke: number,
    turn: number,
    colour: Rgb,
    alpha: number,
    fill: Rgb,
    fillAlpha: number,
    dashed = false,
  ) {
    const at = this.slot()
    this.data.set([x, y, 0, 0, kind, radius, stroke, turn], at)
    this.paint(at, colour, alpha, fill, fillAlpha)
    this.data.set([SHAPE, dashed ? 1 : 0, 0, 0], at + 16)
  }
}

const nodeKey = (id: string) => `n:${id}`
const planeKey = (id: string) => `p:${id}`
const nodePose = (node: NodeSpot): Pose => ({t: node.t, u: node.u, v: node.v, a: node.size, b: 0, alpha: 1})
const planePose = (plane: PlaneSpot): Pose => ({
  t: plane.t,
  u: plane.u,
  v: plane.v,
  a: plane.halfU,
  b: plane.halfV,
  alpha: 1,
})
const blend = (from: Pose, to: Pose, k: number): Pose => ({
  t: mix(from.t, to.t, k),
  u: mix(from.u, to.u, k),
  v: mix(from.v, to.v, k),
  a: mix(from.a, to.a, k),
  b: mix(from.b, to.b, k),
  alpha: mix(from.alpha, to.alpha, k),
})

export type ViewOptions = {
  /** For moves within the picture, and for what unfolds. */
  easeInOut: Ease
  easeOut: Ease
  duration: number
}

export function createGraphView(data: Picture, options: ViewOptions) {
  let target: Layout = layout(data)
  let disputed = new Set(data.disputed)
  /** What the picture showed when the layout last changed, and what has since left it. */
  let from = new Map<string, Pose>()
  let leaving: Layout = {planes: [], nodes: [], links: []}
  const morph = new Move([1])
  let morphEase = options.easeOut

  const level = new Move([1])
  const camera = new Move([0, 0, 1])
  let width = 1
  let height = 1
  let selected: string | null = null
  let hidden = new Set<Relation>()
  /** Whether the reader moved the picture by hand since its level last changed. */
  let panned = false
  /** A node to bring into view once the picture has a size to bring it into. */
  let revealing: string | null = null
  let clock = performance.now()

  let lastPositions = new Map<string, [number, number]>()
  let lastHits: {id: string; x: number; y: number; r: number}[] = []
  const shapes = new Shapes()

  const targetLevel = () => level.target()[0] as Level
  /** A change starts its move from this moment, not from the last frame drawn. */
  const tick = () => {
    clock = performance.now()
  }

  /** Every sheet's outline at a level, before the camera: the box round all of it. */
  const bounds = (lv: number) => {
    const collapse = mix(1, DECK, clamp(1 - lv, 0, 1))
    let x0 = Infinity
    let y0 = Infinity
    let x1 = -Infinity
    let y1 = -Infinity
    for (const plane of target.planes) {
      if (lv < 1 && plane.group !== "") continue
      for (const [du, dv] of [[-1, -1], [1, -1], [-1, 1], [1, 1]] as const) {
        const [x, y] = iso(plane.t * collapse, plane.u + du * plane.halfU, plane.v + dv * plane.halfV)
        x0 = Math.min(x0, x)
        y0 = Math.min(y0, y)
        x1 = Math.max(x1, x)
        y1 = Math.max(y1, y)
      }
    }
    return {x0, y0, x1, y1}
  }

  const wide = () => width >= 560

  /** Where the camera stands at a level, for this layout and this size. */
  const fit = (lv: Level): Camera => {
    if (lv === 0) {
      const box = bounds(0)
      const [roomX, roomY] = wide() ? [width * 0.4, height - 64] : [width - 48, height * 0.42]
      const scale = clamp(Math.min(roomX / (box.x1 - box.x0), roomY / (box.y1 - box.y0)), 0.15, 0.9)
      // The deck stands left of the claim on a wide picture, above it on a narrow one.
      const [sx, sy] = wide() ? [width * 0.27, height / 2] : [width / 2, height * 0.28]
      const cx = (box.x0 + box.x1) / 2
      const cy = (box.y0 + box.y1) / 2
      return [cx - (sx - width / 2) / scale, cy - (sy - height / 2) / scale, scale]
    }
    // Middle fits every plane, six and a chain open beside them even on a phone; a node
    // keeps its size (radiusScale) however small the planes become.
    const box = bounds(1)
    const scale = clamp(
      Math.min((width - PAD_LEFT - PAD_RIGHT) / (box.x1 - box.x0), (height - PAD_TOP - PAD_BOTTOM) / (box.y1 - box.y0)),
      0.08,
      1.25,
    )
    const middle: Camera = [
      (box.x0 + box.x1) / 2 - (PAD_LEFT - PAD_RIGHT) / 2 / scale,
      (box.y0 + box.y1) / 2 - (PAD_TOP - PAD_BOTTOM) / 2 / scale,
      scale,
    ]
    if (lv === 1) return middle
    const near = clamp(scale * NEAR_GAIN, NEAR_LEAST, NEAR_MOST)
    return [middle[0], middle[1], near]
  }

  /** A top-level node's place on the flat picture, as the layout now has it. */
  const placeOf = (id: string): [number, number] | undefined => {
    const node = target.nodes.find(node => node.id === id && node.group === "")
    return node && iso(node.t, node.u, node.v)
  }

  const durationFor = (animate: boolean) => (animate ? options.duration : 0)

  const moveCamera = (to: Camera, animate: boolean) => {
    if (animate) camera.go(to, clock, options.duration, options.easeInOut)
    else camera.jump(to)
  }

  /** The poses everything stands in now, mid-move or not. */
  const posesNow = () => {
    const poses = new Map<string, Pose>()
    const k = morphEase(morph.at(clock)[0]!)
    for (const node of target.nodes) poses.set(nodeKey(node.id), poseOf(nodeKey(node.id), nodePose(node), node.group, k))
    for (const plane of target.planes) {
      poses.set(planeKey(plane.id), poseOf(planeKey(plane.id), planePose(plane), plane.group, k))
    }
    for (const node of leaving.nodes) poses.set(nodeKey(node.id), leavingPose(nodeKey(node.id), node.group, k))
    for (const plane of leaving.planes) poses.set(planeKey(plane.id), leavingPose(planeKey(plane.id), plane.group, k))
    return poses
  }

  /**
   * Where something that is in the layout stands, partway from where it was. What
   * is new unfolds out of the chain node it opens in, or simply appears where it
   * stands.
   */
  const poseOf = (key: string, to: Pose, group: string, k: number): Pose => {
    const was = from.get(key) ?? arrival(to, group)
    return k >= 1 ? to : blend(was, to, k)
  }

  const arrival = (to: Pose, group: string): Pose => {
    const parent = group === "" ? undefined : (from.get(nodeKey(group)) ?? target.nodes.find(n => n.id === group))
    if (!parent) return {...to, alpha: 0}
    return {t: parent.t, u: parent.u, v: parent.v, a: 0, b: 0, alpha: 0}
  }

  /** Something no longer in the layout folds back into its chain node, or fades where it stands. */
  const leavingPose = (key: string, group: string, k: number): Pose => {
    const was = from.get(key)!
    const parent = group === "" ? undefined : target.nodes.find(node => node.id === group)
    const to = parent ? {t: parent.t, u: parent.u, v: parent.v, a: 0, b: 0, alpha: 0} : {...was, alpha: 0}
    return blend(was, to, k)
  }

  const view = {
    /** A new layout: everything moves from where it stands now to where it now belongs. */
    setData(next: Picture, animate: boolean) {
      tick()
      disputed = new Set(next.disputed)
      const poses = posesNow()
      const previous = new Map<string, NodeSpot | PlaneSpot | LinkSpot>()
      for (const node of [...target.nodes, ...leaving.nodes]) previous.set(nodeKey(node.id), node)
      for (const plane of [...target.planes, ...leaving.planes]) previous.set(planeKey(plane.id), plane)
      const previousLinks = [...target.links, ...leaving.links]

      target = layout(next)
      const kept = new Set([...target.nodes.map(n => nodeKey(n.id)), ...target.planes.map(p => planeKey(p.id))])
      const keptLinks = new Set(target.links.map(link => link.id))
      leaving = {
        nodes: [...previous].flatMap(([key, spot]) => (key.startsWith("n:") && !kept.has(key) ? [spot as NodeSpot] : [])),
        planes: [...previous].flatMap(([key, spot]) => (key.startsWith("p:") && !kept.has(key) ? [spot as PlaneSpot] : [])),
        links: previousLinks.filter(link => !keptLinks.has(link.id)),
      }
      from = poses
      morphEase = options.easeOut
      morph.jump([0])
      morph.go([1], clock, durationFor(animate), k => k)
      if (!animate) view.settle()
      if (!panned) moveCamera(fit(targetLevel()), animate)
    },

    setSize(w: number, h: number) {
      if (w === width && h === height) return
      const first = width === 1 && height === 1
      width = Math.max(1, w)
      height = Math.max(1, h)
      if (!panned) camera.jump(fit(targetLevel()))
      if (first && revealing) view.reveal(revealing, false)
      revealing = null
    },

    setSelected(id: string | null) {
      selected = id
    },

    setHidden(relations: Set<Relation>) {
      hidden = relations
    },

    level: targetLevel,

    /**
     * Goes to a level. A wheel or a pinch names the point it happened at, which stays
     * where it is as the picture comes nearer; otherwise Near comes in on the open
     * node, or on the middle.
     */
    setLevel(next: Level, animate: boolean, at?: [number, number]) {
      if (next === targetLevel()) return
      tick()
      const moved = panned
      panned = false
      let to = fit(next)
      if (next === 2) {
        const now = camera.at(clock) as Camera
        // The middle of the room Middle keeps for the planes, where the reader moved it or where Middle has it.
        const seen = moved ? now : fit(1)
        const middle: [number, number] = [
          seen[0] + (PAD_LEFT - PAD_RIGHT) / 2 / seen[2],
          seen[1] + (PAD_TOP - PAD_BOTTOM) / 2 / seen[2],
        ]
        const focus: [number, number] = at
          ? [now[0] + (at[0] - width / 2) / now[2], now[1] + (at[1] - height / 2) / now[2]]
          : ((selected ? placeOf(selected) : undefined) ?? middle)
        // The point named stays under the pointer; the open node comes to the middle.
        to = at
          ? [focus[0] - (at[0] - width / 2) / to[2], focus[1] - (at[1] - height / 2) / to[2], to[2]]
          : [focus[0], focus[1], to[2]]
        panned = true
      }
      if (animate) level.go([next], clock, options.duration, options.easeInOut)
      else level.jump([next])
      moveCamera(to, animate)
    },

    /** Brings a node into view when it is not, and out of the deck. */
    reveal(id: string, animate: boolean) {
      if (width === 1 && height === 1) {
        revealing = id
        return
      }
      tick()
      if (targetLevel() === 0) view.setLevel(1, animate)
      const place = placeOf(id)
      if (!place) return
      const [cx, cy, scale] = camera.target() as Camera
      const x = (place[0] - cx) * scale + width / 2
      const y = (place[1] - cy) * scale + height / 2
      if (x >= INSET && x <= width - INSET && y >= INSET && y <= height - INSET) return
      panned = true
      moveCamera([place[0], place[1], scale], animate)
    },

    /** A drag: the picture follows the pointer exactly. */
    panBy(dx: number, dy: number) {
      tick()
      const [x, y, scale] = camera.at(clock) as Camera
      panned = true
      camera.jump([x - dx / scale, y - dy / scale, scale])
    },

    /** A pointer took hold: whatever the camera was doing stops where it is. */
    halt() {
      tick()
      camera.halt(clock)
    },

    /** Every move done at once. */
    settle() {
      for (const move of [morph, level, camera]) move.jump(move.target())
      leaving = {planes: [], nodes: [], links: []}
      from = new Map()
    },

    /** Advances the clock. True while anything is still on its way. */
    step(snap: boolean): boolean {
      clock = performance.now()
      const moving = morph.moving(clock) || level.moving(clock) || camera.moving(clock)
      if (snap) view.settle()
      else if (!morph.moving(clock) && leaving.nodes.length + leaving.planes.length + leaving.links.length > 0) {
        leaving = {planes: [], nodes: [], links: []}
      }
      return moving
    },

    /** The node pressed at a point, if any. */
    hit(x: number, y: number): string | null {
      let best: string | null = null
      let nearest = Infinity
      for (const spot of lastHits) {
        const d = Math.hypot(spot.x - x, spot.y - y)
        if (d <= Math.max(spot.r + 8, 14) && d < nearest) {
          nearest = d
          best = spot.id
        }
      }
      return best
    },

    /**
     * The node an arrow key moves to: along a link from the open node, the one most
     * nearly in the arrow's direction; with none open, the first of the Spine.
     */
    neighbour(dx: number, dy: number): string | null {
      const here = selected && lastPositions.get(selected)
      if (!selected || !here) {
        const spine = target.nodes.find(node => node.group === "" && node.spine)
        return (spine ?? target.nodes.find(node => node.group === ""))?.id ?? null
      }
      let best: string | null = null
      let closest = -Infinity
      for (const link of target.links) {
        if (link.group !== "" || hidden.has(link.relation)) continue
        const other = link.from === selected ? link.to : link.to === selected ? link.from : null
        const there = other && lastPositions.get(other)
        if (!other || !there) continue
        const length = Math.hypot(there[0] - here[0], there[1] - here[1]) || 1
        const along = ((there[0] - here[0]) * dx + (there[1] - here[1]) * dy) / length
        if (along > 0.2 && along > closest) {
          closest = along
          best = other
        }
      }
      return best
    },

    frame(palette: Palette): Frame {
      shapes.count = 0
      const words: Word[] = []
      const positions = new Map<string, [number, number]>()
      const hits: typeof lastHits = []
      const poses = posesNow()
      const lv = level.at(clock)[0]!
      const far = clamp(1 - lv, 0, 1)
      const shown = 1 - far
      const near = clamp(lv - 1, 0, 1)
      const collapse = mix(1, DECK, far)
      const [cx, cy, scale] = camera.at(clock) as Camera
      const toScreen = (t: number, u: number, v: number): [number, number] => {
        const [x, y] = iso(t * collapse, u, v)
        return [(x - cx) * scale + width / 2, (y - cy) * scale + height / 2]
      }
      const radiusScale = clamp(Math.sqrt(scale), 0.75, 1.3)

      // Sheets, the earliest first, so each later one stands in front.
      const planes = [...target.planes, ...leaving.planes]
        .map(plane => ({plane, pose: poses.get(planeKey(plane.id))!}))
        .sort((a, b) => a.pose.t - b.pose.t)
      for (const {plane, pose} of planes) {
        const alpha = pose.alpha * (plane.group === "" ? 1 : shown)
        if (alpha <= 0.002) continue
        const corner = (du: number, dv: number) => toScreen(pose.t, pose.u + du * pose.a, pose.v + dv * pose.b)
        const [a, b, c, d] = [corner(-1, 1), corner(1, 1), corner(-1, -1), corner(1, -1)]
        shapes.quad([...a, ...b, ...c, ...d], palette.sheet, alpha)
        for (const [p, q] of [[a, b], [b, d], [d, c], [c, a]] as const) {
          shapes.line(p[0], p[1], q[0], q[1], 1, 0, palette.edge, alpha)
        }
        // A plane's day stands under its sheet's near corner, clear of the edge rising away from it.
        const nameAlpha = alpha * shown
        if (nameAlpha > 0.002) {
          words.push({key: plane.id, kind: "plane", x: c[0], y: c[1] + 6, anchorX: 0, anchorY: 0, alpha: nameAlpha, rank: 5})
        }
      }

      // Each node: where it stands on screen, its size, and how much of it shows at this level.
      type Placed = {node: NodeSpot; x: number; y: number; r: number; alpha: number}
      const placed = new Map<string, Placed>()
      for (const node of [...target.nodes, ...leaving.nodes]) {
        const pose = poses.get(nodeKey(node.id))!
        const [x, y] = toScreen(pose.t, pose.u, pose.v)
        const top = node.group === ""
        const always = node.headline || (top && node.id === selected)
        const alpha = pose.alpha * shown * (always ? 1 : near)
        const r = RADIUS * radiusScale * (top ? 1 : NESTED_RADIUS) * (pose.a > 0 ? Math.min(1, pose.a / node.size) : 0)
        placed.set(node.id, {node, x, y, r, alpha})
        if (top) positions.set(node.id, [x, y])
      }

      // Links under the nodes, the lighter kinds first so a heavier one is never crossed out by
      // a fainter one along the same way; a led-to link and a step of the Spine point forward in time.
      const weight = (link: LinkSpot) => (link.spine ? 4 : LINK_WEIGHT[link.relation])
      const links = [...target.links, ...leaving.links].sort((a, b) => weight(a) - weight(b))
      // Every line drawn, end to end, and its weight, for the names to keep clear of.
      const drawn: [x0: number, y0: number, x1: number, y1: number, weight: number][] = []
      // The diamonds of what is disputed, drawn over everything else.
      const marks: [x: number, y: number, alpha: number][] = []
      for (const link of links) {
        const a = placed.get(link.from)
        const b = placed.get(link.to)
        if (!a || !b || hidden.has(link.relation)) continue
        const alpha = Math.min(a.alpha, b.alpha) * (link.spine ? 1 : near)
        if (alpha <= 0.002) continue
        const length = Math.hypot(b.x - a.x, b.y - a.y)
        if (length < a.r + b.r + 4) continue
        const [ux, uy] = [(b.x - a.x) / length, (b.y - a.y) / length]
        const nested = link.group === "" ? 1 : 0.75
        const arrow = link.relation === "led_to" ? (link.spine ? 6.5 : 5.5) * nested : 0
        const [x0, y0] = [a.x + ux * (a.r + 3), a.y + uy * (a.r + 3)]
        const [x1, y1] = [b.x - ux * (b.r + 3), b.y - uy * (b.r + 3)]
        const end = arrow > 0 ? [x1 - ux * arrow * 1.2, y1 - uy * arrow * 1.2] : [x1, y1]
        const look = {
          led_to: link.spine ? ([3.5, 0, palette.ink] as const) : ([2, 0, palette.ink] as const),
          supports: [1.25, 0, palette.quiet] as const,
          contradicts: [1.5, 5, palette.quiet] as const,
          related: [1, 0, palette.faint] as const,
        }[link.relation]
        drawn.push([x0, y0, x1, y1, look[0] * nested])
        shapes.line(x0, y0, end[0]!, end[1]!, look[0] * nested, look[1], look[2], alpha)
        if (arrow > 0) {
          shapes.shape(x1 - ux * arrow, y1 - uy * arrow, ARROW, arrow, 0, Math.atan2(uy, ux), look[2], alpha, look[2], alpha)
        }
        if (link.group === "" && disputed.has(link.id)) marks.push([(x0 + x1) / 2, (y0 + y1) / 2, alpha])
      }

      // The nodes: Evidence a filled disc, a Point an outlined diamond, a Chain a
      // tile on a tile, and one not available a dashed tile with nothing in it.
      for (const {node, x, y, r, alpha} of placed.values()) {
        if (alpha <= 0.002) continue
        if (node.kind === "evidence") {
          shapes.shape(x, y, CIRCLE, r * 0.85, 0, 0, palette.ink, alpha, palette.ink, alpha)
        } else if (node.kind === "point") {
          shapes.shape(x, y, DIAMOND, r * 1.2, 1.5, 0, palette.ink, alpha, palette.ground, alpha)
        } else if (node.reference === "gone") {
          shapes.shape(x, y, SQUARE, r * 0.95, 1.25, 0, palette.quiet, alpha, palette.sheet, alpha, true)
        } else {
          const back = r * 0.3
          shapes.shape(x + back, y - back, SQUARE, r * 0.95, 1.25, 0, palette.quiet, alpha, palette.sheet, alpha)
          const fill = node.reference === "open" ? palette.ink : palette.tile
          shapes.shape(x, y, SQUARE, r * 0.95, 1.25, 0, palette.ink, alpha, fill, alpha)
        }
        const top = node.group === ""
        if (top && node.id === selected) {
          shapes.shape(x, y, CIRCLE, r + 6, 2, 0, palette.signal, alpha, palette.signal, 0)
        }
        if (top && disputed.has(node.id)) marks.push([x + r * 0.85, y - r * 0.85, alpha])
        if (top && alpha > 0.5) hits.push({id: node.id, x, y, r})
        const rank = top ? (node.id === selected ? 6 : node.spine ? 3 : node.headline ? 2 : 1) : 0
        // A node's name sits to its right and just above it, clear of the links that run on in
        // time; below it, when the lines through the start of the name weigh less there.
        const left = x + r + 5
        const through = (top: number) =>
          drawn.reduce((sum, line) => sum + (crosses(line, [left, top, left + NAME_REACH, top + NAME_LINE]) ? line[4] : 0), 0)
        const below = through(y - 4) < through(y + 4 - NAME_LINE)
        words.push({key: node.id, kind: "node", x: left, y: below ? y - 4 : y + 4, anchorX: 0, anchorY: below ? 0 : 1, alpha, rank})
      }

      for (const [x, y, alpha] of marks) {
        shapes.shape(x, y, DIAMOND, MARK * radiusScale, 1.25, 0, palette.ground, alpha, palette.signal, alpha)
      }

      if (far > 0.002) {
        const [dx0, dy0] = wide() ? [width * 0.5, height / 2] : [24, height * 0.56]
        words.push({
          key: "tile",
          kind: "tile",
          x: dx0,
          y: dy0,
          anchorX: 0,
          anchorY: wide() ? 0.5 : 0,
          alpha: far,
          rank: 7,
          width: wide() ? width * 0.5 - 32 : width - 48,
        })
      }

      lastPositions = positions
      lastHits = hits
      return {items: shapes.data, count: shapes.count, words}
    },
  }

  camera.jump(fit(1))
  return view
}

export type GraphView = ReturnType<typeof createGraphView>
