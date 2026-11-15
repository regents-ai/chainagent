/**
 * The canvas (ChainagentWeb.Components.Canvas): the server lays out every card
 * and line; this moves and scales the whole picture by its transform and keeps
 * the lane names and the dates at the frame's edges.
 *
 * A drag tracks the pointer one to one from the first move past a few pixels,
 * and a press that never moved stays a press on the card under it. Two fingers
 * pinch; the wheel moves the picture, or zooms about the pointer with ctrl or
 * cmd (a trackpad pinch). Arrow keys move it, plus and minus zoom, 0 fits.
 * The buttons glide, and any touch stops the glide where it stands; with
 * reduced motion they jump. A card the keyboard reaches is brought into view.
 * Only transform and opacity change while anything moves.
 *
 * `data-ready` says it is drawn, `data-detail` how near the reader is (far,
 * mid, near), `data-dragging` while a drag holds it. With `data-still` it is a
 * still picture: it fits its frame and the page scrolls past it.
 */

import {
  between, centreOn, clampView, detail, first, fit, least, reveal, widen, zoomAt,
  type Detail, type Size, type View,
} from "../canvas/view"

const STEP = 80
const ZOOM = 1.25
const GLIDE = 220
const SLOP = 4

type Point = {x: number; y: number}

export function createCanvas(root: HTMLElement) {
  const stage = root.querySelector<HTMLElement>("[data-canvas-stage]")!
  const world = root.querySelector<HTMLElement>("[data-canvas-world]")!
  const still = root.dataset.still === "true"
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)")

  let size: Size = {w: 0, h: 0}
  let port: Size = {w: 0, h: 0}
  let lanesKey = root.dataset.lanes ?? ""
  let view: View | null = null
  let level: Detail | null = null
  let lanes: HTMLElement[] = []
  let rows: HTMLElement[] = []
  let glide = 0

  const pointers = new Map<number, Point>()
  let drag: {id: number; from: Point; start: View; moved: boolean} | null = null
  let pinch: {d: number; mid: Point; start: View} | null = null
  let swallow = false

  const measure = () => {
    size = {w: Number(root.dataset.width), h: Number(root.dataset.height)}
    lanes = [...root.querySelectorAll<HTMLElement>("[data-canvas-lane]")]
    rows = [...root.querySelectorAll<HTMLElement>("[data-canvas-row]")]
    level = null
  }

  const local = (e: {clientX: number; clientY: number}): Point => {
    const r = stage.getBoundingClientRect()
    return {x: e.clientX - r.left, y: e.clientY - r.top}
  }

  const draw = () => {
    if (!view) return
    const {x, y, k} = view
    world.style.transform = `translate(${x}px, ${y}px) scale(${k})`

    const now = detail(k)
    if (now !== level) {
      level = now
      root.dataset.detail = now
      // Each name is as wide as its lane at the least scale of this level, so
      // names never crowd one another anywhere in it.
      for (const lane of lanes) lane.style.inlineSize = `${Number(lane.dataset.w) * least(now)}px`
    }

    for (const lane of lanes) lane.style.transform = `translateX(${Number(lane.dataset.x) * k + x}px)`

    let below = 0
    for (const row of rows) {
      const top = Number(row.dataset.y) * k + y
      const seen = top >= below && top > 40 && top < port.h - 16
      row.style.transform = `translateY(${Math.max(top, 0)}px)`
      row.style.opacity = seen ? "" : "0"
      if (seen) below = top + 20
    }
  }

  const set = (next: View) => {
    view = still ? next : clampView(next, size, port)
    draw()
  }

  const stop = () => {
    cancelAnimationFrame(glide)
    glide = 0
  }

  const go = (to: View) => {
    stop()
    if (!view || calm.matches) return set(to)
    const from = view
    const target = clampView(to, size, port)
    const t0 = performance.now()
    const tick = (t: number) => {
      const p = Math.min(1, (t - t0) / GLIDE)
      set(between(from, target, p))
      glide = p < 1 ? requestAnimationFrame(tick) : 0
    }
    glide = requestAnimationFrame(tick)
  }

  const centre = () => ({x: port.w / 2, y: (port.h + 52) / 2})

  const focusCard = () => {
    const key = root.dataset.focus
    const card = key ? root.querySelector<HTMLElement>(`#${CSS.escape(root.id)}-card-${CSS.escape(key)}`) : null
    if (!card) return null
    return centreOn(port, Number(card.dataset.x) + 120, Number(card.dataset.y) + 48, 1)
  }

  const resized = () => {
    const r = stage.getBoundingClientRect()
    port = {w: r.width, h: r.height}
    if (!port.w || !port.h) return
    if (!view || still) set(still ? fit(size, port) : focusCard() ?? first(size, port))
    else set(view)
  }

  const observer = new ResizeObserver(resized)
  observer.observe(stage)

  const onDown = (e: PointerEvent) => {
    if (e.pointerType === "mouse" && e.button !== 0) return
    if ((e.target as Element).closest("button")) return
    stop()
    swallow = false
    pointers.set(e.pointerId, local(e))
    if (!view) return
    if (pointers.size === 1) {
      drag = {id: e.pointerId, from: local(e), start: view, moved: false}
    } else if (pointers.size === 2) {
      const [a, b] = [...pointers.values()] as [Point, Point]
      pinch = {d: Math.hypot(a.x - b.x, a.y - b.y) || 1, mid: {x: (a.x + b.x) / 2, y: (a.y + b.y) / 2}, start: view}
      for (const id of pointers.keys()) stage.setPointerCapture(id)
      drag = null
    }
  }

  const onMove = (e: PointerEvent) => {
    if (!pointers.has(e.pointerId)) return
    const p = local(e)
    pointers.set(e.pointerId, p)

    if (pinch && pointers.size >= 2) {
      const [a, b] = [...pointers.values()] as [Point, Point]
      const mid = {x: (a.x + b.x) / 2, y: (a.y + b.y) / 2}
      const scaled = zoomAt(pinch.start, Math.hypot(a.x - b.x, a.y - b.y) / pinch.d, pinch.mid.x, pinch.mid.y)
      set({x: scaled.x + mid.x - pinch.mid.x, y: scaled.y + mid.y - pinch.mid.y, k: scaled.k})
      swallow = true
      return
    }

    if (!drag || drag.id !== e.pointerId) return
    const dx = p.x - drag.from.x
    const dy = p.y - drag.from.y
    if (!drag.moved) {
      if (Math.hypot(dx, dy) < SLOP) return
      drag.moved = true
      swallow = true
      stage.setPointerCapture(e.pointerId)
      root.dataset.dragging = "true"
    }
    set({x: drag.start.x + dx, y: drag.start.y + dy, k: drag.start.k})
  }

  const onUp = (e: PointerEvent) => {
    pointers.delete(e.pointerId)
    if (pointers.size < 2) pinch = null
    if (drag?.id === e.pointerId || pointers.size === 0) {
      drag = null
      delete root.dataset.dragging
    }
  }

  // A press that ended a drag or a pinch opens nothing.
  const onClick = (e: MouseEvent) => {
    if (!swallow) return
    swallow = false
    e.preventDefault()
    e.stopPropagation()
  }

  const onWheel = (e: WheelEvent) => {
    if (!view) return
    e.preventDefault()
    stop()
    const unit = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? port.h : 1
    if (e.ctrlKey || e.metaKey) {
      const delta = Math.max(-60, Math.min(60, e.deltaY * unit))
      const p = local(e)
      set(zoomAt(view, Math.exp(-delta * 0.005), p.x, p.y))
    } else {
      set({x: view.x - e.deltaX * unit, y: view.y - e.deltaY * unit, k: view.k})
    }
  }

  const onKey = (e: KeyboardEvent) => {
    if (!view || e.altKey || e.ctrlKey || e.metaKey) return
    if ((e.target as Element).closest("input, select, textarea")) return
    const c = centre()
    const moves: Record<string, () => View> = {
      ArrowLeft: () => ({...view!, x: view!.x + STEP}),
      ArrowRight: () => ({...view!, x: view!.x - STEP}),
      ArrowUp: () => ({...view!, y: view!.y + STEP}),
      ArrowDown: () => ({...view!, y: view!.y - STEP}),
      "+": () => zoomAt(view!, ZOOM, c.x, c.y),
      "=": () => zoomAt(view!, ZOOM, c.x, c.y),
      "-": () => zoomAt(view!, 1 / ZOOM, c.x, c.y),
      "0": () => fit(size, port),
    }
    const move = moves[e.key]
    if (!move) return
    e.preventDefault()
    stop()
    set(move())
  }

  // A card the keyboard reaches comes into view at once.
  const onFocus = (e: FocusEvent) => {
    if (!view || pointers.size) return
    const card = (e.target as Element).closest<HTMLElement>("[data-canvas-card]")
    if (!card) return
    stop()
    set(reveal(view, port, {x: Number(card.dataset.x), y: Number(card.dataset.y), w: 240, h: 96}))
  }

  const onTool = (e: MouseEvent) => {
    const tool = (e.target as Element).closest<HTMLElement>("[data-canvas-zoom]")
    if (!tool || !view) return
    const c = centre()
    const which = tool.dataset.canvasZoom
    go(which === "fit" ? fit(size, port) : zoomAt(view, which === "in" ? ZOOM : 1 / ZOOM, c.x, c.y))
  }

  measure()
  if (!still) {
    stage.addEventListener("pointerdown", onDown)
    stage.addEventListener("pointermove", onMove)
    stage.addEventListener("pointerup", onUp)
    stage.addEventListener("pointercancel", onUp)
    stage.addEventListener("click", onClick, true)
    stage.addEventListener("dragstart", e => e.preventDefault())
    stage.addEventListener("wheel", onWheel, {passive: false})
    stage.addEventListener("keydown", onKey)
    stage.addEventListener("focusin", onFocus)
    stage.addEventListener("click", onTool)
  }
  root.dataset.ready = "true"
  resized()

  return {
    // The page changed under it: the same view, unless the lanes changed,
    // when every lane comes into the frame's width at the same moment of time.
    refresh() {
      measure()
      const key = root.dataset.lanes ?? ""
      if (key !== lanesKey && view && !still) {
        lanesKey = key
        return go(widen(view, size, port))
      }
      lanesKey = key
      resized()
    },
    destroy() {
      stop()
      observer.disconnect()
    },
  }
}

type CanvasHook = {el: HTMLElement; canvas?: ReturnType<typeof createCanvas>}

export const Canvas = {
  mounted(this: CanvasHook) {
    this.canvas = createCanvas(this.el)
  },
  updated(this: CanvasHook) {
    this.canvas?.refresh()
  },
  destroyed(this: CanvasHook) {
    this.canvas?.destroy()
  },
}
