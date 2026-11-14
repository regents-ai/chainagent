/**
 * The chain's Graph on its page (`ChainagentWeb.ChainLive`): the chain's planes
 * drawn on the GPU beside its Timeline, with every word the page placed over it.
 * Put on the Graph's section, it reads the chain's structure, and what of it is
 * disputed, from `data-graph`, the open node from `data-selected` and the relations turned off from
 * `data-hidden`, and follows each change the server makes to them.
 *
 * The page owns what is open and what is turned off, in its address; the picture
 * owns where it looks and how near, which outlive every patch and reconnect
 * because the hook does. Pressing a node opens it in the inspector by patching
 * the address, in place of any link open there; the arrow keys walk the open node along its links; plus and minus
 * and the Far, Middle and Near control change the level, as do the wheel and a
 * pinch; a drag moves the picture; Escape closes the open node.
 *
 * Moves made by hand travel; moves made from the keyboard, and every move for a
 * reader who asked for less motion, are simply there. Without WebGPU, or once the
 * device is gone for good, the root says `data-chain-graph-ready="false"` and the
 * page is the Timeline alone (chains.css).
 *
 * With `data-href`, the chain's page, it is a still picture of that chain at
 * Middle (`ChainagentWeb.HomeLive`): nothing moves it, the page scrolls past it,
 * and pressing a node opens the chain's page with that node open.
 */
import {createCanvasIsland} from "../canvas_island"
import type {Relation} from "../chain_graph/layout"
import type {ChainGraphRenderer} from "../chain_graph/renderer"
import {createGraphView, type Frame, type Level, type Palette, type Picture, type Word} from "../chain_graph/view"
import {watchTheme} from "../theme"
import {colourReader} from "../token_colour"
import {BASE, EASE_IN_OUT, EASE_OUT, lastInputByPointer, still} from "./motion/shared"

const LEVELS = ["far", "middle", "near"] as const
/** Wheel travel, in CSS pixels, that changes the level once; a trackpad pinch reports far less. */
const WHEEL_STEP = 80
const PINCH_WHEEL_STEP = 10
/** After a level change by wheel, the wheel rests this long, in milliseconds. */
const WHEEL_REST = 250
/** The wheel over the picture scrolls the page while the page was scrolling this recently, in milliseconds. */
const SCROLL_REST = 400
/** A press that travels this far, in CSS pixels, is a drag. */
const DRAG = 4
/** How far apart two fingers must go, against where they started, to come nearer or go further. */
const PINCH_IN = 1.3
const PINCH_OUT = 0.75

/** The colours the stylesheet gives the picture, by the custom property that names each. */
const COLOURS: Record<keyof Palette, string> = {
  ground: "--chain-graph-ground",
  sheet: "--chain-graph-sheet",
  edge: "--chain-graph-edge",
  ink: "--chain-graph-ink",
  quiet: "--chain-graph-quiet",
  faint: "--chain-graph-faint",
  tile: "--chain-graph-tile",
  signal: "--chain-graph-signal",
}

type Address = {
  patch: (href: string, replace: boolean) => void
  navigate: (href: string) => void
}

export function createChainGraph(root: HTMLElement, {patch, navigate}: Address) {
  const canvas = root.querySelector<HTMLCanvasElement>("[data-chain-graph-canvas]")!
  const chainPage = root.dataset.href
  const zoom = chainPage ? null : root.querySelector<HTMLFieldSetElement>("#chain-zoom")!
  const readColour = colourReader()

  const parse = () => JSON.parse(root.dataset.graph!) as Picture
  const hiddenNow = () => new Set((root.dataset.hidden ?? "").split(",").filter(Boolean) as Relation[])
  let graph = root.dataset.graph
  let selected = root.dataset.selected ?? null
  let hidden = root.dataset.hidden

  const view = createGraphView(parse(), {easeInOut: EASE_IN_OUT, easeOut: EASE_OUT, duration: BASE})
  view.setSelected(selected)
  view.setHidden(hiddenNow())
  if (selected) view.reveal(selected, false)

  let nudge = () => {}
  /** A move travels only when a hand made it and the reader did not ask for less motion. */
  const byHand = () => lastInputByPointer() && !still(root)

  // ---- Colours ----

  let palette: Palette | undefined
  const readPalette = (): Palette => {
    const probe = document.createElement("span")
    probe.hidden = true
    root.append(probe)
    const read = (name: string) => {
      probe.style.color = `var(${name})`
      return readColour(getComputedStyle(probe).color)
    }
    const colours = Object.fromEntries(
      Object.entries(COLOURS).map(([key, name]) => [key, read(name)]),
    ) as Palette
    probe.remove()
    return colours
  }
  const colours = () => (palette ??= readPalette())

  // ---- Words ----

  let words = new Map<string, HTMLElement>()
  const sizes = new WeakMap<HTMLElement, [number, number]>()
  const written = new WeakMap<HTMLElement, string>()
  const findWords = () => {
    words = new Map()
    for (const el of root.querySelectorAll<HTMLElement>("[data-graph-node]")) words.set(`node:${el.dataset.graphNode}`, el)
    for (const el of root.querySelectorAll<HTMLElement>("[data-graph-plane]")) words.set(`plane:${el.dataset.graphPlane}`, el)
    const tile = root.querySelector<HTMLElement>("[data-graph-tile]")
    if (tile) words.set("tile:tile", tile)
  }
  findWords()

  const sizeOf = (el: HTMLElement, fresh: boolean): [number, number] => {
    const known = sizes.get(el)
    if (known && !fresh) return known
    const size: [number, number] = [el.offsetWidth, el.offsetHeight]
    sizes.set(el, size)
    return size
  }

  const write = (el: HTMLElement, state: string, apply: () => void) => {
    if (written.get(el) === state) return
    written.set(el, state)
    apply()
  }

  const hide = (el: HTMLElement) =>
    write(el, "hidden", () => {
      el.style.visibility = "hidden"
      el.style.opacity = "0"
    })

  /**
   * Each word goes to its place from the frame just drawn. The tile first, then the
   * open node's name, the plane names, the Spine's names, each plane's headline and
   * the rest: a word that would cover one already placed waits until there is room.
   */
  const place = (frame: Frame, width: number, height: number) => {
    const shown = new Set<HTMLElement>()
    const taken: [number, number, number, number][] = []
    const ranked = [...frame.words].sort((a: Word, b: Word) => b.rank - a.rank)
    for (const word of ranked) {
      const el = words.get(`${word.kind}:${word.key}`)
      if (!el || word.alpha < 0.02) continue
      let fresh = false
      if (word.width !== undefined) {
        const w = `${Math.round(word.width)}px`
        if (el.style.width !== w) {
          el.style.width = w
          fresh = true
        }
      }
      const [w, h] = sizeOf(el, fresh)
      const x = Math.round(word.x - word.anchorX * w)
      const y = Math.round(word.y - word.anchorY * h)
      const box: [number, number, number, number] = [x, y, x + w, y + h]
      const outside = box[2] < 0 || box[0] > width || box[3] < 0 || box[1] > height
      const covers = word.kind !== "tile" && taken.some(([x0, y0, x1, y1]) => box[0] < x1 && box[2] > x0 && box[1] < y1 && box[3] > y0)
      if (outside || covers) continue
      if (word.alpha > 0.3) taken.push(box)
      shown.add(el)
      const alpha = Math.min(1, word.alpha).toFixed(3)
      write(el, `${x},${y},${alpha}`, () => {
        el.style.transform = `translate3d(${x}px, ${y}px, 0)`
        el.style.opacity = alpha
        el.style.visibility = "visible"
      })
    }
    for (const el of words.values()) if (!shown.has(el)) hide(el)
  }

  // ---- Levels ----

  const showLevel = (level: Level) => {
    const input = zoom?.querySelector<HTMLInputElement>(`input[value="${LEVELS[level]}"]`)
    if (input && !input.checked) input.checked = true
  }

  const goTo = (level: number, animate: boolean, at?: [number, number]) => {
    if (level < 0 || level > 2) return
    view.setLevel(level as Level, animate && !still(root), at)
    showLevel(view.level())
    nudge()
  }

  // ---- The open node ----

  const address = (node: string | null) => {
    const url = new URL(window.location.href)
    if (node) url.searchParams.set("node", node)
    else url.searchParams.delete("node")
    url.searchParams.delete("link")
    return `${url.pathname}${url.search}${url.hash}`
  }

  const open = (node: string | null, replace: boolean) => {
    selected = node
    view.setSelected(node)
    nudge()
    patch(address(node), replace)
  }

  // ---- Hands and keys ----

  const pointers = new Map<number, {x: number; y: number; startX: number; startY: number}>()
  let dragging = false
  let pinchFrom = 0
  let wheelTravel = 0
  let wheelWay = 0
  let wheelRestsUntil = 0
  let pageScrolled = -Infinity

  const pointOf = (event: MouseEvent): [number, number] => {
    const box = canvas.getBoundingClientRect()
    return [event.clientX - box.left, event.clientY - box.top]
  }
  const spread = () => {
    const [a, b] = [...pointers.values()]
    return Math.hypot(a!.x - b!.x, a!.y - b!.y)
  }

  const onPointerDown = (event: PointerEvent) => {
    if (event.pointerType === "mouse" && event.button !== 0) return
    // No text is picked up by a drag that starts here; the picture still takes focus.
    event.preventDefault()
    canvas.focus({preventScroll: true})
    view.halt()
    const [x, y] = pointOf(event)
    pointers.set(event.pointerId, {x, y, startX: x, startY: y})
    canvas.setPointerCapture(event.pointerId)
    if (pointers.size === 2) {
      dragging = true
      pinchFrom = spread()
    }
  }

  const onPointerMove = (event: PointerEvent) => {
    const [x, y] = pointOf(event)
    const held = pointers.get(event.pointerId)
    if (!held) {
      if (event.pointerType === "mouse") canvas.style.cursor = view.hit(x, y) ? "pointer" : "grab"
      return
    }
    const [dx, dy] = [x - held.x, y - held.y]
    held.x = x
    held.y = y
    if (pointers.size === 2) {
      const ratio = spread() / Math.max(pinchFrom, 1)
      if (ratio > PINCH_IN || ratio < PINCH_OUT) {
        const [a, b] = [...pointers.values()]
        goTo(view.level() + (ratio > 1 ? 1 : -1), !still(root), [(a!.x + b!.x) / 2, (a!.y + b!.y) / 2])
        pinchFrom = spread()
      }
      return
    }
    if (!dragging && Math.hypot(x - held.startX, y - held.startY) < DRAG) return
    if (!dragging) canvas.dataset.dragging = ""
    dragging = true
    view.panBy(dx, dy)
    nudge()
  }

  const onPointerUp = (event: PointerEvent) => {
    const held = pointers.get(event.pointerId)
    if (!held) return
    pointers.delete(event.pointerId)
    if (event.type === "pointerup" && !dragging) {
      const node = view.hit(held.x, held.y)
      if (node && node !== selected) open(node, false)
    }
    if (pointers.size === 0) {
      dragging = false
      delete canvas.dataset.dragging
    }
  }

  const onWheel = (event: WheelEvent) => {
    // A page scrolling past the picture keeps scrolling.
    if (performance.now() - pageScrolled < SCROLL_REST) return
    const way = event.deltaY < 0 ? 1 : event.deltaY > 0 ? -1 : 0
    const next = view.level() + way
    // Nothing nearer or further that way: the wheel scrolls the page.
    if (way === 0 || next < 0 || next > 2) return
    event.preventDefault()
    const now = performance.now()
    if (now < wheelRestsUntil) return
    if (way !== wheelWay) wheelTravel = 0
    wheelWay = way
    wheelTravel += Math.abs(event.deltaY) * (event.deltaMode === WheelEvent.DOM_DELTA_LINE ? 16 : 1)
    if (wheelTravel < (event.ctrlKey ? PINCH_WHEEL_STEP : WHEEL_STEP)) return
    wheelTravel = 0
    wheelRestsUntil = now + WHEEL_REST
    goTo(next, !still(root), pointOf(event))
  }

  const onScroll = () => {
    pageScrolled = performance.now()
  }

  const ARROWS: Record<string, [number, number]> = {
    ArrowLeft: [-1, 0],
    ArrowRight: [1, 0],
    ArrowUp: [0, -1],
    ArrowDown: [0, 1],
  }

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.altKey || event.ctrlKey || event.metaKey) return
    const arrow = ARROWS[event.key]
    if (arrow) {
      event.preventDefault()
      const node = view.neighbour(...arrow)
      if (!node || node === selected) return
      open(node, true)
      view.reveal(node, false)
    } else if (event.key === "+" || event.key === "=") {
      event.preventDefault()
      goTo(view.level() + 1, false)
    } else if (event.key === "-" || event.key === "_") {
      event.preventDefault()
      goTo(view.level() - 1, false)
    } else if (event.key === "Escape" && selected) {
      event.preventDefault()
      open(null, false)
    }
  }

  // ---- A still picture of a chain on another page ----

  const onPreviewMove = (event: PointerEvent) => {
    if (event.pointerType === "mouse") canvas.style.cursor = view.hit(...pointOf(event)) ? "pointer" : ""
  }

  const onPreviewClick = (event: MouseEvent) => {
    const node = view.hit(...pointOf(event))
    if (node) navigate(`${chainPage}?node=${encodeURIComponent(node)}`)
  }

  const onZoom = (event: Event) => {
    const level = LEVELS.indexOf((event.target as HTMLInputElement).value as (typeof LEVELS)[number])
    goTo(level, lastInputByPointer())
  }

  // ---- The page's changes ----

  /** The server patched the section: whatever changed in what it says, the picture follows. */
  const patched = () => {
    if (root.dataset.graph !== graph) {
      graph = root.dataset.graph
      view.setData(parse(), byHand())
    }
    findWords()
    const next = root.dataset.selected ?? null
    if (next !== selected) {
      selected = next
      view.setSelected(next)
      // A node chosen from the Timeline or the Spine comes into view.
      if (next) view.reveal(next, byHand())
    }
    if (root.dataset.hidden !== hidden) {
      hidden = root.dataset.hidden
      view.setHidden(hiddenNow())
    }
    nudge()
  }

  const island = createCanvasIsland<ChainGraphRenderer>(root, {}, {
    canvasSelector: "[data-chain-graph-canvas]",
    readyFlag: "chainGraphReady",
    // The picture holds still unless the reader moves it, and keeps to its state for less motion.
    motionSensitive: false,
    continuous: false,
    maxDevicePixelRatio: 2,
    browserLoad: async (view, size, lost) => {
      const {createChainGraphRenderer} = await import("../chain_graph/renderer")
      return createChainGraphRenderer(view, size, lost)
    },
    interact: island => {
      nudge = island.nudge
      island.onReady(() => island.renderer()!.show(view, colours, place))
      const events = new AbortController()
      const on = {signal: events.signal}
      if (zoom) {
        canvas.addEventListener("pointerdown", onPointerDown, on)
        canvas.addEventListener("pointermove", onPointerMove, on)
        canvas.addEventListener("pointerup", onPointerUp, on)
        canvas.addEventListener("pointercancel", onPointerUp, on)
        canvas.addEventListener("wheel", onWheel, {signal: events.signal, passive: false})
        canvas.addEventListener("keydown", onKeyDown, on)
        zoom.addEventListener("change", onZoom, on)
        window.addEventListener("scroll", onScroll, {signal: events.signal, passive: true})
      } else {
        canvas.addEventListener("pointermove", onPreviewMove, on)
        canvas.addEventListener("click", onPreviewClick, on)
      }
      const stopWatchingTheme = watchTheme(() => {
        palette = undefined
        nudge()
      })
      return () => {
        nudge = () => {}
        events.abort()
        stopWatchingTheme()
        pointers.clear()
        dragging = false
      }
    },
  })

  return {
    mount: () => island.mount(),
    patched,
    pause: () => island.pause(),
    resume: () => island.resume(),
    destroy: () => island.destroy(),
  }
}

type ChainGraphHook = {
  el: HTMLElement
  js(): {patch(href: string, opts?: {replace?: boolean}): void; navigate(href: string): void}
  graph?: ReturnType<typeof createChainGraph>
}

export const ChainGraph = {
  mounted(this: ChainGraphHook) {
    this.graph = createChainGraph(this.el, {
      patch: (href, replace) => this.js().patch(href, {replace}),
      navigate: href => this.js().navigate(href),
    })
    this.graph.mount()
  },
  updated(this: ChainGraphHook) {
    this.graph?.patched()
  },
  disconnected(this: ChainGraphHook) {
    this.graph?.pause()
  },
  reconnected(this: ChainGraphHook) {
    this.graph?.resume()
  },
  destroyed(this: ChainGraphHook) {
    this.graph?.destroy()
    this.graph = undefined
  },
}
