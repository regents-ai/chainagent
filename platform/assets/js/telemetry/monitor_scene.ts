import {animate, type JSAnimation} from "animejs"
import {still, EASE_OUT} from "../hooks/motion/shared"
import {createCanvasIsland} from "../canvas_island"
import {collectLineage} from "./chain_graph"
import {clamp, readPalette, toneColor, type ChainGraphEdge, type ChainGraphNode} from "./palette"
import type {GlassRenderer, GlassView, Ribbon} from "./monitor_glass"

type Node = Pick<ChainGraphNode, "id" | "hop" | "tone" | "importance" | "code">
type Edge = Pick<ChainGraphEdge, "id" | "raw_id" | "from" | "to" | "tone" | "relation">
type Scene = {nodes: Node[]; edges: Edge[]; selected: string | null}

function mark<K extends keyof SVGElementTagNameMap>(parent: SVGElement, tag: K, attrs: Record<string, string | number> = {}) {
  const child = document.createElementNS("http://www.w3.org/2000/svg", tag)
  for (const [key, value] of Object.entries(attrs)) child.setAttribute(key, String(value))
  parent.append(child)
  return child
}

function spanLabel(micros: number) {
  const units = [[86400000000, "d"], [3600000000, "h"], [60000000, "min"], [1000000, "s"], [1000, "ms"], [1, "µs"]] as const
  const [size, unit] = units.find(([size]) => micros >= size) ?? [1000000, "s"]
  return Number((micros / size).toPrecision(3)) + " " + unit
}

// Reserve space for marks before placing codes. Check both sides of a pin,
// giving the selected code first choice as the user rotates the map.
function labelLayout(width: number) {
  const used = new Set<number>()
  const cells = (x: number, y: number, w: number) => {
    const keys = []
    for (let row = Math.floor((y - 7)/8); row <= Math.floor((y + 7)/8); row++) {
      for (let col = Math.floor(x/8); col <= Math.floor((x + w)/8); col++) keys.push(row * width + col)
    }
    return keys
  }
  function reserve(x: number, y: number, w = 14) {
    for (const key of cells(x - w/2, y, w)) used.add(key)
  }
  function place(label: SVGTextElement, x: number, y: number, priority: boolean) {
    const fits = (left: number) => left >= 0 && left + 44 <= width && !cells(left, y, 44).some(k => used.has(k))
    const right = fits(x + 16)
    const left = !right && fits(x - 60)
    label.setAttribute("visibility", right || left || priority ? "visible" : "hidden")
    if (!right && !left && !priority) return
    const flip = left || x > width - 60
    reserve(x + (flip ? -38 : 38), y, 44)
    label.setAttribute("text-anchor", flip ? "end" : "start")
    label.setAttribute("x", flip ? "-16" : "16")
    label.setAttribute("y", "4")
  }
  return {reserve, place}
}

const radians = Math.PI / 180
const translate = (x: number, y: number) => `translate(${x} ${y})`

// XY is the same causal layout in both drawings. Each node owns a vertical
// track. A link, citation or classification gets its own mark at its recorded time.
export function monitorScene(root: HTMLElement, rows: HTMLElement[]) {
  const stage = root.querySelector<HTMLElement>("[data-stage]")!
  const volume = root.querySelector<SVGSVGElement>("[data-volume]")!
  const map = root.querySelector<SVGSVGElement>("[data-map]")!
  const tooltip = root.querySelector<HTMLElement>("[data-tooltip]")!
  const spread = root.querySelector<HTMLInputElement>("[data-spread]")!
  const scales = root.querySelectorAll<HTMLButtonElement>("[data-scale]")
  const seed = parseInt(root.id.slice(8, 16), 16) / 0x100000000
  const palette = readPalette(root)
  const light = [-1000, -1000]
  let yaw = 0, pitch = 0, ordered = false
  let focus = "", origin = "", cursor = -1, selectedRow = false
  let view: GlassView
  let nudge: (() => void) | undefined
  const island = createCanvasIsland<GlassRenderer>(root, {}, {
    readyFlag: "glassReady", canvasSelector: "#cm-glass-canvas",
    motionSensitive: true, continuous: false,
    browserLoad: async (...args) => (await import("./monitor_glass")).createGlass(...args),
    interact({onReady, renderer, nudge: redraw}) {
      nudge = () => { renderer()?.show(view); redraw() }
      onReady(() => renderer()!.show(view))
      return () => { nudge = undefined }
    },
  })
  let pulse: JSAnimation | undefined
  let moveSlice: (at: number) => void
  let scrub: (y: number) => void
  const wave = {progress: 1}
  function trace(start: number) {
    pulse?.cancel()
    wave.progress = 1
    view.pulse = 1
    if (still(root) || drag?.scrub) return
    const end = view.cursor
    pulse = animate(wave, {
      progress: [0, 1], duration: 700, ease: "inOutSine",
      onUpdate() {
        view.pulse = wave.progress
        moveSlice(start + (end - start)*EASE_OUT(Math.min(1, wave.progress*2.5)))
        nudge?.()
      },
    })
  }

  let draw: () => void
  let highlight: () => void
  function update(records: HTMLElement[]) {
    pulse?.cancel()
    wave.progress = 1
    rows = records
    const {nodes, edges, selected} = JSON.parse(root.dataset.scene!) as Scene
    const hops = Math.max(1, ...nodes.map(node => node.hop))
    const groups = new Map<number, Node[]>()
    for (const node of nodes) {
      if (!groups.has(node.hop)) groups.set(node.hop, [])
      groups.get(node.hop)!.push(node)
    }
    const times = rows.map(row => Number(row.dataset.at))
    const first = times[0] ?? 0
    const duration = (times.at(-1) ?? 0) - first
    const indices = new Map(rows.map((row, i) => [row.dataset.event, i]))
    function depth(i: number) {
      if (i < 0) return 0
      if (ordered) return i / Math.max(1, times.length - 1)
      return duration ? (times[i] - first) / duration : 0
    }
    volume.replaceChildren()
    map.replaceChildren()
    tooltip.hidden = true
    const base = mark(volume, "g", {class: "cm-floor"})
    const rim = "M-.5 -.5h1v1h-1z"
    let cross = rim
    for (let k = 1; k < 20; k++) cross += `M${k/20 - 0.5} -.5v1`
    for (let k = 1; k < 12; k++) cross += `M-.5 ${k/12 - 0.5}h1`
    mark(base, "path", {d: cross})
    const slice = mark(volume, "path", {class: "cm-slice", d: rim})
    const axis = mark(volume, "g", {class: "cm-axis"})
    const ticks = mark(axis, "path")
    const timeline = rows.map(row => mark(axis, "path", {class: "cm-tick", "data-tone": row.dataset.tone!}))
    const rail = mark(axis, "rect", {class: "cm-hit", x: -16, width: 44})
    mark(rail, "title").textContent = "Drag to scrub through activity"
    const end = mark(axis, "text")
    const start = mark(axis, "text")
    const notch = mark(axis, "path", {class: "cm-now"})
    const mapLines = mark(map, "g")
    const stems = mark(volume, "g")
    const threads = mark(volume, "g")
    const marks = mark(volume, "g")
    const pins = mark(volume, "g")
    const points = new Map<string, {
      map: SVGCircleElement; pin: SVGGElement; stem: SVGPathElement; label: SVGTextElement
      birth: number; u: number; v: number; x: number; y: number
    }>()
    for (const [hop, group] of groups) {
      group.forEach((node, index) => {
        const u = nodes.length === 1 ? 0 : (hop / hops - 0.5) * 0.9
        const v = (index - (group.length-1)/2) * Math.min(0.59, 0.86 / Math.max(1,group.length-1))
        const x = 150 + u * 302
        const y = 52.5 + v * 100
        const attrs = {"data-pick": node.id, "data-tone": node.tone}
        const dot = mark(map, "circle", {...attrs, cx: x, cy: y, r: 5})
        const birth = indices.get(node.id.replace(/^att-/, "")) ?? -1
        const stem = mark(stems, "path", {class: "cm-stem", "data-tone": node.tone})
        const pin = mark(pins, "g", attrs)
        if (birth >= 0) pin.dataset.action = String(birth)
        const r = 3.3 + node.importance * 0.45
        mark(pin, "rect", {class: "cm-hit", x: -12, y: -12, width: 24, height: 24})
        mark(pin, "rect", {class: "cm-core", x: -r, y: -r, width: 2*r, height: 2*r})
        mark(pin, "path", {class: "cm-frame", d: "M-10 -5v-5h5 M5 -10h5v5 M10 5v5h-5 M-5 10h-5v-5"})
        const label = mark(pin, "text")
        label.textContent = node.code
        points.set(node.id, {map: dot, pin, stem, label, birth, u, v, x, y})
      })
    }
    // The claim is the root of the diagram, not a recorded action. A
    // supporting or disputing chain bears on this claim as a whole.
    const links = edges.map(edge => edge.relation.startsWith("stance_") ? {...edge, from: "claim"} : edge)
    const lines = links.map(edge => {
      const a = points.get(edge.from)!
      const b = points.get(edge.to)!
      const mid = (a.x + b.x) / 2
      const at = edge.raw_id ? indices.get(edge.raw_id)! : b.birth
      const path = mark(mapLines, "path", {d: `M${a.x} ${a.y} C${mid} ${a.y} ${mid} ${b.y} ${b.x} ${b.y}`, "data-tone": edge.tone})
      const line = mark(threads, "path", {class: "cm-wire", "data-tone": edge.tone})
      const rgb = toneColor(palette, edge.tone).map(n => n / 255)
      return {id: edge.id, a, b, at, path, line, rgb}
    })
    // Simultaneous classifications on one track share a height. Offset them
    // horizontally so each source still has a distinct hit area.
    const tied = new Map<string, number[]>()
    const actions = rows.flatMap((row, i) => {
      const point = points.get(row.dataset.target!)!
      const key = row.dataset.target + ":" + times[i]
      if (!tied.has(key)) tied.set(key, [])
      tied.get(key)!.push(i)
      if (point.birth === i) return []
      const pin = mark(marks, "g", {"data-action": i, "data-tone": row.dataset.tone!})
      mark(pin, "rect", {class: "cm-hit", x: -10, y: -6, width: 20, height: 12})
      mark(pin, "rect", {class: "cm-core", x: -7, y: -2, width: 14, height: 4})
      return [{point, pin, i}]
    })
    const offsets = new Map<number, number>()
    for (const group of tied.values()) {
      const gap = Math.min(20, 68 / Math.max(1, group.length - 1))
      group.forEach((index, i) => offsets.set(index, i * gap))
    }

    highlight = () => {
      const target = points.get(focus)
      const source = points.get(origin)
      const lineage = source ? null : collectLineage(links, focus)
      for (const point of points.values()) {
        const active = point === target || point === source
        point.map.classList.toggle("cm-lit", active)
        point.stem.classList.toggle("cm-lit", active)
        point.pin.classList.toggle("cm-lit", active)
        point.pin.classList.toggle("cm-future", point.birth > cursor && !active)
      }
      for (const {a, b, line, path, id, at} of lines) {
        const lit = lineage ? lineage.edges.has(id) : a === source && b === target && at === cursor
        line.classList.toggle("cm-lit", lit && at <= cursor)
        line.classList.toggle("cm-future", at > cursor)
        path.classList.toggle("cm-lit", lit)
      }
      for (const {pin, i} of actions) {
        pin.classList.toggle("cm-lit", selectedRow && i === cursor)
        pin.classList.toggle("cm-future", i > cursor)
        if (i === cursor) marks.append(pin)
      }
      if (target) pins.append(target.pin)
      const iso = rows[cursor]?.querySelector("time")!.dateTime
      const elapsed = spanLabel((times[cursor] ?? first) - first)
      root.querySelector("[data-clock]")!.textContent = iso
        ? iso.slice(0,23).replace("T", " ").replace(/Z$/, "") + " UTC  ·  +" + elapsed : "No activity yet"
    }

    draw = () => {
      const width = stage.clientWidth, height = stage.clientHeight
      if (!width || !height) return
      const c = Math.cos(yaw), s = Math.sin(yaw), tilt = Math.sin(pitch)
      const available = height - 56
      const lift = times.length > 1 && (duration || ordered)
        ? available * Number(spread.value) / 112 * Math.cos(pitch) : 0
      const unit = Math.min((width - 76) / (Math.abs(c) + Math.abs(s)*0.58),
        (available - lift) / ((Math.abs(s) + Math.abs(c)*0.58)*tilt))
      const ax = unit*c, ay = -unit*s*tilt, bx = unit*s*0.58, by = unit*c*0.58*tilt
      const cx = width/2, cy = (height + lift)/2
      const plane = `matrix(${ax} ${ay} ${bx} ${by} ${cx} ${cy})`
      const z = depth(cursor)
      base.setAttribute("transform", plane)
      moveSlice = at => {
        view.cursor = at
        slice.setAttribute("transform", `translate(0 ${-lift*at}) ` + plane)
        notch.setAttribute("d", `M-4 ${-at*lift}h26`)
      }
      scrub = y => {
        const t = (cy - y) / lift
        const nearest = times.reduce((idx, _, i) => Math.abs(depth(i)-t) < Math.abs(depth(idx)-t) ? i : idx, 0)
        if (cursor !== nearest || !selectedRow) rows[nearest].click()
      }
      rail.setAttribute("height", String(lift + 24))
      rail.setAttribute("y", String(-lift - 12))
      timeline.forEach((tick, i) => tick.setAttribute("d", `M2 ${-depth(i)*lift}h13`))
      axis.setAttribute("transform", translate(16, cy))
      axis.setAttribute("visibility", lift > 32 ? "visible" : "hidden")
      root.querySelector("[data-ruler-hint]")?.toggleAttribute("hidden", lift <= 32)
      let ruler = `M0 0v${-lift}`
      for (let k = 0; k <= 20; k++) ruler += `M0 ${-k*lift/20}h${k%5 ? 4 : 9}`
      ticks.setAttribute("d", ruler)
      start.setAttribute("y", "17")
      end.setAttribute("y", String(-lift - 9))
      start.textContent = ordered ? "#1" : "0 s"
      end.textContent = ordered ? "#" + times.length : "+" + spanLabel(duration)

      const labels = labelLayout(width)
      for (const point of points.values()) {
        const {u, v, birth, pin, stem} = point
        point.x = cx + ax*u + bx*v
        point.y = cy + ay*u + by*v
        pin.setAttribute("transform", translate(point.x, point.y - depth(birth)*lift))
        stem.setAttribute("d", `M${point.x} ${point.y}v${-lift}`)
        labels.reserve(point.x, point.y - depth(birth)*lift)
      }
      const atX = (x: number, i: number) => x + (ordered ? 0 : (offsets.get(i) ?? 0) * (x > cx ? -1 : 1))
      for (const {pin, point, i} of actions) {
        const x = atX(point.x, i), y = point.y - depth(i)*lift
        labels.reserve(x, y)
        pin.setAttribute("transform", translate(x, y))
      }
      const target = points.get(focus) ?? points.get("claim")!
      labels.place(target.label, target.x, target.y - depth(target.birth)*lift, true)
      for (const point of points.values()) {
        if (point !== target) labels.place(point.label, point.x, point.y - depth(point.birth)*lift, false)
      }
      const ribbons: Ribbon[] = []
      const lit: Ribbon[] = []
      for (const {a,b,line,at,rgb} of lines) {
        const y1 = a.y - depth(a.birth)*lift
        const y2 = b.y - depth(at)*lift
        const x2 = atX(b.x, at)
        const dx = x2 - a.x, dy = y2 - y1
        const side = b.v < a.v ? 1 : -1
        const bend = side * Math.min(0.17, 52 / Math.max(1, Math.hypot(dx, dy)))
        const mx = (a.x + x2)/2 - 2*dy*bend, my = (y1 + y2)/2 + 2*dx*bend
        line.setAttribute("d", `M${a.x} ${y1} Q${mx} ${my} ${x2} ${y2}`)
        if (at > cursor) continue
        const ribbon: Ribbon = {ends: [a.x, y1, x2, y2], colour: [rgb[0],rgb[1],rgb[2],bend*Math.hypot(dx,dy)]}
        if (line.classList.contains("cm-lit")) lit.push(ribbon)
        else ribbons.push(ribbon)
      }
      view = {
        width, height, basis: [ax,ay,bx,by], lift, cursor: z, seed, light, ribbons: lit.concat(ribbons), lit: lit.length,
        focus: [selectedRow ? atX(target.x, cursor) : target.x, target.y - depth(selectedRow ? cursor : target.birth)*lift],
        pulse: wave.progress,
      }
      moveSlice(z)
      for (const btn of scales) btn.setAttribute("aria-pressed", String((btn.dataset.scale === "order") === ordered))
      root.querySelector("[data-angles]")!.textContent = Math.round(yaw/radians) + "° / " + Math.round(pitch/radians) + "°"
      root.querySelector(".cm-spread output")!.textContent = spread.value + "%"
      nudge?.()
    }
    return selected
  }

  function rotate(dx: number, dy: number) {
    yaw = (yaw + dx) % (Math.PI * 2)
    pitch = clamp(pitch + dy, 0.15, Math.PI/2)
    draw()
  }
  function reset() {
    pulse?.cancel()
    wave.progress = 1
    ordered = false
    light.fill(-1000)
    spread.value = "70"
    yaw = (14 + seed*12) * radians
    pitch = 30 * radians
    draw()
  }
  let drag: {x: number; y: number; pick?: HTMLElement; scrub?: boolean} | undefined
  const events = new AbortController()
  const options = {signal: events.signal}
  function hit(e: PointerEvent) {
    const el = (e.target as Element).closest<SVGElement>("[data-pick],[data-action]")
    if (!el) return
    if (el.dataset.action) return rows[Number(el.dataset.action)]
    return root.querySelector<HTMLElement>('[data-node="' + el.dataset.pick + '"]')!
  }
  stage.addEventListener("pointerdown", e => {
    if (!e.isPrimary || e.button !== 0) return
    tooltip.hidden = true
    stage.setPointerCapture(e.pointerId)
    drag = {x: e.clientX, y: e.clientY, pick: hit(e), scrub: !!(e.target as Element).closest(".cm-axis")}
    if (drag.scrub) scrub(e.clientY - stage.getBoundingClientRect().top)
  }, options)
  stage.addEventListener("pointermove", e => {
    if (!drag || !stage.hasPointerCapture(e.pointerId)) {
      if (e.pointerType !== "mouse") return
      const box = stage.getBoundingClientRect()
      light[0] = e.clientX - box.left
      light[1] = e.clientY - box.top
      nudge?.()
      const pick = hit(e)
      tooltip.hidden = !pick
      if (pick) {
        const timestamp = pick.querySelector("time")?.textContent
        tooltip.textContent = pick.querySelector("b")!.textContent + " · " + pick.title + (timestamp ? " · " + timestamp + " UTC" : "")
        tooltip.style.left = clamp(light[0] + 16, 0, box.width - tooltip.offsetWidth) + "px"
        tooltip.style.top = (light[1] < tooltip.offsetHeight + 18 ? light[1] + 16 : light[1] - tooltip.offsetHeight - 16) + "px"
      }
      return
    }
    if (drag.scrub) return scrub(e.clientY - stage.getBoundingClientRect().top)
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y
    if (drag.pick && Math.hypot(dx, dy) < 4) return
    drag = {x: e.clientX, y: e.clientY}
    rotate(dx * 0.008, -dy * 0.006)
  }, options)
  stage.addEventListener("pointerleave", () => {
    tooltip.hidden = true
    light.fill(-1000)
    nudge?.()
  }, options)
  stage.addEventListener("pointerup", () => { drag?.pick?.click(); drag = undefined }, options)
  stage.addEventListener("lostpointercapture", () => { drag = undefined }, options)
  stage.addEventListener("keydown", e => {
    const arrow = {ArrowRight: [1,0], ArrowLeft: [-1,0], ArrowUp: [0,1], ArrowDown: [0,-1]}[e.key]
    if (!arrow) return
    e.preventDefault()
    rotate(arrow[0]*0.2, arrow[1]*0.1)
  }, options)
  for (const btn of scales) btn.addEventListener("click", () => {
    pulse?.cancel()
    wave.progress = 1
    ordered = btn.dataset.scale === "order"
    draw()
  }, options)
  spread.addEventListener("input", () => draw(), options)
  root.querySelector("[data-reset]")!.addEventListener("click", reset, options)
  const selected = update(rows)
  reset()
  const observer = new ResizeObserver(() => draw())
  observer.observe(stage)
  island.mount()
  return {
    selected, update, pause: island.pause, resume: island.resume,
    focus(id: string, from = "", index: number, isEvent: boolean) {
      const start = view?.cursor
      const changed = id !== focus || from !== origin || index !== cursor
      focus = id
      origin = from
      cursor = index
      selectedRow = isEvent
      highlight()
      draw()
      if (changed) trace(start ?? view.cursor)
    },
    destroy() { pulse?.cancel(); observer.disconnect(); events.abort(); island.destroy() },
  }
}
