// The homepage network as the server encodes it into `data-scene`, the live state the
// director animates and the renderer draws, and the geometry both share.

export type Vec3 = [number, number, number]

export type Ink = "ground" | "lift" | "axis" | "lit" | "supports" | "disputes"
export type Inks = Record<Ink, Vec3>

/** The resting camera: it orbits `target` from `distance`, and sways by `sway` in yaw. */
export type Rest = {yaw: number; pitch: number; distance: number; sway: number; curve: number; target: Vec3}
/** The axis triad: where it starts, where each line ends, and the dated steps along x. */
export type Axis = {origin: Vec3; x: Vec3; y: Vec3; z: Vec3; tick: number; ticks: {p: Vec3; label: string}[]}
export type SceneChain = {id: string; title: string; lane: number; impact: number | null}

type NodeBase = {
  id: string
  p: Vec3
  r: number
  lane: number
  chain: string
  title: string
  subtracted: boolean
  powered: boolean
  terminal: boolean
  ink: Ink
}
export type EventNode = NodeBase & {kind: "event"; tag: string; when: string; effect: 1 | -1; importance: number}
export type SeriesNode = NodeBase & {kind: "series"; tag: string; when: string; effect: 1 | -1; strength: number; path: Vec3[]}
export type OutputNode = NodeBase & {kind: "output"; tag: null; when: null; effect: null}
export type SceneNode = EventNode | SeriesNode | OutputNode

export type SceneLink = {
  a: string
  b: string
  kind: "rail" | "read" | "merge"
  lane: number
  ink: Ink
  powered: boolean
  strength: number
}

export type Scene = {camera: Rest; axis: Axis; chains: SceneChain[]; nodes: SceneNode[]; links: SceneLink[]}

export type LiveNode = {
  spec: SceneNode
  x: number; y: number; z: number; r: number
  /** A series' line as currently drawn; empty for the rest. */
  path: Vec3[]
  presence: number; charge: number; focus: number; flash: number
  /** How brightly a series draws behind the sweep. */
  trail: number
}
export type LiveLink = {spec: SceneLink; from: LiveNode; to: LiveNode; head: number; heat: number}
/** The camera as it moves: where a drag turned it, its sway, and the target and distance it eases to. */
export type LiveCamera = {yaw: number; pitch: number; sway: number; tx: number; ty: number; tz: number; distance: number}
/** How far the sweep has crossed the time window, 0 to 1. */
export type Sweep = {at: number}

// What the renderer reads each frame. The director owns it.
export type Live = {
  readonly scene: Scene
  readonly nodes: readonly LiveNode[]
  readonly links: readonly LiveLink[]
  readonly camera: LiveCamera
  readonly sweep: Sweep
  seek(seconds: number): void
}

// Reduced motion shows the loop at one composed instant: the sweep has crossed to today
// and the conclusion holds its pulse.
export const STILL_TIME = 6.75
export const nextTime = (time: number, elapsed: number, calm: boolean) =>
  calm ? STILL_TIME : time + Math.min(Math.max(0, elapsed), 0.08)

// The smallest a ring may look on screen, in pixels, however far it is.
export const MIN_RADIUS = 3
// How near a series' line a pointer must come to reach it, in pixels.
const LINE_REACH = 7

/** The world x the sweep has reached. */
export const cursorOf = ({axis}: Scene, {at}: Sweep) => {
  const from = axis.ticks[0]!.p[0]
  return from + (axis.ticks.at(-1)!.p[0] - from) * at
}

/** A link's cubic: it leaves and arrives level with the time axis. */
export function linkControls(a: Vec3, b: Vec3, curve: number): [Vec3, Vec3] {
  const reach = (b[0] - a[0]) * curve
  return [[a[0] + reach, a[1], a[2]], [b[0] - reach, b[1], b[2]]]
}

/**
 * The cubic pieces of a smooth line through `points` (Catmull-Rom, with mirrored ends
 * so the line leaves and arrives straight): each is [start, control, control, end].
 */
export function smoothPieces(points: readonly Vec3[]): [Vec3, Vec3, Vec3, Vec3][] {
  const at = (i: number): Vec3 => {
    if (i < 0) return mirror(points[0]!, points[1] ?? points[0]!)
    if (i >= points.length) return mirror(points.at(-1)!, points.at(-2) ?? points.at(-1)!)
    return points[i]!
  }
  const pieces: [Vec3, Vec3, Vec3, Vec3][] = []
  for (let i = 0; i < points.length - 1; i++) {
    const [p0, p1, p2, p3] = [at(i - 1), at(i), at(i + 1), at(i + 2)]
    pieces.push([p1, add(p1, scale(sub(p2, p0), 1 / 6)), sub(p2, scale(sub(p3, p1), 1 / 6)), p2])
  }
  return pieces
}

export function cubic([a, c, d, b]: readonly [Vec3, Vec3, Vec3, Vec3], t: number): Vec3 {
  const s = 1 - t
  const k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
  return [0, 1, 2].map(i => k0 * a[i]! + k1 * c[i]! + k2 * d[i]! + k3 * b[i]!) as Vec3
}

export const lerp3 = (a: Vec3, b: Vec3, t: number): Vec3 => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
const add = (a: Vec3, b: Vec3): Vec3 => [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
const sub = (a: Vec3, b: Vec3): Vec3 => [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
const scale = (a: Vec3, k: number): Vec3 => [a[0] * k, a[1] * k, a[2] * k]
const mirror = (end: Vec3, next: Vec3): Vec3 => sub(scale(end, 2), next)

/** Every point the picture keeps in frame: each ring's reach, each series' line, the axis and its labels. */
export function framePoints({axis, nodes}: Scene): Vec3[] {
  const reach = nodes.flatMap(({p: [x, y, z], r}): Vec3[] =>
    [[x - r, y, z], [x + r, y, z], [x, y - r, z], [x, y + r, z], [x, y, z - r], [x, y, z + r]])
  const lines = nodes.flatMap(node => node.kind === "series" ? node.path : [])
  const ticks = axis.ticks.flatMap(({p}): Vec3[] => [p, [p[0], p[1] - 0.45, p[2]]])
  return [...reach, ...lines, axis.origin, axis.x, axis.y, axis.z, ...ticks]
}

export function project(matrix: ArrayLike<number>, [x, y, z]: Vec3) {
  const row = (i: number) => matrix[i]! * x + matrix[4 + i]! * y + matrix[8 + i]! * z + matrix[12 + i]!
  const w = row(3)
  return {u: (row(0) / w + 1) / 2, v: (1 - row(1) / w) / 2, w}
}

// A ring's radius on screen, for a node at clip depth w in a view `height` pixels tall.
export const screenRadius = (r: number, w: number, focal: number, height: number) =>
  Math.max(MIN_RADIUS, r * focal * height / 2 / w)

// The distance from (px, py) to the segment (ax, ay)–(bx, by).
function toSegment(px: number, py: number, ax: number, ay: number, bx: number, by: number) {
  const dx = bx - ax, dy = by - ay
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / Math.max(1e-9, dx * dx + dy * dy)))
  return Math.hypot(px - ax - dx * t, py - ay - dy * t)
}

// The node under a point (u, v in 0..1 of a width × height view): the nearest ring, plus
// six pixels, that holds it; else the nearest series line within reach. Rings win.
export function nodeAt(
  matrix: ArrayLike<number>, focal: number, nodes: readonly LiveNode[], u: number, v: number, width: number, height: number,
): LiveNode | undefined {
  const px = u * width, py = v * height
  let ring: LiveNode | undefined
  let nearest = Infinity
  for (const node of nodes) {
    if (node.presence < 0.5) continue
    const at = project(matrix, [node.x, node.y, node.z])
    if (at.w <= 0) continue
    const distance = Math.hypot(at.u * width - px, at.v * height - py)
    if (distance <= screenRadius(node.r, at.w, focal, height) + 6 && distance < nearest) {
      ring = node
      nearest = distance
    }
  }
  if (ring) return ring
  let line: LiveNode | undefined
  nearest = LINE_REACH
  for (const node of nodes) {
    if (node.spec.kind !== "series" || node.presence < 0.5) continue
    const points = node.path.map(p => project(matrix, p)).filter(at => at.w > 0)
    for (let i = 0; i < points.length - 1; i++) {
      const a = points[i]!, b = points[i + 1]!
      const distance = toSegment(px, py, a.u * width, a.v * height, b.u * width, b.v * height)
      if (distance <= nearest) {
        line = node
        nearest = distance
      }
    }
  }
  return line
}
