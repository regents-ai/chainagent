/**
 * The canvas (ChainagentWeb.Components.Canvas): the server lays out every card,
 * line and dot; this moves and scales the whole picture by its transform and
 * keeps the lane names and the dates at the frame's edges.
 *
 * A drag tracks the pointer one to one from the first move past a few pixels,
 * and a press that never moved stays a press on the card under it. Two fingers
 * pinch; the wheel moves the picture, or zooms about the pointer with ctrl or
 * cmd (a trackpad pinch). Arrow keys move it, plus and minus zoom, 0 fits.
 * The buttons glide, and any touch stops the glide where it stands; with
 * reduced motion they jump. A card the keyboard reaches is brought into view.
 * Only transform and opacity change while anything moves.
 *
 * The first view, and Fit, bring everything on (`data-bounds`) into the room
 * the controls and the Layers panel leave, with a margin, so neither ever
 * covers a card there. Layers turning on or off leave the view where it is.
 * The Layers control opens and closes the panel (`data-panel`); filling the
 * window (`data-full`) fits again, and Escape presses Close.
 *
 * `data-ready` says it is drawn, `data-detail` how near the reader is (far,
 * mid, near), `data-dragging` while a drag holds it. With `data-still` it is a
 * still picture: it fits its frame and the page scrolls past it.
 */

import {
  HEAD, between, centreOn, clampView, detail, fit, least, reveal, zoomAt,
  type Box, type Detail, type Room, type Size, type View,
} from "../canvas/view"

const STEP = 80
const ZOOM = 1.25
const GLIDE = 220
const SLOP = 4
const CARD_W = 216

type Point = {x: number; y: number}

export function createCanvas(root: HTMLElement) {
  const stage = root.querySelector<HTMLElement>("[data-canvas-stage]")!
  const world = root.querySelector<HTMLElement>("[data-canvas-world]")!
  const still = root.dataset.still === "true"
  const calm = window.matchMedia("(prefers-reduced-motion: reduce)")

  let size: Size = {w: 0, h: 0}
  let bounds: Box = {x: 0, y: 0, w: 0, h: 0}
  let port: Size = {w: 0, h: 0}
  let full = root.dataset.full
  let view: View | null = null
  let level: Detail | null = null
  let lanes: HTMLElement[] = []
  let rows: HTMLElement[] = []
  let tall: number[] = []
  let glide = 0

  const pointers = new Map<number, Point>()
  let drag: {id: number; from: Point; start: View; moved: boolean} | null = null
  let pinch: {d: number; mid: Point; start: View} | null = null
  let swallow = false

  const measure = () => {
    size = {w: Number(root.dataset.width), h: Number(root.dataset.height)}
    world.style.inlineSize = `${size.w}px`
    world.style.blockSize = `${size.h}px`
    const [x, y, w, h] = (root.dataset.bounds ?? "0 0 0 0").split(" ").map(Number)
    bounds = {x, y, w, h}
    lanes = [...root.querySelectorAll<HTMLElement>("[data-canvas-lane]")]
    rows = [...root.querySelectorAll<HTMLElement>("[data-canvas-row]")]
    tall = rows.map(row => row.offsetHeight)
    level = null
  }

  const local = (e: {clientX: number; clientY: number}): Point => {
    const r = stage.getBoundingClientRect()
    return {x: e.clientX - r.left, y: e.clientY - r.top}
  }

  const panel = () => root.querySelector<HTMLElement>("[data-canvas-panel]")
  const shown = (el: HTMLElement | null) => !!el && getComputedStyle(el).display !== "none"

  // What the controls and the Layers panel take of the frame: the strip above
  // the controls along the foot, and the panel's column at the right while it
  // floats beside the picture (as a sheet over a phone's frame it takes none).
  const room = (): Room => {
    const r = stage.getBoundingClientRect()
    const tools = root.querySelector<HTMLElement>("[data-canvas-tools]")
    const side = panel()
    const bottom = tools ? Math.max(0, r.bottom - tools.getBoundingClientRect().top) : 0
    const right =
      shown(side) && side!.dataset.sheet !== "true"
        ? Math.max(0, r.right - side!.getBoundingClientRect().left)
        : 0
    const dates = root.querySelector<HTMLElement>(".canvas__rows")
    return {top: HEAD, right, bottom, left: dates?.offsetWidth ?? 0}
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

    // Each date in its own column at the frame's left edge, beside its row;
    // none above the lane names or over the controls.
    const foot = port.h - room().bottom - 8
    let below = 0
    for (const [i, row] of rows.entries()) {
      const top = Number(row.dataset.y) * k + y
      const seen = top >= below && top > HEAD - 4 && top + tall[i] < foot
      row.style.transform = `translateY(${Math.max(top, 0)}px)`
      row.style.opacity = seen ? "" : "0"
      if (seen) below = top + tall[i] + 2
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

  const centre = () => {
    const r = room()
    return {x: (r.left + port.w - r.right) / 2, y: (r.top + port.h - r.bottom) / 2}
  }

  const fitted = () => fit(bounds.w ? bounds : {x: 0, y: 0, ...size}, port, room())

  const focusCard = () => {
    const key = root.dataset.focus
    const card = key ? root.querySelector<HTMLElement>(`#${CSS.escape(root.id)}-card-${CSS.escape(key)}`) : null
    if (!card) return null
    return centreOn(port, room(), Number(card.dataset.x) + CARD_W / 2, Number(card.dataset.y) + Number(card.dataset.h) / 2, 1)
  }

  const resized = () => {
    const r = stage.getBoundingClientRect()
    port = {w: r.width, h: r.height}
    if (!port.w || !port.h) return
    tall = rows.map(row => row.offsetHeight)
    if (!view || still) set(still ? fitted() : focusCard() ?? fitted())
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
      "0": fitted,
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
    set(reveal(view, port, room(), {x: Number(card.dataset.x), y: Number(card.dataset.y), w: CARD_W, h: Number(card.dataset.h)}))
  }

  const onTool = (e: MouseEvent) => {
    const target = e.target as Element
    const tool = target.closest<HTMLElement>("[data-canvas-zoom]")
    if (tool && view) {
      const c = centre()
      const which = tool.dataset.canvasZoom
      return go(which === "fit" ? fitted() : zoomAt(view, which === "in" ? ZOOM : 1 / ZOOM, c.x, c.y))
    }
    if (target.closest("[data-canvas-panel-toggle]")) return showPanel(!shown(panel()))
    if (target.closest("[data-canvas-panel-close]")) return showPanel(false)
  }

  // The Layers panel opened or closed; the picture stays where it is.
  const showPanel = (open: boolean) => {
    root.dataset.panel = open ? "open" : "closed"
    marked()
    if (open) panel()?.querySelector<HTMLElement>("button")?.focus({preventScroll: true})
    else root.querySelector<HTMLElement>("[data-canvas-panel-toggle]")?.focus({preventScroll: true})
  }

  const marked = () => {
    const toggle = root.querySelector<HTMLElement>("[data-canvas-panel-toggle]")
    toggle?.setAttribute("aria-expanded", String(shown(panel())))
  }

  // Escape closes the sheet on a phone first, then leaves the full window.
  const onEscape = (e: KeyboardEvent) => {
    if (e.key !== "Escape" || e.defaultPrevented) return
    const side = panel()
    if (shown(side) && side!.dataset.sheet === "true") {
      e.preventDefault()
      return showPanel(false)
    }
    const close = root.querySelector<HTMLElement>("[data-canvas-close]")
    if (root.dataset.full === "true" && close) {
      e.preventDefault()
      close.click()
    }
  }

  // Whether the panel is a sheet over the frame (a phone) or floats beside the picture.
  const sheet = window.matchMedia("(max-width: 47.99rem)")
  const sheeted = () => {
    const side = panel()
    if (side) side.dataset.sheet = String(sheet.matches)
    marked()
  }

  measure()
  sheeted()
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
    root.addEventListener("click", onTool)
    document.addEventListener("keydown", onEscape)
    sheet.addEventListener("change", sheeted)
  }
  root.dataset.ready = "true"
  resized()

  return {
    // The page changed under it: the same view, layers on or off moving nothing;
    // filling the window or leaving it fits again.
    refresh() {
      measure()
      sheeted()
      if (root.dataset.full !== full) {
        full = root.dataset.full
        view = null
        if (full === "true") stage.focus({preventScroll: true})
      }
      resized()
    },
    destroy() {
      stop()
      observer.disconnect()
      document.removeEventListener("keydown", onEscape)
      sheet.removeEventListener("change", sheeted)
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
