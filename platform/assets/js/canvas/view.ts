/**
 * Where the canvas stands in its frame (hooks/canvas.ts): the picture moved by
 * x and y and scaled by k, about its top left corner. Every function here is
 * pure, so the hook only reads the pointer and writes the transform.
 */

export type View = {x: number; y: number; k: number}
export type Size = {w: number; h: number}
export type Box = {x: number; y: number; w: number; h: number}
export type Detail = "far" | "mid" | "near"

export const MIN_SCALE = 0.35
export const MAX_SCALE = 2
/** Below this the cards are dots; at it and above, titles; from NEAR, everything. */
export const MID = 0.55
export const NEAR = 0.95
/** Room kept at the top of the frame for the lane names. */
export const HEAD = 52
/** How much of the picture always stays in the frame, so it is never lost. */
const KEEP = 96

export const clampScale = (k: number) => Math.min(MAX_SCALE, Math.max(MIN_SCALE, k))

export function detail(k: number): Detail {
  if (k < MID) return "far"
  return k < NEAR ? "mid" : "near"
}

/** The least scale of a level, so names sized for it never crowd at any scale in it. */
export function least(level: Detail) {
  return level === "far" ? MIN_SCALE : level === "mid" ? MID : NEAR
}

/** The view moved back until some of the picture stays in the frame. */
export function clampView(v: View, world: Size, port: Size): View {
  const keepX = Math.min(KEEP, port.w / 2)
  const keepY = Math.min(KEEP, port.h / 2)
  const x = Math.min(port.w - keepX, Math.max(keepX - world.w * v.k, v.x))
  const y = Math.min(port.h - keepY, Math.max(keepY - world.h * v.k, v.y))
  return {x, y, k: v.k}
}

/** The whole picture in the frame, never larger than life, centred under the names. */
export function fit(world: Size, port: Size): View {
  const k = clampScale(Math.min((port.w - 32) / world.w, (port.h - HEAD - 16) / world.h, 1))
  return {
    x: (port.w - world.w * k) / 2,
    y: HEAD + Math.max(0, (port.h - HEAD - world.h * k) / 2),
    k,
  }
}

/**
 * As wide as the frame allows, but no farther than titles still read and no
 * nearer than life size; wider than the frame, it starts at the frame's left.
 */
function across(world: Size, port: Size, most = 1) {
  const k = clampScale(Math.min(most, Math.max(MID, (port.w - 32) / world.w)))
  return {k, x: world.w * k < port.w ? (port.w - world.w * k) / 2 : 16}
}

/** The first view: every lane across the frame where titles still read, the top of the picture first. */
export function first(world: Size, port: Size): View {
  const {k, x} = across(world, port)
  return {x, y: HEAD - 64 * k, k}
}

/**
 * The view after lanes came or went: every lane across the frame where titles
 * still read, never nearer than it was, the same moment of time still at the top.
 */
export function widen(v: View, world: Size, port: Size): View {
  const {k, x} = across(world, port, v.k)
  return {x, y: HEAD - ((HEAD - v.y) / v.k) * k, k}
}

/** The view scaled by `factor` about the frame point (px, py), which stays put. */
export function zoomAt(v: View, factor: number, px: number, py: number): View {
  const k = clampScale(v.k * factor)
  const wx = (px - v.x) / v.k
  const wy = (py - v.y) / v.k
  return {x: px - wx * k, y: py - wy * k, k}
}

/** The view at scale `k` with the picture point (cx, cy) in the middle of the frame. */
export function centreOn(port: Size, cx: number, cy: number, k: number): View {
  const s = clampScale(k)
  return {x: port.w / 2 - cx * s, y: (port.h + HEAD) / 2 - cy * s, k: s}
}

/** The view moved the least that brings `box` (in picture units) wholly into the frame. */
export function reveal(v: View, port: Size, box: Box, pad = 24): View {
  const left = box.x * v.k + v.x
  const top = box.y * v.k + v.y
  const right = left + box.w * v.k
  const bottom = top + box.h * v.k
  let {x, y} = v
  if (left < pad) x += pad - left
  else if (right > port.w - pad) x -= Math.min(right - (port.w - pad), left - pad)
  if (top < HEAD + pad) y += HEAD + pad - top
  else if (bottom > port.h - pad) y -= Math.min(bottom - (port.h - pad), top - HEAD - pad)
  return {x, y, k: v.k}
}

/** The step between two views at `t` in 0..1, eased out. */
export function between(a: View, b: View, t: number): View {
  const e = 1 - Math.pow(1 - t, 3)
  return {x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e, k: a.k + (b.k - a.k) * e}
}
