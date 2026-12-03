// The Chain as the server lays it out into `data-scene` (`ChainagentWeb.HomeChain`), in
// the units of the picture's 760 × 320 box with y growing downward, and the camera that
// shows that box on the canvas.

export type Vec2 = [number, number]
export type Vec3 = [number, number, number]

export type Ink = "ground" | "lift" | "lit" | "supports" | "disputes"
export type Inks = Record<Ink, Vec3>
export type Side = "supports" | "disputes"

export type Block = {
  id: string; chain: string; lane: number; x: number; y: number; size: number; cell: number
  ink: Side; on: boolean; title: string; date: string; dated: boolean; side: string
}
/** One stretch of a row's beam, named for the block it leaves. */
export type Beam = {id: string; lane: number; from: Vec2; to: Vec2; ink: Side | "dark"}
export type Orb = {x: number; y: number; r: number; conviction: number; ink: Side | "lit"}
export type Autotake = {id: string; name: string; running: boolean; x: number; y: number; r: number; pipe: [Vec2, Vec2]}
export type Current = {
  id: string; chain: string; lane: number; title: string; x: number; y: number; r: number; cell: number
  path: Vec2[]; on: boolean; ink: Side; side: string; latest: string
}

export type Scene = {blocks: Block[]; beams: Beam[]; orb: Orb; autotakes: Autotake[]; currents: Current[]; lip: Vec2}

export const BOX: Vec2 = [760, 320]
/** Box units in one world unit. */
const UNIT = 100

/** A point of the box on the picture's wall, the plane z = 0 the canvas frames. */
export const world = ([x, y]: Vec2): Vec2 => [(x - BOX[0] / 2) / UNIT, (BOX[1] / 2 - y) / UNIT]
export const worldLength = (length: number) => length / UNIT

/** The eye's distance from the wall. Far enough that the glass reads near front-on. */
const EYE = 8
/** Where the eye rests, up and to the right, so each block shows a little of its top and side. */
export const REST_TILT: Vec2 = [0.55, 0.8]
/** How far the pointer may move the eye from its rest, in world units. */
export const TILT_REACH: Vec2 = [0.5, 0.35]

export type View = {viewProjection: Float32Array; eye: Vec3; pixelsPerUnit: number}

/**
 * An off-axis camera whose window on the wall is the box fitted into the canvas, as the
 * page fits the labels over it: whatever lies on the wall stays under its label however
 * the eye moves, and only what stands off the wall turns.
 */
export function viewOf(width: number, height: number, tilt: Vec2): View {
  const aspect = width / Math.max(1, height)
  const boxAspect = BOX[0] / BOX[1]
  const w = aspect > boxAspect ? (BOX[1] / UNIT) * aspect : BOX[0] / UNIT
  const h = w / aspect
  const [ex, ey] = tilt
  const near = 0.5
  const far = 40
  const scale = near / EYE
  const left = (-w / 2 - ex) * scale
  const right = (w / 2 - ex) * scale
  const bottom = (-h / 2 - ey) * scale
  const top = (h / 2 - ey) * scale
  const c0 = [(2 * near) / (right - left), 0, 0, 0]
  const c1 = [0, (2 * near) / (top - bottom), 0, 0]
  const c2 = [(right + left) / (right - left), (top + bottom) / (top - bottom), far / (near - far), -1]
  const c3 = [0, 0, (near * far) / (near - far), 0]
  // The view only moves the eye, so the product keeps the projection's first three
  // columns and carries the eye's offset into the fourth.
  const translated = c3.map((value, i) => value - ex * c0[i]! - ey * c1[i]! - EYE * c2[i]!)
  return {
    viewProjection: new Float32Array([...c0, ...c1, ...c2, ...translated]),
    eye: [ex, ey, EYE],
    pixelsPerUnit: width / w,
  }
}

/** A point on the wall in 0..1 of the canvas, for the labels that ride the picture. */
export const boxShare = ([x, y]: Vec2, width: number, height: number): Vec2 => {
  const fit = Math.min(width / BOX[0], height / BOX[1])
  return [(width / 2 + (x - BOX[0] / 2) * fit) / width, (height / 2 + (y - BOX[1] / 2) * fit) / height]
}
