// Where the canvas stands in its frame (assets/js/canvas/view.ts): zooming keeps the
// point under the pointer still, the picture never leaves the frame, the whole of
// it fits, a card the keyboard reaches is brought into view, and lanes that come
// keep the same moment of time at the top.
import {describe, expect, it} from "vitest"
import {
  HEAD, MAX_SCALE, MID, MIN_SCALE, between, centreOn, clampView, detail, first, fit, reveal, widen, zoomAt,
} from "../js/canvas/view"

const port = {w: 800, h: 600}
const world = {w: 1600, h: 2400}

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
  it("brings the whole picture into the frame, under the lane names, never larger than life", () => {
    const picture = {w: 1600, h: 1200}
    const view = fit(picture, port)
    expect(view.x).toBeGreaterThanOrEqual(0)
    expect(view.x + picture.w * view.k).toBeLessThanOrEqual(port.w)
    expect(view.y).toBeGreaterThanOrEqual(HEAD)
    expect(view.y + picture.h * view.k).toBeLessThanOrEqual(port.h)
    expect(fit({w: 200, h: 100}, port).k).toBe(1)
  })
})

describe("reveal", () => {
  it("moves a card out of sight the least that shows it whole", () => {
    const view = {x: 0, y: 0, k: 1}
    const card = {x: 900, y: 700, w: 240, h: 96}
    const next = reveal(view, port, card)
    const left = card.x * next.k + next.x
    const top = card.y * next.k + next.y
    expect(left).toBeGreaterThanOrEqual(0)
    expect(left + card.w).toBeLessThanOrEqual(port.w)
    expect(top).toBeGreaterThanOrEqual(HEAD)
    expect(top + card.h).toBeLessThanOrEqual(port.h)
  })

  it("leaves a card already in sight where it is", () => {
    const view = {x: 0, y: 0, k: 1}
    expect(reveal(view, port, {x: 100, y: 200, w: 240, h: 96})).toEqual(view)
  })
})

describe("widen", () => {
  it("fits every lane across the frame and keeps the same moment at the top", () => {
    const view = {x: 40, y: -300, k: 1}
    const wide = {w: 1200, h: 2400}
    const next = widen(view, wide, port)
    expect(wide.w * next.k).toBeLessThanOrEqual(port.w)
    expect((HEAD - next.y) / next.k).toBeCloseTo((HEAD - view.y) / view.k)
  })

  it("stops where titles still read, from the frame's left", () => {
    const next = widen({x: 0, y: 0, k: 1}, {w: 4000, h: 2400}, port)
    expect(next.k).toBe(MID)
    expect(next.x).toBe(16)
  })

  it("never zooms in", () => {
    const view = {x: 0, y: 0, k: 0.5}
    expect(widen(view, {w: 400, h: 400}, port).k).toBe(0.5)
  })
})

describe("first", () => {
  it("opens on the top of the picture, every lane across the frame, no larger than life", () => {
    const view = first({w: 700, h: 2400}, port)
    expect(view.k).toBe(1)
    expect(view.x).toBe(50)
    expect(view.y).toBeLessThanOrEqual(HEAD)
    expect(first({w: 1200, h: 2400}, port).k).toBeCloseTo(768 / 1200)
  })
})

describe("detail", () => {
  it("shows dots far off, titles between, everything near", () => {
    expect(detail(MIN_SCALE)).toBe("far")
    expect(detail(0.7)).toBe("mid")
    expect(detail(1)).toBe("near")
  })
})

it("centres a picture point in the frame below the names", () => {
  const view = centreOn(port, 500, 400, 1)
  expect(500 * view.k + view.x).toBe(port.w / 2)
  expect(400 * view.k + view.y).toBe((port.h + HEAD) / 2)
})

it("glides from one view to the next and lands on it", () => {
  const [a, b] = [{x: 0, y: 0, k: 1}, {x: 100, y: -50, k: 0.5}]
  expect(between(a, b, 0)).toEqual(a)
  expect(between(a, b, 1)).toEqual(b)
  expect(between(a, b, 0.5).x).toBeGreaterThan(50)
})
