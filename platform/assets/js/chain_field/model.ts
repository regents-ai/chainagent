export type Vec3 = [number, number, number]
export type Theme = "light" | "dark"
export type FieldNode = {id: string; title: string; tag: string; subtracted: boolean}
export type FieldState = {nodes: readonly FieldNode[]; publicCount: number; perspective: string}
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
export function intakePoint(center: Vec3, strand: number, t: number): Vec3 {
  const a = 1 - t
  const spread = (strand - 2) * 0.13
  return [
    center[0] - a * a * a * (5.9 + spread) - 3 * a * a * t * (2.9 - spread) - 3 * a * t * t * 0.28,
    center[1] - a * a * a * (1.8 + spread) - 3 * a * a * t * (2.1 + spread) - 3 * a * t * t * 1.2,
    center[2] + a * a * a * (3.75 + spread * 2.5) + 3 * a * a * t * (0.85 + spread) + 3 * a * t * t * 0.65,
  ]
}

export function frontierIndices(count: number): number[] {
  const first = Math.max(0, count - 3)
  return Array.from({length: count - first}, (_, i) => first + i)
}

export const outputSign = (node: FieldNode): 1 | -1 =>
  node.subtracted || node.tag.toLowerCase() === "risk" ? -1 : 1

/** An upstream change appears at the oldest visible frontier outlet. */
export const burstOrigin = (index: number, count: number) => Math.max(index, count - 3)

export const STILL_TIME = 2.35
export const nextTime = (time: number, elapsed: number, calm: boolean) =>
  calm ? STILL_TIME : time + Math.min(Math.max(0, elapsed), 0.08)

const colours = {
  dark: {
    ground: [0.027, 0.039, 0.031], plus: [0.44, 1.0, 0.62], minus: [1, 0.25, 0.31],
    signal: [0.16, 0.83, 0.9], hype: [1, 0.68, 0.23], event: [0.74, 0.85, 0.94],
  },
  light: {
    ground: [0.965, 0.957, 0.918], plus: [0.015, 0.48, 0.27], minus: [0.81, 0.09, 0.21],
    signal: [0.02, 0.42, 0.49], hype: [0.68, 0.36, 0.045], event: [0.26, 0.37, 0.44],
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

export function nodeAtRay(origin: Vec3, direction: Vec3, nodes: readonly FieldNode[]): FieldNode | null {
  let nearest = Infinity
  let hit: FieldNode | null = null
  nodes.forEach((node, index) => {
    const center = chainPosition(index, nodes.length)
    const scale = nodeScale(index, nodes.length)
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
  return hit
}
