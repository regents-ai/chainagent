import {route, station} from "./branch_map"
import {add} from "./graph_views"
import type {Place} from "./semantic_map"
import {clamp} from "../telemetry/palette"

type Verdict = "accurate" | "inaccurate" | "neutral" | "after_result"
type Decision = {previous: number; yes: number; reason: string; verdict?: Verdict | null; after_result?: boolean}
type Agent = {
  key: string; opening: number; yes: number | null
  brier?: number | null; right_call?: boolean | null
  changes: Record<string, Decision>
}
export type Forecast = {
  key: string; agents: Agent[]; result: string | null
  closed?: boolean; closes_on?: string | null; status?: string
  result_url?: string | null; result_at?: string | null
  stream: {history: [number, number][]; parent: string; value: string; at: string; href: string; closed?: boolean} | null
}
type Note = {id: string; parent: string; label: string; points: number}
type Scenario = {impacts: Record<string, number>; weights: Record<string, number>; notes: Note[]}
type Pixel = {x: number; y: number}
type Position = Pixel & {depth: number}
type Leaf = Position & {
  id: string; parent: Place; note?: Note; label: string; factor: string
  original?: number; weighted: number; weight: number; hub?: Pixel
  verdict?: Verdict | null
}

const round = (n: number) => Math.round(n * 10) / 10
const signed = (n: number) => (n > 0 ? "+" : "") + round(n)
const pts = (n: number) => signed(n) + (Math.abs(n) === 1 ? " pt" : " pts")
const tone = (n: number) => n > 0 ? "rd-up" : n < 0 ? "rd-down" : ""
const name = (agent: Agent) => agent.key === "direct" ? "Direct" : "Context"
const label = (s: string, size: number) => s.length > size ? s.slice(0, size - 1) + "…" : s
const translate = (p: Pixel) => "translate(" + p.x + " " + p.y + ")"
const empty = (): Scenario => ({impacts: {}, weights: {}, notes: []})
const levelOf = (leaf: Leaf) => leaf.original ? leaf.weight : leaf.weighted
const edits = (scenario: Scenario) => scenario.notes.length + Object.keys(scenario.weights).length + Object.keys(scenario.impacts).length
const read = (key: string): Scenario => {
  try { return {...empty(), ...JSON.parse(sessionStorage.getItem(key) || "null")} }
  catch { return empty() }
}
function decision(point: Place, agent: Agent) {
  if (point.group !== "report") return
  for (const source of point.sources || []) {
    if (source.id && agent.changes[source.id]) return agent.changes[source.id]
  }
}

function verdictOf(change: Decision | undefined, result: string | null): Verdict | null {
  if (!change || (result !== "yes" && result !== "no")) return null
  if (change.verdict) return change.verdict
  if (change.after_result) return "after_result"
  const delta = change.yes - change.previous
  if (delta === 0) return "neutral"
  const target = result === "yes" ? 1 : -1
  return delta * target > 0 ? "accurate" : "inaccurate"
}

function verdictText(verdict: Verdict | null, result: string | null): string {
  if (!verdict) return ""
  if (verdict === "accurate") return result ? "Accurate · pointed to " + result.toUpperCase() : "Accurate"
  if (verdict === "inaccurate") return result ? "Missed · pointed away from " + result.toUpperCase() : "Missed"
  if (verdict === "after_result") return "After result · unscored"
  return "Neutral · unchanged"
}

function verdictClass(verdict: Verdict | null | undefined): string {
  if (verdict === "accurate") return " pt-accurate"
  if (verdict === "inaccurate") return " pt-inaccurate"
  if (verdict === "after_result") return " pt-post"
  return ""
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
      const verdict = verdictOf(change, forecast.result)
      title.className = verdict === "accurate" ? "rd-up" : verdict === "inaccurate" ? "rd-down" : tone(delta)
      const tag = verdict ? " · " + verdictText(verdict, forecast.result) : ""
      title.textContent += change.previous + "% → " + change.yes + "% Yes · " + pts(delta) + tag
      row.append(title, document.createTextNode(change.reason))
    } else {
      title.textContent += "No decision recorded"
      row.append(title)
    }
    target.append(row)
  }
}

function leaves(points: Place[], agent: Agent, scenario: Scenario, result: string | null, locked: boolean) {
  const branches = new Map<string, Leaf[]>()
  const counted = new Set<Decision>()
  for (const p of points) {
    const factor = p.factor || (p.personal ? "Private" : p.group === "market" ? "Markets" : "Background")
    const items = branches.get(factor) || []
    const change = decision(p, agent)
    const verdict = verdictOf(change, result)
    function insert(id: string, title: string, original?: number, note?: Note, itemVerdict?: Verdict | null) {
      const weight = !locked && original ? scenario.weights[id] ?? 1 : 1
      const impact = locked ? (original ?? 0) : (original ? round(original * weight) : scenario.impacts[id] ?? 0)
      items.push({id, parent: p, label: title, factor, note, original, weight,
        weighted: impact, verdict: itemVerdict, x: 0, y: 0, depth: 0})
    }
    insert(p.id, p.title, change && !counted.has(change) ? change.yes - change.previous : undefined, undefined, verdict)
    if (change) counted.add(change)
    if (!locked) {
      for (const note of scenario.notes) if (note.parent === p.id) insert(note.id, note.label, note.points, note)
    }
    branches.set(factor, items)
  }
  return [...branches.values()]
}

// Reports from the same publisher can feed more than one factor. Only share
// the publisher stop across adjacent tracks, so a fork never crosses a third.
function publisher(item: Leaf) {
  const source = item.parent.sources?.[0]
  const host = source?.domain?.replace(/^(?:www|investors?)\./, "")
  const by = source?.publisher
  return by && (!host || by.length < host.length) ? by : host || by || item.parent.kind
}

type Track = {items: Leaf[]; row: number; parent?: Leaf}
function tracks(branches: Leaf[][], capacity: number) {
  const rows: Track[] = []
  for (const branch of branches) {
    let track: Track | undefined
    for (const item of branch) {
      if (item.note) {
        rows.push({items: [item], row: rows.length, parent: branch.find(x => x.id === item.parent.id)})
        track = undefined
        continue
      }
      if (!track || track.items.length === capacity || publisher(track.items[0]) !== publisher(item)) {
        track = {items: [], row: rows.length}
        rows.push(track)
      }
      track.items.push(item)
    }
  }
  return rows
}

// A head-on orthographic view keeps the evidence on a legible grid. Turning
// the map reveals the date of each report on the third axis.
type Point = Pixel & {z: number}
function camera(w: number, h: number, yaw: number, pitch: number, zoom: number, focus: Point) {
  const cs = Math.cos(yaw), sn = Math.sin(yaw), ct = Math.cos(pitch), st = Math.sin(pitch)
  function project(p: Point) {
    const x = p.x - w / 2, y = p.y - h / 2
    const z = p.z * cs - x * sn
    return {x: x * cs + p.z * sn, y: y * ct - z * st, depth: y * st + z * ct}
  }
  const origin = project(focus)
  return (p: Point): Position => {
    const {x, y, depth} = project(p)
    // Leave a label's worth of space between rows as the planes turn.
    const screenY = clamp(h / 2 + y, Math.max(44, p.y - 15), Math.min(h - 38, p.y + 15))
    return {x: w / 2 + x * zoom - origin.x * (zoom - 1),
      y: screenY + (y - origin.y) * (zoom - 1), depth}
  }
}

function wire(layer: SVGElement, a: Pixel, b: Pixel, active: boolean, dotted = false, bend?: number) {
  const d = route(a.x, a.y, b.x, b.y, bend)
  const line = add(layer, "path", {d, class: "pt-wire" + (active ? " pt-trace" : "") + (dotted ? " pt-dashed" : "")})
  if (!active) layer.prepend(line)
}

function caption(layer: SVGElement, value: string, y: number, name: string) {
  return add(layer, "text", {y, "text-anchor": "middle", class: name}, value.toUpperCase())
}

function ring(g: SVGElement, mark: number, scale = 1) {
  const node = add(g, "g", {transform: "scale(" + scale + ")"})
  add(node, "path", {d: station, class: "pt-front"})
  if (mark) add(node, "path", {d: mark > 0 ? "M-3 0H3M0 -3V3" : "M-3 0H3", class: "pt-mark"})
}

function ticks(g: SVGElement, values: number[]) {
  for (const [i, v] of values.entries()) {
    add(g, "rect", {x: (i - (values.length - 1) / 2) * 6 - 2, y: 12, width: 4, height: 4,
      class: "pt-tick " + tone(v)})
  }
}

function junction(layer: SVGElement, at: Pixel, title: string, items: Leaf[], kind: "source" | "factor", hot: Leaf, room: number, resolved: boolean) {
  const accCount = resolved ? items.filter(item => item.verdict === "accurate").length : 0
  const missCount = resolved ? items.filter(item => item.verdict === "inaccurate").length : 0
  const jVerdict: Verdict | null = !resolved ? null
    : accCount > missCount ? "accurate"
    : missCount > accCount ? "inaccurate"
    : null
  const g = add(layer, "g", {
    transform: translate(at),
    class: "pt-junction pt-" + kind + (items.includes(hot) ? " pt-route" : "") + verdictClass(jVerdict),
  })
  // A publisher or total opens the selected report on that track. Otherwise
  // open its most recent contributor, just like selecting that station.
  const entry = items.find(item => item.parent === hot.parent) ||
    items.reduce((latest, item) => item.parent.index > latest.parent.index ? item : latest)
  g.dataset.inspect = entry.parent.id
  g.dataset.hint = title + " · View source · " + entry.parent.title
  add(g, "rect", {x: -room / 2, y: -42, width: room, height: 79, fill: "transparent"})
  const total = round(items.reduce((sum, item) => sum + item.weighted, 0))
  const scored = items.some(item => item.original !== undefined || item.weighted !== 0)
  ring(g, kind === "factor" ? total : 0, kind === "factor" ? 1.16 : .9)
  const chars = Math.max(6, Math.floor(room / (kind === "factor" ? 9.6 : 7.4)))
  const words = title.split(" ")
  if (title.length > chars && words.length > 1) {
    caption(g, label(words[0], chars), -31, "pt-name")
    caption(g, label(words.slice(1).join(" "), chars), -16, "pt-name")
  } else caption(g, label(title, chars), -16, "pt-name")
  ticks(g, items.map(item => item.weighted))
  const sourceMeta = resolved && (accCount > 0 || missCount > 0)
    ? "✓" + accCount + " ×" + missCount
    : "×" + items.length
  caption(g, kind === "source" ? sourceMeta : scored ? pts(total) : "Context", 31, "pt-meta")
}

function stationLabel(layer: SVGElement, item: Leaf, active: boolean, width: number, mobile: boolean, locked: boolean) {
  const g = add(layer, "g", {transform: translate(item), "data-leaf": item.id,
    class: "pt-leaf" + (active ? " pt-lit" : "") + (item.note ? " pt-added" : "") + (locked ? " pt-locked" : "") + verdictClass(item.verdict)})
  const day = item.parent.date?.slice(-5).replace("-", "/") || ""
  const baseMove = item.original === undefined && !item.weighted ? (item.parent.group === "report" ? "Unscored" : "Context") : pts(item.weighted)
  const move = item.verdict === "accurate" ? baseMove + " · Accurate"
    : item.verdict === "inaccurate" ? baseMove + " · Missed"
    : item.verdict === "after_result" ? "After close"
    : baseMove
  const multiplier = !locked && !item.original && item.weighted ? "Yours" : !locked && item.weight !== 1 ? item.weight + "×" : ""
  const info = item.note ? "Personal" : mobile ? publisher(item) : day
  const room = Math.max(7, Math.floor(width / (mobile ? 7 : 7.5)))
  const meta = [multiplier || (info && label(info, Math.max(3, room - move.length - 3))), move].filter(Boolean).join(" · ")
  add(g, "rect", {x: -width / 2, y: -42, width, height: 79, fill: "transparent"})
  ring(g, item.weighted, clamp(1 + item.depth * .001 + (item.weight - 1) * .18, .76, 1.4))
  // Text wraps once. The inspector, source sheet and hover retain the full headline.
  const words = item.label.split(/\s+/)
  let first = words.shift()!
  while (words.length && first.length + words[0].length < room) first += " " + words.shift()
  caption(g, label(first, room), words.length ? -30 : -16, "pt-title")
  if (words.length) caption(g, label(words.join(" "), room), -16, "pt-title")
  // Bars are a compact magnitude cue. Always print the exact point change.
  const tickVal = item.verdict === "accurate" ? 1 : item.verdict === "inaccurate" ? -1 : item.weighted
  ticks(g, Array(clamp(Math.round(Math.abs(item.weighted)), 1, 10)).fill(tickVal))
  caption(g, meta, 31, "pt-meta")
  g.dataset.hint = [item.label, day, publisher(item), move].filter(Boolean).join(" · ")
}

// Keep the actual price series separate from the report contributions.
function drawStream(svg: SVGSVGElement, links: SVGElement, stream: NonNullable<Forecast["stream"]>,
  outcome: Pixel, w: number, h: number, mobile: boolean) {
  const x = mobile ? 77 : w - 87, y = mobile ? 48 : h - 37
  if (!mobile) wire(links, outcome, {x: outcome.x, y: y - 18}, false, true)
  const link = add(svg, "a", {href: stream.href, class: "pt-stream", target: "_blank", rel: "noopener noreferrer"})
  const g = add(link, "g", {transform: translate({x, y})})
  const times = stream.history.map(([t]) => t)
  const price = stream.history.map(([, p]) => p)
  const start = times[0], span = Math.max(1, times[times.length - 1] - start)
  const lo = Math.min(...price), range = Math.max(1, Math.max(...price) - lo)
  const points = stream.history.map(([t, p]) => ({x: (t - start) / span * 106 - 53, y: -11 - (p - lo) / range * 15}))
  if (points.length > 1) add(g, "polyline", {points: points.map(p => p.x + "," + p.y).join(" "), class: "pt-wave"})
  for (const p of points) add(g, "rect", {x: p.x - 2, y: p.y - 2, width: 4, height: 4, class: "pt-tick"})
  const labelPrefix = stream.closed ? "Polymarket closed · " : "Polymarket "
  caption(g, labelPrefix + stream.value + " ↗", 6, "pt-market")
  caption(g, stream.at, 21, "pt-meta")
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
  let locked = false
  let scenario = empty()
  let yaw = 0, pitch = 0, zoom = 1
  let scene: Leaf[] = []
  let active: Leaf | undefined
  let magnet: {to: Leaf; at: Pixel} | undefined
  let drag: {x: number; y: number; pointer: number; moved: boolean; leaf?: Leaf; sign?: number; yaw: number; pitch: number} | undefined

  function save() {
    try {
      if (edits(scenario)) sessionStorage.setItem(key, JSON.stringify(scenario))
      else sessionStorage.removeItem(key)
    } catch { /* The current scene remains interactive with storage disabled. */ }
  }

  function home() { yaw = 0; pitch = 0; zoom = 1 }
  function controls(forecast: Forecast, agent: Agent, changed: boolean, adjustment: number, amount: number | null) {
    if (!active) return
    const hasChanges = !locked && edits(scenario) > 0
    for (const btn of tools.querySelectorAll<HTMLButtonElement>("[data-agent]")) {
      btn.setAttribute("aria-pressed", String(agent.key === btn.dataset.agent))
    }
    const insertGroup = tools.querySelector<HTMLElement>(".pt-insert")
    const adjustBar = tools.querySelector<HTMLElement>(".pt-adjust")
    const instructions = tools.querySelector<HTMLElement>(".pt-instructions")
    if (insertGroup) insertGroup.hidden = locked
    if (adjustBar) adjustBar.hidden = locked
    if (instructions) {
      if (forecast.result === "yes" || forecast.result === "no") {
        instructions.textContent = "Resolved " + forecast.result.toUpperCase() + " · Highlighting accurate vs missed sources · Click any node to inspect"
      } else if (locked) {
        instructions.textContent = "Event closed · Awaiting final result · Click any node to inspect"
      } else {
        instructions.textContent = "Drag background to rotate · Drag events ↑↓"
      }
    }
    if (!locked) {
      find("weight-name").textContent = active.label
      const scale = !!active.original
      find("weight-mode").textContent = scale ? "Weight" : "Your impact"
      weight.min = scale ? "0" : "-2"
      weight.value = String(levelOf(active))
      const result = scale ? active.weight.toFixed(1) + "× · " + pts(active.weighted)
        : active.weighted ? pts(active.weighted) + " on Yes" : "0 pts · ↑ for Yes, ↓ against"
      weight.setAttribute("aria-valuetext", result)
      find("weight-result").textContent = result
      find("edit-note").hidden = !active.note
      find("reset-tree").hidden = !hasChanges
      find("local").textContent = changed ? "This tab · " + pts(adjustment) + " vs " + name(agent) : "Personal edits stay in this tab"
    }
    const statusLabel = forecast.result
      ? "Resolved " + forecast.result.toUpperCase() + " · " + name(agent) + (amount === null ? "" : " " + amount + "% Yes")
      : locked
      ? "Closed · " + name(agent) + (amount === null ? " pending" : " " + amount + "% Yes")
      : (changed ? "Personal estimate" : name(agent)) +
        (amount === null ? " pending" : " " + amount + "% Yes, " + round(100 - amount) + "% No")
    find("tree-total").textContent = statusLabel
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
    locked = Boolean(forecast.closed || forecast.result)
    const resolved = forecast.result === "yes" || forecast.result === "no"
    const agent = forecast.agents.find(a => a.key === agentKey)!
    const branches = leaves(points, agent, scenario, forecast.result, locked)
    scene = branches.flat()
    const note = scene.find(x => x.id === selected && x.note && x.parent.id === current.id)
    active = note || scene.find(x => x.id === current.id)!
    const mobile = w < 640
    const sourceX = mobile ? 0 : clamp(w * .098, 70, 154)
    const exitX = mobile ? w - 13 : w - 122
    const factorX = mobile ? w * .695 : exitX - clamp(w * .226, 146, 308)
    const span = factorX - sourceX
    // Reserve two clear channels for elbows, outside the headline columns.
    const indent = mobile ? 0 : clamp(span * .16, 70, 115)
    const inset = mobile ? w * .174 : indent
    const lane = span - indent - inset
    const rows = tracks(branches, mobile ? 1 : Math.max(1, Math.floor(lane / 145)))
    root.style.setProperty("--pt-rows", String(rows.length))
    const start = mobile ? 144 : 55
    const end = h - 47
    const rowGap = Math.min(123, (end - start) / Math.max(1, rows.length - 1))
    const rowY = (i: number) => (start + end) / 2 + (i - (rows.length - 1) / 2) * rowGap
    const dated = [...new Set(points.map(p => p.date || ""))].sort()
    const extent = Math.min(176, w * .165, h * .45)
    const depth = (item: Leaf) => dated.length === 1 ? 0 : (dated.indexOf(item.parent.date || "") / (dated.length - 1) - .5) * extent
    const positions = new Map<Leaf, Point>()
    for (const {row, items, parent} of rows) {
      for (const [i, leaf] of items.entries()) {
        const x = parent && !mobile ? sourceX + indent : sourceX + indent + (i + .5) * lane / items.length
        positions.set(leaf, {x, y: rowY(row), z: depth(leaf) + (parent ? 18 : 0)})
      }
    }
    const project = camera(w, h, yaw, pitch, zoom, positions.get(active)!)
    for (const item of scene) {
      Object.assign(item, project(positions.get(item)!))
      if (!item.note) { item.parent.x = item.x; item.parent.y = item.y }
    }

    svg.setAttribute("viewBox", "0 0 " + w + " " + h)
    svg.replaceChildren()
    const links = add(svg, "g", {class: "pt-links"})
    const stops = add(svg, "g")
    const hot = magnet?.to || active
    const selectedParent = (leaf: Leaf) => leaf.parent.id === hot.parent.id
    const centers = branches.map(branch => {
      const inputs = branch.filter(item => !item.note)
      const center = positions.get(inputs[Math.floor(inputs.length / 2)])!
      return {x: factorX, y: center.y, z: center.z * .5}
    })
    // Keep space under the result for the separate price series.
    const hubs = centers.map(project)
    const middle = centers.reduce((best, hub, i) =>
      Math.abs(hub.y - h * .46) < Math.abs(centers[best].y - h * .46) ? i : best, 0)
    const outcome = mobile ? {x: exitX, y: 43} : {x: exitX, y: hubs[middle].y}
    const focus = branches.findIndex(items => items.includes(hot))
    const hubFor = new Map<string, Pixel>()
    const stepX = (exitX - factorX) * .59 / Math.max(hubs.length - 1 - middle, middle, 1)
    // Draw the outer branches first. Each joins its neighbor one stop
    // closer to the forecast. A dashed lane is context, never a change in Yes.
    for (const [i, items] of branches.entries()) {
      const hub = hubs[i]
      hubFor.set(items[0].factor, hub)
      const distance = Math.abs(i - middle)
      const context = items.every(x => x.original === undefined && !x.weighted)
      if (mobile) {
        const corner = 12
        const above = i ? hubs[i - 1].y - corner : outcome.y
        wire(links, hub, {x: exitX - corner, y: hub.y}, i === focus, context)
        add(links, "path", {d: "M" + (exitX - corner) + " " + hub.y + "l" + corner + " -" + corner +
          "V" + above, class: "pt-wire" + (i <= focus ? " pt-trace" : "")})
      } else {
        const startX = exitX - stepX * distance - 26
        const join = {x: startX, y: hub.y}
        const next = {x: distance ? startX + stepX : exitX, y: hubs[i + Math.sign(middle - i)].y}
        const lit = i >= Math.min(middle, focus) && i <= Math.max(middle, focus)
        wire(links, hub, join, i === focus, context)
        wire(links, join, next, lit, context && !lit, stepX / 2)
      }
      junction(stops, hub, items[0].factor, items, "factor", hot, mobile ? w * .32 : Math.min(2 * inset - 18, (exitX - factorX) * .75), false)
    }
    const sources: {at: Pixel; items: Leaf[]}[] = []
    for (const track of rows) {
      const {items, parent} = track
      const first = items[0]
      if (parent) {
        first.hub = parent
        if (mobile) {
          const x = Math.max(first.x, parent.x) + lane / 2 + 2
          add(links, "path", {class: "pt-wire pt-dashed" + (first === hot ? " pt-trace" : ""),
            d: "M" + first.x + " " + first.y + "H" + (x - 12) + "l12 -12V" + (parent.y + 12) + "l-12 -12H" + parent.x})
        } else wire(links, first, parent, first === hot, true, Math.abs(first.x - parent.x) * .68)
        continue
      }
      const hub = hubFor.get(first.factor)!
      const dotted = first.parent.group !== "report"
      const lit = items.some(selectedParent)
      if (!mobile) {
        const prior = sources.at(-1)
        const origin = prior && publisher(prior.items[0]) === publisher(first)
          ? prior
          : {at: project({...positions.get(first)!, x: sourceX, z: 0}), items: [] as Leaf[]}
        if (origin !== prior) sources.push(origin)
        origin.items.push(...items)
        wire(links, origin.at, first, lit, dotted, Math.min(indent, Math.abs(first.x - origin.at.x) * .53))
      } else wire(links, {x: 0, y: first.y}, first, lit, dotted)
      for (const [i, item] of items.entries()) {
        item.hub = items[i + 1] || hub
        const gap = Math.abs(item.hub.x - item.x)
        const turn = item.hub === hub ? Math.max(gap / 2, gap - inset) : gap / 2
        wire(links, item, item.hub, lit, dotted, turn)
      }
    }
    for (const source of sources) {
      junction(stops, source.at, publisher(source.items[0]), source.items, "source", hot, sourceX * 1.88, resolved)
    }
    for (const {items, parent} of rows) {
      for (const [i, leaf] of items.entries()) {
        const column = parent && !mobile ? indent * 2 : lane / items.length
        const before = items[i - 1]?.x ?? -Infinity
        const after = items[i + 1]?.x ?? Infinity
        const room = Math.max(48, Math.min(column * zoom, 377, after - leaf.x, leaf.x - before) - 19)
        stationLabel(stops, leaf, hot === leaf, room, mobile, locked)
      }
    }
    // Keep the outcome constant when Pulse filters hide part of a scenario.
    const full = points.length === all.length ? scene : leaves(all, agent, scenario, forecast.result, locked).flat()
    const adjustment = locked ? 0 : round(full.reduce((n, item) => n + item.weighted - (item.note ? 0 : item.original || 0), 0))
    const amount = agent.yes === null ? null : round(clamp(agent.yes + adjustment, 0, 100))
    const changed = !locked && full.some(item => item.note || item.weight !== 1 || (!item.original && item.weighted))
    const unseen = round((agent.yes ?? agent.opening) + adjustment - agent.opening - scene.reduce((n, item) => n + item.weighted, 0))
    const result = add(svg, "g", {class: "pt-outcome" + (resolved ? " pt-resolved" : ""), transform: translate(outcome)})
    ring(result, 0, 1.32)
    add(result, "rect", {x: -3, y: -3, width: 6, height: 6, class: "pt-tick"})
    const x = mobile ? -17 : 18
    const anchor = mobile ? "end" : "start"
    const yes = amount === null ? "Pending" : amount + "%"
    if (resolved) {
      add(result, "text", {x, y: -23, class: "pt-meta", "text-anchor": anchor}, "RESOLVED")
      add(result, "text", {x, y: 9, class: "pt-yes", "text-anchor": anchor}, forecast.result!.toUpperCase())
      const call = amount === null
        ? "No pre-close reading"
        : name(agent) + " " + amount + "%" + (agent.right_call === true ? " · Right" : agent.right_call === false ? " · Missed" : "")
      add(result, "text", {x, y: 26, class: "pt-factor", "text-anchor": anchor}, call)
      if (agent.brier !== null && agent.brier !== undefined) {
        add(result, "text", {x, y: mobile ? 40 : 44, class: "pt-meta", "text-anchor": anchor}, "Brier " + agent.brier)
      } else if (forecast.result_at) {
        add(result, "text", {x, y: mobile ? 40 : 44, class: "pt-meta", "text-anchor": anchor}, forecast.result_at)
      }
    } else if (locked) {
      add(result, "text", {x, y: -23, class: "pt-meta", "text-anchor": anchor}, "CLOSED · " + name(agent).toUpperCase())
      add(result, "text", {x, y: 9, class: "pt-yes", "text-anchor": anchor}, yes)
      add(result, "text", {x, y: 26, class: "pt-factor", "text-anchor": anchor}, "Awaiting result")
      if (amount !== null) {
        add(result, "text", {x, y: mobile ? 40 : 44, class: "pt-meta", "text-anchor": anchor}, "Frozen pre-close")
      }
    } else {
      add(result, "text", {x, y: -23, class: "pt-meta", "text-anchor": anchor},
        (changed ? "Scenario" : name(agent)).toUpperCase() + " · YES")
      add(result, "text", {x, y: 9, class: "pt-yes", "text-anchor": anchor}, yes)
      const noteText = forecast.result ? "Resolved " + forecast.result : amount === null ? "Awaiting agent" : (1000 - Math.round(amount * 10)) / 10 + "% NO"
      add(result, "text", {x, y: 26, class: "pt-factor", "text-anchor": anchor}, noteText)
      if (amount !== null) {
        const summary = changed ? name(agent) + " " + agent.yes + "%" : "Start " + agent.opening + "%"
        add(result, "text", {x, y: mobile ? 40 : 44, class: "pt-meta", "text-anchor": anchor}, summary)
        if (unseen) add(result, "text", {x, y: mobile ? 53 : 58, class: "pt-meta", "text-anchor": anchor}, "Other " + signed(unseen))
      }
    }
    if (forecast.stream) drawStream(svg, links, forecast.stream, outcome, w, h, mobile)
    if (!locked && drag?.leaf && drag.moved) {
      const metric = (active.original ? active.weight.toFixed(1) + "×" : "Yours") +
        " · " + pts(active.weighted) + (amount === null ? "" : " · " + yes + " Yes")
      const x = clamp(active.x, 119, w - 119)
      const y = clamp(active.y + (levelOf(drag.leaf) - levelOf(active)) * (active.original ? 90 : 45), 20, h - 20)
      const feedback = add(svg, "g", {class: "pt-feedback"})
      add(feedback, "path", {d: "M" + active.x + " " + active.y + "L" + x + " " + y})
      add(feedback, "rect", {x: x - 114, y: y - 16, width: 228, height: 32, rx: 4})
      add(feedback, "text", {x, y: y + 4, "text-anchor": "middle"}, metric)
    }
    if (!locked && magnet) {
      add(svg, "path", {class: "pt-snap", d: "M" + magnet.to.x + " " + magnet.to.y + "L" + magnet.at.x + " " + magnet.at.y})
      add(svg, "circle", {cx: magnet.at.x, cy: magnet.at.y, r: 8, class: "pt-root"})
    }
    controls(forecast, agent, changed, amount === null ? adjustment : round(amount - agent.yes!), amount)
  }

  function adjust(leaf: Leaf, next: number) {
    if (locked) return
    // A multiplier cannot move a zero. Let the reader set a signed personal
    // contribution without attributing a new position to either agent.
    const values = leaf.original ? scenario.weights : scenario.impacts
    const value = round(clamp(next, leaf.original ? 0 : -2, 2))
    if (value === (leaf.original ? 1 : 0)) delete values[leaf.id]
    else values[leaf.id] = value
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
    if (target.closest("a,[data-inspect]") || (!button && !svg.contains(target))) return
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
    if (drag.sign && !locked) {
      const rect = svg.getBoundingClientRect()
      const at = {x: e.clientX - rect.left, y: e.clientY - rect.top}
      let best = Infinity
      // Distance to the projected branch segment also catches drops between stations.
      for (const leaf of scene) {
        if (leaf.note || !leaf.hub) continue
        const dx = leaf.hub.x - leaf.x, dy = leaf.hub.y - leaf.y
        const t = clamp(((at.x - leaf.x) * dx + (at.y - leaf.y) * dy) / (dx * dx + dy * dy || 1), 0, .96)
        const point = Math.hypot(at.x - leaf.x, at.y - leaf.y)
        const line = Math.hypot(at.x - (leaf.x + t * dx), at.y - (leaf.y + t * dy))
        // On a shared horizontal track, snap to the closest station even
        // just before its center. The outgoing fork also accepts a drop.
        const distance = point < 45 ? point - 45 : "id" in leaf.hub ? point : line
        if (distance < best) { magnet = {to: leaf, at}; best = distance }
      }
      if (at.x < 0 || at.y < 0 || at.x > rect.width || at.y > rect.height) magnet = undefined
    } else if (drag.leaf && !locked) {
      return adjust(drag.leaf, levelOf(drag.leaf) - dy / (drag.leaf.original ? 90 : 45))
    } else {
      yaw = clamp(drag.yaw + dx * .006, -.55, .55)
      pitch = clamp(drag.pitch - dy * .004, -.31, .31)
    }
    redraw()
  }

  function up(e: PointerEvent) {
    if (!drag || e.pointerId !== drag.pointer) return
    const data = drag, target = magnet?.to
    drag = magnet = undefined
    if (e.type === "pointercancel") {
      if (data.leaf) adjust(data.leaf, levelOf(data.leaf))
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
  svg.addEventListener("click", e => {
    const id = (e.target as Element).closest<SVGGElement>("[data-inspect]")?.dataset.inspect
    const leaf = id && scene.find(x => x.id === id)
    if (leaf) {
      selected = leaf.id
      choose(leaf.parent, true)
    }
  }, options)
  svg.addEventListener("keydown", e => {
    if (tools.hidden || !active) return
    if (e.key === "ArrowUp" || e.key === "ArrowDown") {
      e.preventDefault()
      adjust(active, levelOf(active) + (e.key === "ArrowUp" ? .1 : -.1))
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
