import {add} from "./graph_views"
import type {Place} from "./semantic_map"
import {clamp} from "../telemetry/palette"

type Decision = {previous: number; yes: number; reason: string}
type Agent = {key: string; opening: number; yes: number | null; changes: Record<string, Decision>}
export type Forecast = {
  key: string; agents: Agent[]; result: string | null
  stream: {history: [number, number][]; parent: string; value: string; at: string; href: string} | null
}
type Note = {id: string; parent: string; label: string; points: number}
type Scenario = {weights: Record<string, number>; notes: Note[]}
type Pixel = {x: number; y: number}
type Position = Pixel & {depth: number}
type Leaf = Position & {
  id: string; parent: Place; note?: Note; label: string; factor: string
  original?: number; weighted: number; weight: number; hub?: Pixel
}

const round = (n: number) => Math.round(n * 10) / 10
const signed = (n: number) => (n > 0 ? "+" : "") + round(n)
const pts = (n: number) => signed(n) + (Math.abs(n) === 1 ? " pt" : " pts")
const tone = (n: number) => n > 0 ? "rd-up" : n < 0 ? "rd-down" : ""
const name = (agent: Agent) => agent.key === "direct" ? "Direct" : "Context"
const label = (s: string, size: number) => s.length > size ? s.slice(0, size - 1) + "…" : s
const translate = (p: Pixel) => "translate(" + p.x + " " + p.y + ")"
const empty = (): Scenario => ({weights: {}, notes: []})
const read = (key: string): Scenario => {
  try { return JSON.parse(sessionStorage.getItem(key) || "null") || empty() }
  catch { return empty() }
}
function decision(point: Place, agent: Agent) {
  if (point.group !== "report") return
  for (const source of point.sources || []) {
    if (source.id && agent.changes[source.id]) return agent.changes[source.id]
  }
}

export function explain(target: HTMLElement, forecast: Forecast | undefined, point: Place) {
  if (!forecast || point.group !== "report") return
  for (const agent of forecast.agents) {
    const change = decision(point, agent)
    const row = document.createElement("div")
    row.className = "pt-reason"
    const title = document.createElement("strong")
    title.textContent = name(agent) + " · "
    if (change) {
      const delta = change.yes - change.previous
      title.className = tone(delta)
      title.textContent += change.previous + "% → " + change.yes + "% Yes · " + pts(delta)
      row.append(title, document.createTextNode(change.reason))
    } else {
      title.textContent += "No decision recorded"
      row.append(title)
    }
    target.append(row)
  }
}

function leaves(points: Place[], agent: Agent, scenario: Scenario) {
  const branches = new Map<string, Leaf[]>()
  const counted = new Set<Decision>()
  for (const p of points) {
    const factor = p.factor || (p.personal ? "Private" : p.group === "market" ? "Markets" : "Background")
    const items = branches.get(factor) || []
    const change = decision(p, agent)
    function insert(id: string, title: string, original?: number, note?: Note) {
      const weight = scenario.weights[id] ?? 1
      items.push({id, parent: p, label: title, factor, note, original, weight,
        weighted: round((original || 0) * weight), x: 0, y: 0, depth: 0})
    }
    insert(p.id, p.title, change && !counted.has(change) ? change.yes - change.previous : undefined)
    if (change) counted.add(change)
    for (const note of scenario.notes) if (note.parent === p.id) insert(note.id, note.label, note.points, note)
    branches.set(factor, items)
  }
  return [...branches.values()]
}

// X runs from evidence through factor to question. Y separates siblings.
// Z follows event time. Orbit all three axes around the middle of the tree
// before perspective division. Place labels in screen space so they stay upright.
function camera(w: number, h: number, yaw: number, pitch: number, zoom: number, focus: Pixel) {
  const cs = Math.cos(yaw), sn = Math.sin(yaw), ct = Math.cos(pitch), st = Math.sin(pitch)
  const lens = Math.max(w, h) * 2.4
  return (u: number, v: number, z: number): Position => {
    const x = (u - .5) * w, y = (v - .5) * h
    const t = z * cs - x * sn
    const depth = y * st + t * ct
    const k = lens / (lens - depth)
    return {x: w / 2 + ((x * cs + z * sn) * k - focus.x) * zoom,
      y: h / 2 + ((y * ct - t * st) * k - focus.y) * zoom, depth}
  }
}

function wire(parent: SVGElement, a: Pixel, b: Pixel, value: number, active: boolean, dotted = false) {
  const dx = (b.x - a.x) * .46
  const d = "M" + a.x + " " + a.y + " C" + (a.x + dx) + " " + a.y + " " + (b.x - dx) + " " + b.y + " " + b.x + " " + b.y
  const g = add(parent, "g", {class: "pt-wire " + tone(value) + (active ? " pt-lit" : "")})
  add(g, "path", {d, class: "pt-halo"})
  const link = add(g, "path", {d, class: dotted ? "pt-dashed" : active ? "bm-trace" : "pt-line"})
  link.setAttribute("stroke-width", String(1.15 + Math.min(3, Math.sqrt(Math.abs(value)) * .48)))
  if (!dotted && (active || value)) add(g, "path", {d, class: "pt-flow"})
}

function station(layer: SVGElement, item: Leaf, active: boolean, w: number, compact: boolean) {
  const g = add(layer, "g", {transform: translate(item), "data-leaf": item.id,
    class: "pt-leaf " + tone(item.weighted) + (active ? " pt-lit" : "") + (item.note ? " pt-added" : "")})
  const size = clamp(5.7 + item.depth * .011 + item.weight * 3.4, 4.5, 16)
  const span = clamp(item.x - 31, 44, Math.max(110, w * .35))
  const day = item.parent.date?.slice(5) || ""
  const info = item.note ? "Personal" : item.parent.feed ? "Feed " + day : day
  const move = item.original === undefined ? (item.parent.group === "report" ? "Unscored" : "Context") : pts(item.weighted)
  const by = item.parent.sources?.[0]?.publisher || item.parent.sources?.[0]?.domain || ""
  const multiplier = item.weight !== 1 ? item.weight + "×" : ""
  const room = Math.floor(span / 6.75) - (info + multiplier + move).length - (multiplier ? 9 : 6)
  const meta = [info, room > 5 && !item.note && label(by, room), multiplier, move].filter(Boolean).join(" · ")
  add(g, "rect", {x: -span - 10, y: -19, width: span + 25, height: 38, fill: "transparent"})
  if (active) add(g, "circle", {r: size + 7, class: "pt-aura"})
  const node = add(g, "g", {transform: "scale(" + size / 10 + ")"})
  const shape = item.note ? "M0 -11L11 0 0 11 -11 0Z" : "M0 -11L9.5 -5.5V5.5L0 11 -9.5 5.5V-5.5Z"
  add(node, "path", {d: shape, class: "pt-base", transform: "translate(1.5 3)"})
  add(node, "path", {d: shape, class: "pt-front"})
  if (item.original !== undefined && item.weighted) {
    add(node, "path", {d: item.weighted > 0 ? "M-4 0H4M0 -4V4" : "M-4 0H4", class: "pt-mark"})
  } else add(node, "circle", {r: 2.1, class: "pt-dot"})
  add(g, "text", {x: -19, y: -3, "text-anchor": "end", class: "pt-title"}, label(item.label, Math.max(6, Math.floor(span / (compact ? 6.3 : 7.3)))))
  add(g, "text", {x: -19, y: 12, "text-anchor": "end", class: "pt-meta"}, compact ? [multiplier, move].filter(Boolean).join(" · ") : meta)
  g.dataset.hint = item.label + " · " + move
}

// The market is a separate time series. Its prices are never agent deltas.
function drawStream(svg: SVGSVGElement, links: SVGElement, stream: NonNullable<Forecast["stream"]>,
  outcome: Pixel, scene: Leaf[], w: number, h: number, compact: boolean) {
  const x = compact ? w / 2 : Math.min(w - 95, w * .84), y = compact ? h - 29 : h - 48
  const source = scene.find(item => item.id === stream.parent)
  const anchor = source?.hub || outcome
  const end = {x: x - 53, y: y - 18}
  if (!compact) wire(links, anchor, end, 0, false, true)
  const link = add(svg, "a", {href: stream.href, class: "pt-stream", target: "_blank", rel: "noopener noreferrer"})
  const g = add(link, "g", {transform: translate({x, y})})
  const times = stream.history.map(([t]) => t)
  const price = stream.history.map(([, p]) => p)
  const start = times[0], span = Math.max(1, times[times.length - 1] - start)
  const lo = Math.min(...price), range = Math.max(1, Math.max(...price) - lo)
  const points = stream.history.map(([t, p]) => ({x: (t - start) / span * 106 - 53, y: -11 - (p - lo) / range * 15}))
  if (points.length > 1) add(g, "polyline", {points: points.map(p => p.x + "," + p.y).join(" "), class: "pt-wave"})
  for (const p of points) add(g, "circle", {cx: p.x, cy: p.y, r: p === points.at(-1) ? 3.5 : 1.9, class: "pt-dot"})
  add(g, "text", {"text-anchor": "middle", y: 6, class: "pt-factor"}, "Polymarket · " + stream.value + " ↗")
  add(g, "text", {"text-anchor": "middle", y: 20, class: "pt-meta"}, stream.at)
}

// Give each event a sight line back to the oldest plane. The length and
// direction come from the same camera and date as the actual report.
function depthLines(svg: SVGSVGElement, scene: Leaf[], positions: {x: number; y: number; z: number}[],
  project: ReturnType<typeof camera>, back: number) {
  const plane = add(svg, "g", {class: "pt-depth"})
  scene.forEach((leaf, index) => {
    if (leaf.note) return
    const pos = positions[index]
    const offset = leaf.y - project(pos.x, pos.y, pos.z).y
    const from = project(pos.x, pos.y, back)
    from.y += offset
    const flat = leaf
    add(plane, "line", {x1: from.x, y1: from.y, x2: flat.x, y2: flat.y})
    for (let z = back; z < pos.z; z += 26) {
      const p = project(pos.x, pos.y, z)
      add(plane, "circle", {cx: p.x, cy: p.y + offset, r: z === back ? 3.3 : 1})
    }
  })
}

export function mountTree(root: HTMLElement, svg: SVGSVGElement, signal: AbortSignal,
  redraw: () => void, choose: (point: Place, open: boolean) => void) {
  const tools = root.querySelector<HTMLElement>("[data-tree-tools]")!
  const find = <T extends HTMLElement = HTMLElement>(key: string) => tools.querySelector<T>("[data-" + key + "]")!
  const dialog = find<HTMLDialogElement>("node-dialog")
  const form = dialog.querySelector("form")!
  const field = (key: string) => form.elements.namedItem(key) as HTMLInputElement
  const weight = find<HTMLInputElement>("weight")
  const options = {signal}
  let key = "", agentKey = "direct", selected = "", editing = "", sign = 1
  let scenario = empty()
  let yaw = -.38, pitch = .135, zoom = 1
  let scene: Leaf[] = []
  let active: Leaf | undefined
  let magnet: {to: Leaf; at: Pixel} | undefined
  let drag: {x: number; y: number; pointer: number; moved: boolean; leaf?: Leaf; sign?: number; yaw: number; pitch: number} | undefined

  function save() {
    try {
      if (scenario.notes.length || Object.keys(scenario.weights).length) sessionStorage.setItem(key, JSON.stringify(scenario))
      else sessionStorage.removeItem(key)
    } catch { /* The current scene remains interactive with storage disabled. */ }
  }

  function home() { yaw = -.38; pitch = .135; zoom = 1 }
  function controls(agent: Agent, changed: boolean, adjustment: number, amount: number | null) {
    if (!active) return
    const hasChanges = scenario.notes.length > 0 || Object.keys(scenario.weights).length > 0
    for (const btn of tools.querySelectorAll<HTMLButtonElement>("[data-agent]")) {
      btn.setAttribute("aria-pressed", String(agent.key === btn.dataset.agent))
    }
    find("weight-name").textContent = active.label
    weight.value = String(active.weight)
    weight.disabled = !active.original
    find("weight-result").textContent = active.original === undefined
      ? (active.parent.group === "report" ? "No decision yet" : "Context only")
      : active.weight.toFixed(1) + "× · " + pts(active.weighted)
    find("edit-note").hidden = !active.note
    find("reset-tree").hidden = !hasChanges
    find("local").textContent = changed ? "This tab · " + pts(adjustment) + " vs " + name(agent) : "Personal edits stay in this tab"
    find("tree-total").textContent = (changed ? "Personal estimate" : name(agent)) +
      (amount === null ? " pending" : " " + amount + "% Yes, " + round(100 - amount) + "% No")
  }

  function draw(forecast: Forecast, points: Place[], all: Place[], current: Place, w: number, h: number) {
    const next = "chainagent.scenario." + forecast.key
    if (key !== next) {
      dialog.close()
      key = next
      scenario = read(key)
      selected = ""
      drag = magnet = undefined
      home()
    }
    const agent = forecast.agents.find(a => a.key === agentKey)!
    const branches = leaves(points, agent, scenario)
    scene = branches.flat()
    root.style.setProperty("--pt-rows", String(scene.length))
    const note = scene.find(x => x.id === selected && x.note && x.parent.id === current.id)
    active = note || scene.find(x => x.id === current.id)!
    const compact = w < 590
    const margin = 37
    const start = compact ? 96 : margin
    const bottom = forecast.stream && compact ? 76 : margin
    const gap = (h - start - bottom) / Math.max(scene.length - 1, 1)
    const dated = [...new Set(points.map(p => p.date || ""))].sort()
    const extent = Math.min(260, w * .29, h * .66)
    const depth = (p: Place) => (dated.indexOf(p.date || "") / Math.max(dated.length - 1, 1) - .5) * extent
    const base = camera(w, h, yaw, pitch, 1, {x: 0, y: 0})
    const positions = scene.map((item, i) => {
      const x = compact ? .49 : .345 + .043 * Math.sin(i * 1.71) + (item.note ? -.044 : 0)
      const y = (start + (scene.length === 1 ? gap / 2 : gap * i)) / h
      return {x, y, z: depth(item.parent) + (item.note ? 28 : 0)}
    })
    const origin = positions[scene.indexOf(active)]
    const center = base(origin.x, origin.y, origin.z)
    const focus = {x: (center.x - w / 2) * (1 - 1 / zoom), y: (center.y - h / 2) * (1 - 1 / zoom)}
    const project = camera(w, h, yaw, pitch, zoom, focus)
    // Give projected labels a minimum separation, even when two dates
    // line up in the camera. Leave space for the outcome on narrow screens.
    const top = compact ? 93 : 38, end = h - (compact && forecast.stream ? 72 : 25)
    const spacing = Math.min(40, (end - top) / Math.max(1, scene.length - 1))
    scene.forEach((item, i) => {
      const p = positions[i]
      Object.assign(item, project(p.x, p.y, p.z))
      if (zoom <= 1) {
        const minY = i ? scene[i - 1].y + spacing : top
        item.y = clamp(item.y, minY, end - spacing * (scene.length - i - 1))
      }
      if (!item.note) { item.parent.x = item.x; item.parent.y = item.y }
    })
    svg.setAttribute("viewBox", "0 0 " + w + " " + h)
    svg.replaceChildren()
    if (!compact) depthLines(svg, scene, positions, project, -extent * .68)
    const links = add(svg, "g", {class: "bm-links pt-links"})
    const hubs = add(svg, "g", {class: "pt-hubs"})
    const outcome = project(compact ? .78 : .805, compact ? 46 / h : .48, 15)
    if (compact && zoom <= 1) outcome.y = 43
    // Keep the outcome constant when Pulse filters hide part of a scenario.
    const full = points.length === all.length ? scene : leaves(all, agent, scenario).flat()
    const adjustment = round(full.reduce((n, item) => n + item.weighted - (item.note ? 0 : item.original || 0), 0))
    const amount = agent.yes === null ? null : round(clamp(agent.yes + adjustment, 0, 100))
    const changed = full.some(item => item.note || item.weight !== 1)
    const unseen = round((agent.yes ?? agent.opening) + adjustment - agent.opening - scene.reduce((n, item) => n + item.weighted, 0))
    const hot = magnet?.to || active
    const hubGap = Math.min(47, (end - top) / Math.max(1, branches.length - 1))
    let previousHub = top - hubGap
    for (const [i, branch] of branches.entries()) {
      const total = round(branch.reduce((n, item) => n + item.weighted, 0))
      const avg = branch.reduce((s, x) => s + positions[scene.indexOf(x)].y, 0) / branch.length
      const z = branch.reduce((s, x) => s + depth(x.parent), 0) / branch.length
      const hub = project(compact ? .75 : .574 + .05 * Math.sin(2.3 * i), compact ? avg : .5 + (avg - .5) * .94, z * .54)
      if (zoom <= 1) {
        const row = branch.reduce((sum, leaf) => sum + leaf.y, 0) / branch.length
        hub.y = clamp((hub.y + row) / 2, previousHub + hubGap, end - hubGap * (branches.length - i - 1))
        previousHub = hub.y
      }
      const lit = branch.includes(hot)
      const ctx = branch.every(item => item.original === undefined)
      wire(links, hub, outcome, total, lit, ctx)
      for (const item of branch) {
        const target = item.note ? branch.find(x => x.id === item.parent.id)! : hub
        item.hub = target
        wire(links, item, target, item.weighted, item === hot || hot.note?.parent === item.id, item.original === undefined)
      }
      const g = add(hubs, "g", {class: "pt-hub " + tone(total) + (lit ? " pt-lit" : ""), transform: translate(hub)})
      add(g, "path", {d: "M-6 0L0 -6 6 0 0 6Z", class: "pt-front"})
      add(g, "text", {y: -12, "text-anchor": "middle", class: "pt-factor"}, branch[0].factor)
      add(g, "text", {y: 18, "text-anchor": "middle", class: "pt-meta"}, ctx ? "—" : pts(total))
    }
    if (!compact && zoom === 1) {
      add(svg, "text", {x: 15, y: 16, class: "pt-time"}, "DEPTH  /  NEWER TOWARD YOU")
    }
    const sorted = scene.slice().sort((a, b) => a.depth - b.depth)
    for (const item of sorted) station(svg, item, hot === item, w, compact)
    const result = add(svg, "g", {class: "pt-outcome", transform: translate(outcome)})
    add(result, "circle", {r: 14, class: "pt-aura"})
    add(result, "path", {d: "M0 -10L9 -5V5L0 10 -9 5V-5Z", class: "pt-root"})
    const x = compact ? -19 : 21
    const anchor = compact ? "end" : "start"
    const yes = amount === null ? "Pending" : amount + "%"
    add(result, "text", {x, y: -23, class: "pt-meta", "text-anchor": anchor},
      (changed ? "Scenario" : name(agent)) + " · Yes")
    add(result, "text", {x, y: 9, class: "pt-yes", "text-anchor": anchor}, yes)
    const noteText = forecast.result ? "Resolved " + forecast.result : amount === null ? "Awaiting agent" : (1000 - Math.round(amount * 10)) / 10 + "% No"
    add(result, "text", {x, y: 26, class: "pt-factor", "text-anchor": anchor}, noteText)
    if (amount !== null) {
      const summary = changed ? name(agent) + " " + agent.yes + "%" : "Start " + agent.opening + "%"
      add(result, "text", {x: compact ? x - 93 : x, y: compact ? 26 : 44, class: "pt-meta", "text-anchor": anchor}, summary)
      if (unseen) add(result, "text", {x: compact ? x - 93 : x, y: compact ? 9 : 58, class: "pt-meta", "text-anchor": anchor}, "Other " + signed(unseen))
    }
    if (forecast.stream) drawStream(svg, links, forecast.stream, outcome, scene, w, h, compact)
    if (magnet) {
      add(svg, "path", {class: "pt-snap", d: "M" + magnet.to.x + " " + magnet.to.y + "L" + magnet.at.x + " " + magnet.at.y})
      add(svg, "circle", {cx: magnet.at.x, cy: magnet.at.y, r: 8, class: "pt-root"})
    }
    controls(agent, changed, amount === null ? adjustment : round(amount - agent.yes!), amount)
    return [outcome, hot, ...scene.filter(x => x !== hot)].slice(0, 8).map((p, i) => [p.x, p.y, 1, i === 1 ? 1 : 0])
  }

  function adjust(leaf: Leaf, next: number) {
    if (!leaf.original) return
    const value = round(clamp(next, 0, 2))
    if (value === 1) delete scenario.weights[leaf.id]
    else scenario.weights[leaf.id] = value
    redraw()
  }

  function open(parent: Place, direction: number, note?: Note) {
    sign = direction
    editing = note?.id || ""
    find("node-heading").textContent = direction > 0 ? "+ For Yes · Personal node" : "− Against Yes · Personal node"
    field("parent").replaceChildren(...scene.filter(x => !x.note).map(x => new Option(x.label, x.id)))
    field("parent").value = parent.id
    field("label").value = note?.label || ""
    field("points").value = String(Math.abs(note?.points ?? 1))
    find("remove-node").hidden = !note
    find("save-node").textContent = note ? "Save change" : "Attach node"
    dialog.showModal()
    field("label").focus()
  }

  function remove() {
    scenario.notes = scenario.notes.filter(n => n.id !== editing)
    delete scenario.weights[editing]
    selected = ""
    dialog.close()
    save()
    redraw()
  }

  form.addEventListener("submit", e => {
    e.preventDefault()
    const parent = scene.find(item => item.id === field("parent").value)
    const title = field("label").value.trim()
    if (!parent || !title) return
    selected = editing || crypto.randomUUID()
    const note = {id: selected, label: title, points: sign * Number(field("points").value), parent: parent.id}
    scenario.notes = [...scenario.notes.filter(n => n.id !== editing), note]
    dialog.close()
    save()
    choose(parent.parent, false)
  }, options)
  find("remove-node").addEventListener("click", remove, options)
  find("cancel-node").addEventListener("click", () => dialog.close(), options)
  weight.addEventListener("input", () => { if (active) adjust(active, Number(weight.value)); save() }, options)
  tools.addEventListener("click", e => {
    const btn = (e.target as Element).closest("button")
    if (!btn || !active) return
    const d = btn.dataset
    if (d.agent) agentKey = d.agent
    else if (d.sign && e.detail === 0) return open(active.parent, Number(d.sign))
    else if ("editNote" in d && active.note) return open(active.parent, Math.sign(active.note.points), active.note)
    else if ("resetTree" in d) { scenario = empty(); selected = ""; save() }
    else if ("homeTree" in d) home()
    else return
    redraw()
  }, options)

  function down(e: PointerEvent) {
    if (tools.hidden || e.button !== 0 || drag) return
    const target = e.target as Element
    const button = target.closest<HTMLButtonElement>("[data-sign]")
    if (target.closest("a") || (!button && !svg.contains(target))) return
    e.preventDefault()
    const id = target.closest<SVGGElement>("[data-leaf]")?.dataset.leaf
    const leaf = scene.find(x => x.id === id)
    drag = {leaf, x: e.clientX, y: e.clientY, sign: Number(button?.dataset.sign) || undefined,
      pointer: e.pointerId, moved: false, yaw, pitch}
    const capture = button || svg
    capture.setPointerCapture(e.pointerId)
    if (leaf) {
      selected = leaf.id
      choose(leaf.parent, false)
    }
  }

  function move(e: PointerEvent) {
    if (!drag || drag.pointer !== e.pointerId) return
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y
    if (!drag.moved && Math.hypot(dx, dy) < 5) return
    drag.moved = true
    if (drag.sign) {
      const rect = svg.getBoundingClientRect()
      const at = {x: e.clientX - rect.left, y: e.clientY - rect.top}
      let best = Infinity
      // Distance to the projected branch segment also catches drops between stations.
      for (const leaf of scene) {
        if (leaf.note || !leaf.hub) continue
        const dx = leaf.hub.x - leaf.x, dy = leaf.hub.y - leaf.y
        const t = clamp(((at.x - leaf.x) * dx + (at.y - leaf.y) * dy) / (dx * dx + dy * dy || 1), 0, .96)
        const distance = Math.hypot(at.x - (leaf.x + t * dx), at.y - (leaf.y + t * dy))
        if (distance < best) { magnet = {to: leaf, at}; best = distance }
      }
      if (at.x < 0 || at.y < 0 || at.x > rect.width || at.y > rect.height) magnet = undefined
    } else if (drag.leaf) {
      return adjust(drag.leaf, drag.leaf.weight - dy / 90)
    } else {
      yaw = clamp(drag.yaw + dx * .006, -1.12, 1.12)
      pitch = clamp(drag.pitch - dy * .004, -.76, .76)
    }
    redraw()
  }

  function up(e: PointerEvent) {
    if (!drag || e.pointerId !== drag.pointer) return
    const data = drag, target = magnet?.to
    drag = magnet = undefined
    if (e.type === "pointercancel") {
      if (data.leaf) adjust(data.leaf, data.leaf.weight)
    } else if (data.sign) {
      if (target) open(target.parent, data.sign)
      else if (!data.moved && active) open(active.parent, data.sign)
    } else if (data.leaf && !data.moved) {
      const leaf = data.leaf
      if (leaf.note) open(leaf.parent, Math.sign(leaf.note.points), leaf.note)
      else choose(leaf.parent, true)
    } else save()
    redraw()
  }

  root.addEventListener("pointerdown", down, options)
  root.addEventListener("pointermove", move, options)
  root.addEventListener("pointerup", up, options)
  root.addEventListener("pointercancel", up, options)
  svg.addEventListener("keydown", e => {
    if (tools.hidden || !active) return
    if (e.key === "ArrowUp" || e.key === "ArrowDown") {
      e.preventDefault()
      adjust(active, active.weight + (e.key === "ArrowUp" ? .1 : -.1))
      save()
    }
  }, options)

  return {
    draw, home,
    show(on: boolean) {
      tools.hidden = !on
      root.toggleAttribute("data-tree", on)
      if (!on) dialog.close()
    },
    scale(value: number) { zoom = clamp(value, .7, 3); redraw() },
    magnify(factor: number) { zoom = clamp(zoom * factor, .7, 3); redraw() },
  }
}
