// The homepage network as the server encodes it into `data-scene`, the live state the
// director animates and the renderer draws, and the geometry both share.

export type Vec3 = [number, number, number]

export type Ink = "ground" | "lift" | "lit" | "supports" | "disputes"
export type Inks = Record<Ink, Vec3>

/** The resting camera orbits its target at the fitted distance. */
export type Rest = {yaw: number; pitch: number; distance: number; target: Vec3}
/** One day: a solid plane standing on the floor, `half` thick either side of x. */
export type TimePlane = {x: number; y0: number; y1: number; z0: number; z1: number; half: number; label: string; today: boolean}
/** The finite floor the planes stand on and the ribbon lies across. */
export type Floor = {x0: number; x1: number; z0: number; z1: number; y: number}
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
export type EventNode = NodeBase & {kind: "event"; tag: string; when: string; effect: 1 | -1; stance: string; importance: number}
/** A figure or headline a stream carries, in the ink of the side its reading takes. */
export type FeedItem = {text: string; ink: Ink}
/** A strand of the ribbon: `p` is its tip at today, `feed` its items oldest first, the last its latest. */
export type SeriesNode = NodeBase & {kind: "series"; tag: string; effect: 1 | -1; stance: string; strength: number; path: Vec3[]; feed: FeedItem[]}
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

export type Scene = {
  camera: Rest
  planes: TimePlane[]
  floor: Floor
  chains: SceneChain[]
  nodes: SceneNode[]
  links: SceneLink[]
  /** The streams whose packets carry a chip, one per chain. */
  chips: string[]
}

export type LiveNode = {
  spec: SceneNode
  x: number; y: number; z: number; r: number
  /** A series' strand as currently drawn; empty for the rest. */
  path: Vec3[]
  presence: number; charge: number; focus: number; flash: number
}
export type LiveLink = {spec: SceneLink; from: LiveNode; to: LiveNode; head: number; heat: number}
export type LivePlane = {spec: TimePlane; flash: number}
/** The camera as it moves: where a drag turned it, and the target and distance it eases to. */
export type LiveCamera = {yaw: number; pitch: number; tx: number; ty: number; tz: number; distance: number}
/** How far the sweep has crossed the days, 0 to 1. */
export type Sweep = {at: number}

// What the renderer reads each frame. The director owns it.
export type Live = {
  readonly scene: Scene
  readonly nodes: readonly LiveNode[]
  readonly links: readonly LiveLink[]
  readonly planes: readonly LivePlane[]
  readonly camera: LiveCamera
  readonly sweep: Sweep
  seek(seconds: number): void
}

// A frame's clock never jumps more than this, so a stalled tab resumes where it was.
export const nextTime = (time: number, elapsed: number) => time + Math.min(Math.max(0, elapsed), 0.08)

// The smallest a node may look on screen, in pixels, however far it is.
export const MIN_RADIUS = 3
// How near a strand a pointer must come to reach it, in pixels.
const LINE_REACH = 7

/** The world x the sweep has reached, from the first day's plane to today's. */
export const cursorOf = ({planes}: Scene, {at}: Sweep) => {
  const from = planes[0]!.x
  return from + (planes.at(-1)!.x - from) * at
}

export const lerp3 = (a: Vec3, b: Vec3, t: number): Vec3 => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]

/** Every point the picture keeps in frame: each node's reach, each strand, each plane, its date and the chips' room. */
export function framePoints({nodes, planes, floor}: Scene): Vec3[] {
  const reach = nodes.flatMap(({p: [x, y, z], r}): Vec3[] =>
    [[x - r, y, z], [x + r, y, z], [x, y - r, z], [x, y + r, z], [x, y, z - r], [x, y, z + r]])
  const strands = nodes.flatMap(node => node.kind === "series" ? node.path : [])
  const corners = planes.flatMap(({x, y0, y1, z0, z1, half}): Vec3[] =>
    [-half, half].flatMap(dx => [[x + dx, y0, z0], [x + dx, y0, z1], [x + dx, y1, z0], [x + dx, y1, z1]] as Vec3[]))
  const labels = planes.map(({x, y1, z1}): Vec3 => [x, y1 + 0.42, z1 - 0.2])
  const chips: Vec3[] = [[planes[0]!.x, floor.y, floor.z1 - 0.3], [floor.x1 - 0.9, floor.y, floor.z1 - 0.3]]
  return [...reach, ...strands, ...corners, ...labels, ...chips]
}

/** Where a plane's date rides: just above the front of its top edge. */
export const labelAnchor = ({x, y1, z1}: TimePlane): Vec3 => [x, y1, z1 - 0.2]

export function project(matrix: ArrayLike<number>, [x, y, z]: Vec3) {
  const row = (i: number) => matrix[i]! * x + matrix[4 + i]! * y + matrix[8 + i]! * z + matrix[12 + i]!
  const w = row(3)
  return {u: (row(0) / w + 1) / 2, v: (1 - row(1) / w) / 2, w}
}

// A node's radius on screen, for a node at clip depth w in a view `height` pixels tall.
export const screenRadius = (r: number, w: number, focal: number, height: number) =>
  Math.max(MIN_RADIUS, r * focal * height / 2 / w)

// Packets leave each strand's start every SPACING seconds and reach today TRAVEL seconds
// later. Every fourth carries a chip with the stream's next feed item.
export const TRAVEL = 8
const CYCLE = TRAVEL * 1.25
const SPACING = CYCLE / 4

/** How far along its strand each packet is at `clock`, 0 at the start and 1 at today. */
export function packetsAt(clock: number, offset: number): number[] {
  const w = (clock + offset) / SPACING
  const at: number[] = []
  for (let m = Math.floor(w); (w - m) * SPACING < TRAVEL; m--) at.push((w - m) * SPACING / TRAVEL)
  return at
}

/** The chip's ride at `clock`: how far along it is and which feed item it shows, or none between rides. */
export function chipAt(clock: number, offset: number, items: number): {at: number; item: number} | undefined {
  const k = Math.floor((clock + offset) / CYCLE)
  const into = clock + offset - k * CYCLE
  if (into >= TRAVEL || items === 0) return
  return {at: into / TRAVEL, item: ((k % items) + items) % items}
}

/** The three chips leave a third of a cycle apart, so they never ride together. */
export const chipOffset = (index: number) => CYCLE * (0.5 + index / 3)
/** Other strands start their packets at their own moment. */
export const strandOffset = (index: number) => SPACING * ((index * 0.381) % 1)

/** Intersect the finite sightline with the three extents of each solid plate. */
export function plateCovers(eye: Vec3, point: Vec3, planes: readonly TimePlane[]): boolean {
  let near = 0, far = 1
  const crosses = (axis: number, lo: number, hi: number) => {
    const origin = eye[axis]!, distance = point[axis]! - origin
    if (distance === 0) return origin >= lo && origin <= hi
    const a = (lo - origin) / distance, b = (hi - origin) / distance
    near = Math.max(near, Math.min(a, b))
    far = Math.min(far, Math.max(a, b))
    return near < far
  }
  return planes.some(p => {
    near = 0
    far = 1
    return crosses(0, p.x - p.half, p.x + p.half) && crosses(1, p.y0, p.y1) && crosses(2, p.z0, p.z1)
  })
}

/** The narrowest gap on screen, in pixels, between two strands of the ribbon, measured halfway along them. */
export function ribbonPitch(matrix: ArrayLike<number>, nodes: readonly LiveNode[], width: number, height: number): number {
  const strands = nodes.flatMap(({path}) => {
    if (path.length < 2) return []
    const start = project(matrix, path[0]!), end = project(matrix, path.at(-1)!)
    const middle = project(matrix, lerp3(path[0]!, path.at(-1)!, 0.5))
    return [{x: middle.u * width, y: middle.v * height, dx: (end.u - start.u) * width, dy: (end.v - start.v) * height}]
  })
  let pitch = Infinity
  strands.forEach((strand, i) => {
    const length = Math.max(1e-9, Math.hypot(strand.dx, strand.dy))
    for (const other of strands.slice(i + 1)) {
      pitch = Math.min(pitch, Math.abs((other.x - strand.x) * strand.dy - (other.y - strand.y) * strand.dx) / length)
    }
  })
  return pitch
}

// Nodes have six pixels of touch tolerance. A strand is selectable at its nearest visible point.
export function nodeAt(
  camera: {matrix: ArrayLike<number>; focal: number; eye: Vec3}, nodes: readonly LiveNode[], planes: readonly TimePlane[],
  u: number, v: number, width: number, height: number,
): LiveNode | undefined {
  const {matrix, focal, eye} = camera
  const px = u * width, py = v * height
  let hit: LiveNode | undefined
  let nearest = Infinity
  for (const node of nodes) {
    if (node.presence < 0.5) continue
    const point: Vec3 = [node.x, node.y, node.z]
    const at = project(matrix, point)
    if (at.w <= 0) continue
    const distance = Math.hypot(at.u * width - px, at.v * height - py)
    if (distance <= screenRadius(node.r, at.w, focal, height) + 6 && distance < nearest && !plateCovers(eye, point, planes)) {
      hit = node
      nearest = distance
    }
  }
  if (hit) return hit
  let line: LiveNode | undefined
  nearest = LINE_REACH
  for (const node of nodes) {
    if (node.spec.kind !== "series" || node.path.length < 2 || node.presence < 0.5) continue
    const start = node.path[0]!, end = node.path.at(-1)!
    const a = project(matrix, start), b = project(matrix, end)
    if (a.w <= 0 || b.w <= 0) continue
    const dx = (b.u - a.u) * width, dy = (b.v - a.v) * height
    const x = px - a.u * width, y = py - a.v * height
    const t = Math.max(0, Math.min(1, (x * dx + y * dy) / Math.max(1e-9, dx * dx + dy * dy)))
    const distance = Math.hypot(x - dx * t, y - dy * t)
    if (distance > nearest) continue
    // The screen-space fraction is linear in pixels, not in world-space depth.
    const along = t * a.w / ((1 - t) * b.w + t * a.w)
    if (!plateCovers(eye, lerp3(start, end, along), planes)) {
      line = node
      nearest = distance
    }
  }
  return line
}
