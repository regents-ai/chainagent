// Where the canvas stands in its frame (assets/js/canvas/view.ts): zooming keeps the
// point under the pointer still, the picture never leaves the frame, Fit brings
// everything on into the room the controls and the Layers panel leave, and a card
// the keyboard reaches is brought into that room.
import {describe, expect, it} from "vitest"
import {
  MARGIN, MAX_SCALE, MIN_SCALE, between, centreOn, clampView, detail, fit, reveal, zoomAt,
} from "../js/canvas/view"

const port = {w: 800, h: 600}
const world = {w: 1600, h: 2400}
const room = {top: 52, right: 280, bottom: 64, left: 0}

const onScreen = (box: {x: number; y: number; w: number; h: number}, v: {x: number; y: number; k: number}) => ({
  left: box.x * v.k + v.x,
  top: box.y * v.k + v.y,
  right: (box.x + box.w) * v.k + v.x,
  bottom: (box.y + box.h) * v.k + v.y,
})

describe("zoomAt", () => {
  it("keeps the picture point under the pointer where it was", () => {
    const view = {x: -120, y: 40, k: 0.8}
    const [px, py] = [310, 220]
    const before = {x: (px - view.x) / view.k, y: (py - view.y) / view.k}
    const next = zoomAt(view, 1.25, px, py)
    expect(next.k).toBeCloseTo(1)
    expect(before.x * next.k + next.x).toBeCloseTo(px)
    expect(before.y * next.k + next.y).toBeCloseTo(py)
  })

  it("stops at the nearest and farthest scales", () => {
    expect(zoomAt({x: 0, y: 0, k: 1.9}, 4, 0, 0).k).toBe(MAX_SCALE)
    expect(zoomAt({x: 0, y: 0, k: 0.4}, 0.1, 0, 0).k).toBe(MIN_SCALE)
  })
})

describe("clampView", () => {
  it("keeps some of the picture in the frame however far it is dragged", () => {
    for (const view of [{x: 5000, y: 5000, k: 1}, {x: -5000, y: -5000, k: 1}]) {
      const kept = clampView(view, world, port)
      expect(kept.x).toBeLessThan(port.w)
      expect(kept.x + world.w * kept.k).toBeGreaterThan(0)
      expect(kept.y).toBeLessThan(port.h)
      expect(kept.y + world.h * kept.k).toBeGreaterThan(0)
    }
  })

  it("leaves a view already in the frame alone", () => {
    const view = {x: -100, y: -200, k: 1}
    expect(clampView(view, world, port)).toEqual(view)
  })
})

describe("fit", () => {
  it("brings everything on into the room the controls and the panel leave, with a margin", () => {
    const box = {x: 128, y: 64, w: 1400, h: 900}
    const seen = onScreen(box, fit(box, port, room))
    expect(seen.left).toBeGreaterThanOrEqual(room.left + MARGIN - 0.01)
    expect(seen.top).toBeGreaterThanOrEqual(room.top + MARGIN - 0.01)
    expect(seen.right).toBeLessThanOrEqual(port.w - room.right - MARGIN + 0.01)
    expect(seen.bottom).toBeLessThanOrEqual(port.h - room.bottom - MARGIN + 0.01)
  })

  it("is never larger than life, and centres what is small", () => {
    const box = {x: 0, y: 0, w: 200, h: 100}
    const view = fit(box, port, room)
    expect(view.k).toBe(1)
    const seen = onScreen(box, view)
    expect((seen.left + seen.right) / 2).toBeCloseTo((port.w - room.right) / 2)
  })

  it("starts at the room's top left what is too big even at the farthest scale", () => {
    const box = {x: 100, y: 100, w: 40_000, h: 40_000}
    const view = fit(box, port, room)
    expect(view.k).toBe(MIN_SCALE)
    const seen = onScreen(box, view)
    expect(seen.left).toBeCloseTo(MARGIN)
    expect(seen.top).toBeCloseTo(room.top + MARGIN)
  })
})

describe("reveal", () => {
  it("moves a card out of sight the least that shows it whole beside the panel", () => {
    const view = {x: 0, y: 0, k: 1}
    const card = {x: 900, y: 700, w: 240, h: 96}
    const seen = onScreen(card, reveal(view, port, room, card))
    expect(seen.left).toBeGreaterThanOrEqual(room.left)
    expect(seen.right).toBeLessThanOrEqual(port.w - room.right)
    expect(seen.top).toBeGreaterThanOrEqual(room.top)
    expect(seen.bottom).toBeLessThanOrEqual(port.h - room.bottom)
  })

  it("leaves a card already in sight where it is", () => {
    const view = {x: 0, y: 0, k: 1}
    expect(reveal(view, port, room, {x: 100, y: 200, w: 240, h: 96})).toEqual(view)
  })
})

describe("detail", () => {
  it("shows blocks far off, titles between, everything near", () => {
    expect(detail(MIN_SCALE)).toBe("far")
    expect(detail(0.7)).toBe("mid")
    expect(detail(1)).toBe("near")
  })
})

it("centres a picture point in the room the controls leave", () => {
  const view = centreOn(port, room, 500, 400, 1)
  expect(500 * view.k + view.x).toBe((port.w - room.right) / 2)
  expect(400 * view.k + view.y).toBe((room.top + port.h - room.bottom) / 2)
})

it("glides from one view to the next and lands on it", () => {
  const [a, b] = [{x: 0, y: 0, k: 1}, {x: 100, y: -50, k: 0.5}]
  expect(between(a, b, 0)).toEqual(a)
  expect(between(a, b, 1)).toEqual(b)
  expect(between(a, b, 0.5).x).toBeGreaterThan(50)
})
