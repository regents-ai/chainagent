export type Vec3 = [number, number, number]
export type Theme = "light" | "dark"
export type Sign = 1 | -1
export type FieldNode = {
  id: string; title: string; tag: string; subtracted: boolean; lane: number
  polarity: "bullish" | "bearish" | "noise" | "risk_cap"; effect: Sign
}
export type FeedingChain = {id: string; title: string; lane: number; nodes: readonly FieldNode[]; impact: number}
export type FieldState = {selectedChain: number; nodes: readonly FieldNode[]; feedingChains: readonly FeedingChain[]; terminalEffect: Sign; publicCount: number; perspective: string}
export type FieldCamera = {yaw: number; pitch: number; distance: number}

export function framing(perspective: string): FieldCamera {
  if (perspective === "beta") return {yaw: -0.03, pitch: 0.43, distance: 10.68}
  if (perspective === "alpha") return {yaw: 0.2, pitch: 0.48, distance: 10.3}
  return {yaw: 0.10, pitch: 0.32, distance: 10.55}
}

/** The active chain climbs diagonally away from its intake; two smaller spines recede behind it. */
export function chainPosition(index: number, count: number, lane = 0): Vec3 {
  const t = count > 1 ? index / (count - 1) : 0.5
  return [
    -4.55 + 9 * t - lane * 1.7,
    -0.28 + 1.4 * t + 0.3 * Math.sin(3 * t) - lane * 0.52,
    1.05 - 2 * t - lane * 4.3,
  ]
}

export function nodeScale(index: number, count: number, lane = 0) {
  const fit = Math.min(1, 5.6 / Math.max(1, count))
  return fit * (index === count - 1 ? 1.12 : 0.88) / (1 + lane * 0.25)
}

/** Cubic intake manifolds enter from below in front of the chain and terminate at each node. */
export function intakePoint(center: Vec3, strand: number, t: number, lane = 0): Vec3 {
  const a = 1 - t
  const spread = (strand - 2) * 0.13
  const reach = center[0] + 12 + lane * 5.5 + spread
  return [
    center[0] - a * a * a * reach - 3 * a * a * t * (0.44 * reach - spread) - 3 * a * t * t * 0.28,
    center[1] - a * a * a * (1.8 / (1 + lane) + spread) - 3 * a * a * t * (2.1 + spread) - 3 * a * t * t * 1.2,
    center[2] + a * a * a * (3.75 / (1 + lane) + spread * 2.5) + 3 * a * a * t * (0.85 + spread) + 3 * a * t * t * 0.65,
  ]
}

/** Two fans arc outboard at different heights before folding into the same terminal. */
export function convergencePoint(source: Vec3, terminal: Vec3, lane: number, strand: number, t: number): Vec3 {
  const a = 1 - t
  const fan = strand * 0.23
  const lift = 0.75 + 0.32 * lane
  const cubic = (start: number, bend1: number, bend2: number, end: number) =>
    a ** 3 * start + 3 * a * a * t * bend1 + 3 * a * t * t * bend2 + t ** 3 * end
  return [
    cubic(source[0], source[0] + 1.4 + fan, terminal[0] + lane * 0.95 + fan, terminal[0]),
    cubic(source[1], source[1] + lift + fan, terminal[1] + lift, terminal[1]),
    cubic(source[2], source[2] + 0.8, terminal[2] - 1.1 + fan, terminal[2]),
  ]
}

export function frontierIndices(count: number): number[] {
  const first = Math.max(0, count - 3)
  return Array.from({length: count - first}, (_, i) => first + i)
}

export const outputSign = (node: FieldNode): 1 | -1 =>
  node.subtracted ? -1 : node.effect

/** An upstream change appears at the oldest visible frontier outlet. */
export const burstOrigin = (index: number, count: number) => Math.max(index, count - 3)

export const STILL_TIME = 2.35
export const nextTime = (time: number, elapsed: number, calm: boolean) =>
  calm ? STILL_TIME : time + Math.min(Math.max(0, elapsed), 0.08)

// Graphite Teal page, positive, negative, accent, caution and secondary text in sRGB.
const colours = {
  dark: {
    ground: [0.0275, 0.0392, 0.0471],
    plus: [0.4039, 0.8549, 0.4941],
    minus: [0.9373, 0.6431, 0.6314],
    signal: [0.4706, 0.8157, 0.8510],
    hype: [0.9373, 0.7176, 0.4353],
    event: [0.7294, 0.7451, 0.7569],
  },
  light: {
    ground: [0.9882, 0.9961, 0.9961],
    plus: [0.1216, 0.4157, 0.1922],
    minus: [0.6627, 0.1255, 0.1804],
    signal: [0.1373, 0.4000, 0.4275],
    hype: [0.4863, 0.3294, 0.1098],
    event: [0.3294, 0.3412, 0.3490],
  },
} satisfies Record<Theme, Record<string, Vec3>>

export const palette = (theme: Theme) => colours[theme]

export function project(matrix: ArrayLike<number>, [x, y, z]: Vec3) {
  const row = (i: number) => matrix[i]! * x + matrix[4 + i]! * y + matrix[8 + i]! * z + matrix[12 + i]!
  const w = row(3)
  return {u: (row(0) / w + 1) / 2, v: (1 - row(1) / w) / 2, w}
}

// Cross section of the machined, chamfered housing. The ray and the mesh share these dimensions.
export const WIDTH = 0.75
export const DEPTH = 0.59
export const HEIGHT = 0.89
export const CHAMFER = 0.19

const faces: [Vec3, number][] = [
  [[1, 0, 0], WIDTH], [[-1, 0, 0], WIDTH], [[0, 0, 1], DEPTH], [[0, 0, -1], DEPTH],
  [[0, 1, 0], HEIGHT], [[0, -1, 0], HEIGHT],
  ...[-1, 1].flatMap(x => [-1, 1].map(z => [[x, 0, z], WIDTH + DEPTH - CHAMFER] as [Vec3, number])),
]

export function nodeAtRay(origin: Vec3, direction: Vec3, nodes: readonly FieldNode[], feedingChains: readonly FeedingChain[] = []): FieldNode | null {
  let nearest = Infinity
  let hit: FieldNode | null = null
  const lanes = [nodes, ...feedingChains.map(chain => chain.nodes)]
  for (const laneNodes of lanes) {
    laneNodes.forEach((node, index) => {
      const center = chainPosition(index, laneNodes.length, node.lane)
      const scale = nodeScale(index, laneNodes.length, node.lane)
      let enter = 0
      let leave = Infinity
      for (const [[x, y, z], bound] of faces) {
        const room = bound * scale - x * (origin[0] - center[0]) - y * (origin[1] - center[1]) - z * (origin[2] - center[2])
        const along = x * direction[0] + y * direction[1] + z * direction[2]
        if (Math.abs(along) < 1e-8) {
          if (room < 0) return
        } else if (along < 0) enter = Math.max(enter, room / along)
        else leave = Math.min(leave, room / along)
        if (leave < enter) return
      }
      if (enter < nearest) {
        hit = node
        nearest = enter
      }
    })
  }
  return hit
}
