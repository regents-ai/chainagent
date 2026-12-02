// The homepage network as the server encodes it into `data-scene`, the live state the
// director animates and the renderer draws, and the geometry both share.

export type Vec3 = [number, number, number]

export type Ink = "ground" | "lift" | "ring" | "link" | "ghost" | "lit" | "fact" | "signal" | "event" | "hype" | "risk"
export type Inks = Record<Ink, Vec3>

export type Look = {name: string; yaw: number; pitch: number; distance: number; sway: number; curve: number; tempo: number}
/** The axis triad: where it starts, where each line ends, and the time steps along x. */
export type Axis = {origin: Vec3; x: Vec3; y: Vec3; z: Vec3; ticks: Vec3[]}
export type SceneChain = {id: string; title: string; lane: number; impact: number | null}

export type SceneNode = {
  id: string
  p: Vec3
  r: number
  kind: "chain" | "lake" | "ghost"
  lane: number | null
  index: number | null
  tag: string | null
  title: string | null
  polarity: string | null
  effect: 1 | -1 | null
  subtracted: boolean | null
  powered: boolean | null
  terminal: boolean
  ink: Ink
}

export type SceneLink = {
  a: string
  b: string
  kind: "rail" | "merge" | "feed" | "mesh" | "ghost"
  lane: number | null
  ink: Ink
  powered: boolean
  strength: number
}

export type Scene = {look: Look; axis: Axis; chains: SceneChain[]; nodes: SceneNode[]; links: SceneLink[]}

export type LiveNode = {
  spec: SceneNode
  x: number; y: number; z: number; r: number
  presence: number; charge: number; focus: number; flash: number
}
export type LiveLink = {spec: SceneLink; from: LiveNode; to: LiveNode; head: number; heat: number}
export type LiveCamera = {yaw: number; pitch: number; sway: number}

// What the renderer reads each frame. The director owns it.
export type Live = {
  readonly scene: Scene
  readonly nodes: readonly LiveNode[]
  readonly links: readonly LiveLink[]
  readonly camera: LiveCamera
  seek(seconds: number): void
}

// Reduced motion shows the loop at one composed instant.
export const STILL_TIME = 5.4
export const nextTime = (time: number, elapsed: number, calm: boolean) =>
  calm ? STILL_TIME : time + Math.min(Math.max(0, elapsed), 0.08)

// The smallest a ring may look on screen, in pixels, however far it is.
export const MIN_RADIUS = 3

export const outputSign = (node: SceneNode) => node.subtracted ? -1 : node.effect ?? 1

// Links leave and arrive level with the time axis: a sigmoid cubic between two nodes.
export function bezier(a: Vec3, b: Vec3, curve: number, t: number): Vec3 {
  const reach = (b[0] - a[0]) * curve
  const s = 1 - t
  const k0 = s * s * s, k1 = 3 * s * s * t, k2 = 3 * s * t * t, k3 = t * t * t
  return [
    k0 * a[0] + k1 * (a[0] + reach) + k2 * (b[0] - reach) + k3 * b[0],
    (k0 + k1) * a[1] + (k2 + k3) * b[1],
    (k0 + k1) * a[2] + (k2 + k3) * b[2],
  ]
}

export function project(matrix: ArrayLike<number>, [x, y, z]: Vec3) {
  const row = (i: number) => matrix[i]! * x + matrix[4 + i]! * y + matrix[8 + i]! * z + matrix[12 + i]!
  const w = row(3)
  return {u: (row(0) / w + 1) / 2, v: (1 - row(1) / w) / 2, w}
}

// A ring's radius on screen, for a node at clip depth w in a view `height` pixels tall.
export const screenRadius = (r: number, w: number, focal: number, height: number) =>
  Math.max(MIN_RADIUS, r * focal * height / 2 / w)

// The chain node under a point (u, v in 0..1 of a width × height view): the nearest whose
// ring, plus six pixels, holds it.
export function nodeAt(
  matrix: ArrayLike<number>, focal: number, nodes: readonly LiveNode[], u: number, v: number, width: number, height: number,
): LiveNode | undefined {
  let best: LiveNode | undefined
  let nearest = Infinity
  for (const node of nodes) {
    if (node.spec.kind !== "chain" || node.presence < 0.5) continue
    const at = project(matrix, [node.x, node.y, node.z])
    if (at.w <= 0) continue
    const distance = Math.hypot((at.u - u) * width, (at.v - v) * height)
    if (distance <= screenRadius(node.r, at.w, focal, height) + 6 && distance < nearest) {
      best = node
      nearest = distance
    }
  }
  return best
}
