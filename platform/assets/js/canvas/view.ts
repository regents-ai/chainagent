/**
 * Where the canvas stands in its frame (hooks/canvas.ts): the picture moved by
 * x and y and scaled by k, about its top left corner. Every function here is
 * pure, so the hook only reads the pointer and writes the transform.
 */

export type View = {x: number; y: number; k: number}
export type Size = {w: number; h: number}
export type Box = {x: number; y: number; w: number; h: number}
/** The frame's edges the controls and the Layers panel take, in frame pixels. */
export type Room = {top: number; right: number; bottom: number; left: number}
export type Detail = "far" | "mid" | "near"

export const MIN_SCALE = 0.15
export const MAX_SCALE = 2
/** Below this the cards are blocks; at it and above, titles; from NEAR, everything. */
export const MID = 0.55
export const NEAR = 0.95
/** Room kept at the top of the frame for the lane names. */
export const HEAD = 52
/** Room Fit leaves around the picture, inside what the controls leave. */
export const MARGIN = 24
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

/**
 * `box` (in picture units) whole in the part of the frame `room` leaves, with a
 * margin round it, never larger than life. Too big to fit even at the farthest
 * scale, it starts at that part's top left.
 */
export function fit(box: Box, port: Size, room: Room): View {
  const left = room.left + MARGIN
  const top = room.top + MARGIN
  const w = Math.max(1, port.w - room.left - room.right - 2 * MARGIN)
  const h = Math.max(1, port.h - room.top - room.bottom - 2 * MARGIN)
  const k = clampScale(Math.min(w / Math.max(box.w, 1), h / Math.max(box.h, 1), 1))
  const spareW = w - box.w * k
  const spareH = h - box.h * k
  return {
    x: left + Math.max(0, spareW / 2) - box.x * k,
    y: top + Math.max(0, spareH / 2) - box.y * k,
    k,
  }
}

/** The view scaled by `factor` about the frame point (px, py), which stays put. */
export function zoomAt(v: View, factor: number, px: number, py: number): View {
  const k = clampScale(v.k * factor)
  const wx = (px - v.x) / v.k
  const wy = (py - v.y) / v.k
  return {x: px - wx * k, y: py - wy * k, k}
}

/** The view at scale `k` with the picture point (cx, cy) in the middle of what `room` leaves. */
export function centreOn(port: Size, room: Room, cx: number, cy: number, k: number): View {
  const s = clampScale(k)
  const mx = (room.left + port.w - room.right) / 2
  const my = (room.top + port.h - room.bottom) / 2
  return {x: mx - cx * s, y: my - cy * s, k: s}
}

/** The view moved the least that brings `box` (in picture units) wholly into what `room` leaves. */
export function reveal(v: View, port: Size, room: Room, box: Box, pad = 24): View {
  const [minX, maxX] = [room.left + pad, port.w - room.right - pad]
  const [minY, maxY] = [room.top + pad, port.h - room.bottom - pad]
  const left = box.x * v.k + v.x
  const top = box.y * v.k + v.y
  const right = left + box.w * v.k
  const bottom = top + box.h * v.k
  let {x, y} = v
  if (left < minX) x += minX - left
  else if (right > maxX) x -= Math.min(right - maxX, left - minX)
  if (top < minY) y += minY - top
  else if (bottom > maxY) y -= Math.min(bottom - maxY, top - minY)
  return {x, y, k: v.k}
}

/** The step between two views at `t` in 0..1, eased out. */
export function between(a: View, b: View, t: number): View {
  const e = 1 - Math.pow(1 - t, 3)
  return {x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e, k: a.k + (b.k - a.k) * e}
}
