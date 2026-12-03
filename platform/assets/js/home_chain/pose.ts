// What the picture shows at this moment: every part of the scene as a plain number the
// motion eases toward the server's latest scene and the renderer reads each frame.

import type {Ink, Scene, Side} from "./scene"

/** A block where it is now (`x`, `y`, `size`, `glow`) and where the scene puts it (`t…`). */
export type BlockPose = {
  id: string; chain: string; ink: Side
  x: number; y: number; size: number; glow: number
  /** 0..1 swell under the pointer or keyboard focus. */
  swell: number
  /** A sideways give, in box units, while a neighbour swells or changes size. */
  give: number
  tx: number; ty: number; tsize: number; tglow: number
  /** Milliseconds this block waits behind the one that changed. */
  wait: number
  /** Still drawn while it lifts out after the server removed it. */
  leaving: boolean
}

/** A beam's light: `front` runs 0..1 toward the orb, the new colour behind it, the old ahead. */
export type BeamPose = {id: string; s0: number; d0: number; s1: number; d1: number; front: number; wait: number}
export type OrbPose = {level: number; s: number; d: number; l: number}
/** The lit stretch of a pipe, from `tail` to `head`, 0 at the orb and 1 at the Autotake. */
export type TakePose = {id: string; tail: number; head: number}
export type CurrentPose = {id: string; on: number}
export type RowPose = {id: string; y: number; ty: number; wait: number}

export type Poses = {
  blocks: Map<string, BlockPose>
  beams: Map<string, BeamPose>
  orb: OrbPose
  takes: Map<string, TakePose>
  currents: Map<string, CurrentPose>
  rows: Map<string, RowPose>
}

export const weights = (ink: Side | "dark" | Exclude<Ink, "ground" | "lift">) => ({
  s: ink === "supports" ? 1 : 0,
  d: ink === "disputes" ? 1 : 0,
  l: ink === "lit" ? 1 : 0,
})

export function blockPose(block: Scene["blocks"][number]): BlockPose {
  const glow = block.on ? 1 : 0
  return {
    id: block.id, chain: block.chain, ink: block.ink,
    x: block.x, y: block.y, size: block.size, glow, swell: 0, give: 0,
    tx: block.x, ty: block.y, tsize: block.size, tglow: glow, wait: 0, leaving: false,
  }
}

export function beamPose(beam: Scene["beams"][number]): BeamPose {
  const {s, d} = weights(beam.ink)
  return {id: beam.id, s0: s, d0: d, s1: s, d1: d, front: 1, wait: 0}
}

export const takePose = (take: Scene["autotakes"][number]): TakePose => ({id: take.id, tail: 0, head: take.running ? 1 : 0})

/** The scene at rest, as the still draws it: the first frame matches the page. */
export function posesOf(scene: Scene): Poses {
  const {s, d, l} = weights(scene.orb.ink)
  return {
    blocks: new Map(scene.blocks.map(block => [block.id, blockPose(block)])),
    beams: new Map(scene.beams.map(beam => [beam.id, beamPose(beam)])),
    orb: {level: scene.orb.conviction / 100, s, d, l},
    takes: new Map(scene.autotakes.map(take => [take.id, takePose(take)])),
    currents: new Map(scene.currents.map(current => [current.id, {id: current.id, on: current.on ? 1 : 0}])),
    rows: new Map(scene.rows.map(row => [row.id, {id: row.id, y: row.y, ty: row.y, wait: 0}])),
  }
}
