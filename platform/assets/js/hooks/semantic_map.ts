import {animate, type JSAnimation} from "animejs"
import {BASE, EASE_OUT, still} from "./motion/shared"
import {draftInspector} from "./draft_inspector"
import {branchPlan, drawBranches, drawHistory} from "./branch_map"
import {add, groupLabels, initialView, lighting, remember, views} from "./graph_views"
import {explain, mountTree, type Forecast} from "./forecast_tree"
import {clamp} from "../telemetry/palette"

type Reference = {
  id?: string
  code?: string; tone?: string; detail?: string; title: string; by: string; quote?: string
  status?: string; href?: string; url?: string; domain?: string
  published?: string; publisher?: string; excerpt?: string; unavailable?: boolean
}
type Step = {
  id: string
  kind: string
  group?: keyof typeof groupLabels
  title: string
  off?: boolean
  blocked?: boolean
  lane?: number
  date?: string
  sourceCount?: number
  sources?: Reference[]
  detail?: string
  tone?: string
  verdict?: string
  agent?: boolean
  personal?: boolean
  feed?: boolean
  factor?: string
  lead?: boolean
  featured?: boolean
  href?: string
}
type Link = {from: string; to: string; relation: string; leaving?: string; reaching?: string}
type Graph = {forecast?: Forecast; input?: string; points: Step[]; links: Link[]}
export type Place = Step & {row: number; index: number; x: number; y: number; links: Link[]}

function text(root: Element, tag: string, words: string, className = "") {
  const el = document.createElement(tag)
  el.textContent = words
  el.className = className
  root.append(el)
  return el
}
const short = (word: string, limit: number) => (word.length > limit ? word.slice(0, limit - 1) + "…" : word)
const number = (index: number) => String(index + 1).padStart(2, "0")
const relation = (link: Link) => link.leaving || link.relation.replaceAll("_", " ")

// Keep the chronology and each branch's position stable across every zoom level.
// The first continuation shares a track. A fork takes the next available track.
function layout(graph: Graph) {
  const nodes: Place[] = graph.points.map((point, index) => ({...point, index, x: 0, y: 0, row: 0, links: []}))
  const lookup = new Map(nodes.map((n) => [n.id, n]))
  for (const link of graph.links) {
    lookup.get(link.to)?.links.push(link)
    lookup.get(link.from)?.links.push(link)
  }
  const occupied: number[] = []
  let gap = 3
  for (const point of nodes) {
    const parent = point.links
      .filter((l) => l.to === point.id)
      .map((l) => lookup.get(l.from))
      .find((p) => p && p.index < point.index)
    const free = occupied.findIndex((i) => point.index - i > 2)
    point.row =
      point.lane ??
      (parent && occupied[parent.row] === parent.index ? parent.row : free >= 0 ? free : occupied.length)
    if (occupied[point.row] !== undefined) gap = Math.min(gap, point.index - occupied[point.row])
    occupied[point.row] = point.index
  }
  return {nodes, lookup, rows: occupied.length, gap}
}

export function mountMap(root: HTMLElement) {
  const find = <T extends Element = HTMLElement>(key: string) => root.querySelector<T>(`[data-${key}]`)!
  const svg = find<SVGSVGElement>("drawing")
  const overview = find<SVGSVGElement>("overview")
  const jump = find<HTMLSelectElement>("jump")
  const mini = root.hasAttribute("data-mini")
  const preview = root.hasAttribute("data-preview")
  const draft = root.hasAttribute("data-composer")
  const stage = root.querySelector<HTMLElement>(".graph-stage")
  const hero = root.hasAttribute("data-hero")
  const dialog = find<HTMLDialogElement>("source-dialog")
  let group: keyof typeof groupLabels = "report"
  const light = stage && lighting(hero ? root : stage)
  let view = stage ? initialView() : views[0]
  const branches = () => view === "branches"
  let rails: ReturnType<typeof branchPlan>
  let selectedRef: number | undefined
  const count = (p: Step) => p.sourceCount ?? p.sources?.length ?? 0
  const events = new AbortController()
  const options = {signal: events.signal}
  const inspectDraft = draft ? draftInspector(root, events.signal) : undefined
  let allPoints: Place[] = []
  let graph: Graph, plotted: ReturnType<typeof layout>
  let active: Place | undefined, serialized: string | undefined, chosen: string | undefined
  let w = 0,
    h = 0,
    scale = 1,
    panX = 0,
    panY = 0
  let transition: JSAnimation | undefined
  const tree = find("tree-tools") ? mountTree(root, svg, events.signal, render, (point, open) => {
    pick(point)
    if (open) showSources(point)
  }) : undefined
  const treeOn = () => Boolean(tree && branches() && graph?.forecast)
  const level = () => {
    const [, events, evidence] = scales()
    if (branches()) return scale >= evidence - 0.1 ? 2 : scale >= events - 0.08 ? 1 : 0
    if (scale >= evidence - Math.min(0.12, (evidence - events) / 2)) return 2
    return scale >= Math.min(events, 1.25) ? 1 : 0
  }
  const padding = () => hero && branches() ? Math.min(142, w / (2 * plotted.nodes.length)) : Math.min(100, w * 0.115)
  const span = () => Math.max(1, w - 2 * padding())
  const space = () => Math.min(122, Math.max(1, (h - 158) / Math.max(1, plotted.rows - 1)))
  const railWidth = () => Math.min(hero ? 340 : 230, span() / Math.max(1, rails.last))
  const railMargin = () => hero ? (railWidth() < 92 ? 96 : 152) : preview ? 108 : 140
  const railGap = () => Math.min(hero ? 85 : 114, Math.max(1, (h - railMargin()) / Math.max(1, rails.bottom - rails.top)))
  const stretch = () => branches() ? Math.min(scale, 205 / railGap()) : view === "orbit" ? scale : Math.min(1 + (scale - 1) * 0.21, Math.max(1, Math.min(145, (h - 158) / 2) / space()))
  const xAt = (i: number) =>
    plotted.nodes.length === 1 ? w / 2 : padding() + (span() * i) / (plotted.nodes.length - 1)
  const yAt = (r: number) => (r - (plotted.rows - 1) / 2) * space()
  const angle = (i: number) => (i / plotted.nodes.length - 0.25) * Math.PI * 2
  const radius = () => Math.min(h * 0.32, (h - 125) / 2)
  const xOf = (p: Place) => branches() ? w / 2 + (p.index - rails.last / 2) * railWidth() : view === "orbit" ? w / 2 + w * 0.346 * Math.cos(angle(p.index)) : xAt(p.index)
  const yOf = (p: Place) => {
    if (branches()) return (rails.rows[p.index] - rails.middle) * railGap()
    if (view === "orbit") return radius() * Math.sin(angle(p.index))
    if (view === "terrain") return (xAt(p.index) - w / 2) * Math.min(0.26, h / w * 0.37) +
      yAt(p.row) * 0.47 - Math.min(count(p), 5) * 7
    if (view === "spectrum") return -Math.min(1, count(p) / peak) * radius() * 0.82
    return yAt(p.row)
  }
  let peak = 1
  let route = root.dataset.route
  const maxScale = () => Math.max(4, scales()[2] * 1.4)
  const fitsLabels = () => plotted.nodes.length <= 4 && span() / Math.max(1, plotted.nodes.length - 1) >= 210
  const scales = () => {
    if (branches()) {
      const steps = Math.max(1.46, 134 / railWidth() / (draft ? 1 : plotted.gap), 98 / railGap())
      return [1, steps, Math.max(2.22, steps * 1.5, 174 / railGap())]
    }
    const length = plotted.nodes.length
    const gap = view === "circuit" ? plotted.gap : 1
    if (fitsLabels()) return [1, 1.08, 1.18]
    const step = Math.max(1.45, ((length - 1) * 116) / (gap * span()))
    return [1, step, Math.max(2.4, step * 1.65, 1 + (122 / space() - 1) / 0.21)]
  }
  const pos = (point: Place) => `translate(${point.x} ${point.y})`

  const category = (point: Place) =>
    point.feed ? "Public feed" : point.group ? groupLabels[point.group] : point.kind
  const linkTo = (point: Place) => route + "?node=" + encodeURIComponent(point.id) + "&graph=" + view

  function showSources(point: Place, ref?: number) {
    if (!dialog) return
    find("tip").hidden = true
    find("source-label").textContent = [category(point), point.factor, point.date].filter(Boolean).join(" · ")
    find("source-title").textContent = point.title
    find("source-detail").textContent = point.detail || ""
    const citations = find("citations")
    citations.replaceChildren()
    explain(citations, graph.forecast, point)
    const sources = point.sources || []
    for (const [i, source] of sources.entries()) {
      const entry = text(citations, "article", "")
      if (i === ref) entry.setAttribute("aria-current", "true")
      const label = source.publisher || source.by || "Source"
      text(entry, "small", [label, source.published].filter(Boolean).join(" · "))
      text(entry, "h3", source.title)
      if (source.quote) {
        text(entry, "q", source.quote)
        text(entry, "small", "Quote · " + (source.status || "unchecked"))
      } else if (source.excerpt) {
        text(entry, "p", source.excerpt)
        text(entry, "small", "Saved excerpt")
      } else if (source.unavailable) {
        text(entry, "p", "Preview unavailable. Open the original to read the source.")
      }
      const links = text(entry, "div", "")
      if (source.url) {
        const original = text(links, "a", "Open original ↗") as HTMLAnchorElement
        original.href = source.url
        original.target = "_blank"
        original.rel = "noopener noreferrer"
      }
      if (source.href) text(links, "a", "Source record →").setAttribute("href", source.href)
    }
    if (point.href) text(citations, "a", "Open referenced chain →").setAttribute("href", point.href)
    else if (!sources.length) text(citations, "p", "No source attached to this entry.")
    const chain = find("source-chain")
    chain.textContent = hero ? "View in chain →" : "Link to entry →"
    chain.hidden = Boolean(point.personal)
    if (point.personal) chain.removeAttribute("href")
    else chain.setAttribute("href", linkTo(point))
    if (!dialog.open) dialog.showModal()
    find("source-body").scrollTop = 0
    if (ref !== undefined) citations.children[ref]?.scrollIntoView({block: "nearest"})
  }

  dialog?.addEventListener("click", e => {
    const target = e.target as Element
    if (target === dialog || target.closest("[data-close-source]")) dialog.close()
  }, options)

  function inspect(point: Place, ref?: number) {
    active = point
    selectedRef = ref
    if (preview) {
      const caption = find("selection")
      const action = count(point) ? "View sources" : "View details"
      caption.textContent = hero ? action + " · " + point.title : number(point.index) + "   " + point.title
      if (hero) {
        for (const btn of root.querySelectorAll<HTMLElement>("[data-move]")) btn.hidden = plotted.nodes.length < 2
        svg.setAttribute("aria-label", point.title + ". Use left and right to select, Enter to inspect sources.")
      } else if (route) caption.setAttribute("href", linkTo(point))
    }
    if (mini) return
    jump.value = point.id
    for (const btn of root.querySelectorAll<HTMLButtonElement>("[data-move]")) {
      btn.disabled = !plotted.nodes[point.index + Number(btn.dataset.move)]
    }
    if (inspectDraft) return inspectDraft(point, ref)
    const editor = find("edit-step")
    if (editor) {
      editor.hidden = Boolean(point.personal || point.feed)
      editor.setAttribute("href", editor.dataset.editStep + "?show=timeline&node=" + encodeURIComponent(point.id))
    }
    const detail = find("reading")
    detail.replaceChildren()
    detail.scrollTop = 0
    find("position").textContent = category(point) + " · " + number(point.index) + " / " + plotted.nodes.length
    find("selection").textContent = `↓  ${number(point.index)}  ·  ${point.title}`
    const heading = text(
      detail,
      "small",
      (point.agent && !point.verdict ? "Agent · " : "") + point.kind + " · " + point.date,
    )
    heading.className = point.tone === "support" ? "rd-up" : point.tone === "dispute" ? "rd-down" : ""
    text(detail, "h3", point.title)
    explain(detail, graph.forecast, point)
    if (point.verdict) text(detail, "strong", point.verdict, heading.className)
    if (point.detail) text(detail, "p", point.detail)
    if (point.href) text(detail, "a", "Open referenced chain ↗").setAttribute("href", point.href)
    const sources = point.sources || []
    if (sources.length)
      text(detail, "small", point.verdict ? "Decision trail" : "Sources · " + sources.length, "sm-subhead")
    for (const source of sources) {
      const el = text(detail, source.href ? "a" : "div", "", "sm-ref")
      if (source.href) el.setAttribute("href", source.href)
      text(el, "small", source.by || "Source")
      text(el, "span", source.title + (source.href ? " ↗" : ""))
      if (source.quote) {
        text(el, "q", source.quote)
        text(el, "small", "Quote · " + (source.status || "unchecked"))
      }
    }
    if (!sources.length && !point.href) text(detail, "p", "No source attached to this entry.")
    for (const link of point.links) {
      const outgoing = link.from === point.id
      const other = plotted.lookup.get(outgoing ? link.to : link.from)
      if (other) {
        const button = text(detail, "button", "", "sm-ref")
        button.dataset.pick = other.id
        text(button, "small", outgoing ? "→ " + relation(link) : "← " + (link.reaching || relation(link)))
        text(button, "span", other.title)
      }
    }
    const node = encodeURIComponent(point.id)
    const permalink = find("permalink")
    permalink.hidden = Boolean(point.personal)
    if (point.personal) permalink.removeAttribute("href")
    else permalink.setAttribute("href", linkTo(point))
    const monitor = root.closest("article")?.querySelector("#chain-monitor-open")
    const selection = point.personal || point.feed || (point === plotted.nodes.at(-1) && !chosen) ? "" : "&node=" + node
    monitor?.setAttribute("href", root.dataset.route + "?show=monitor" + selection)
  }

  function style() {
    if (!stage) return
    root.dataset.graph = view
    root.querySelectorAll<HTMLElement>("[data-view]").forEach(button =>
      button.setAttribute("aria-pressed", String(button.dataset.view === view)))
    find("legend").textContent = {
      branches: "",
      circuit: "Time →  ·  Linked events",
      orbit: "Clockwise from 12  ·  Links cross the dial",
      terrain: "Time →  ·  Height by source count",
      spectrum: "Time →  ·  Bars by source count",
    }[view]
    if (root.dataset.draft) find("legend").textContent = "Select a node to exclude that step"
  }

  function render() {
    tree?.show(treeOn() && !!active)
    if (!w || !h || !active) return
    const {nodes, rows, lookup} = plotted
    if (tree && branches() && graph.forecast) {
      const sites = tree.draw(graph.forecast, nodes, hero ? allPoints : nodes, active, w, h)
      light?.plot({mode: views.indexOf(view), width: w, height: h, sites})
      return
    }
    const compact = mini && !preview
    const pad = compact ? 9 : padding()
    const tier = level()
    if (branches()) {
      const pitch = railWidth() * scale, dy = railGap() * stretch()
      const range = (rails.bottom - rails.top) * dy / 2
      const limitX = w * Math.max(0, scale - 1) / 2 + w * clamp(scale - 1, 0, 0.5)
      const limitY = scale <= 1 ? 0 : range + 40
      const centerX = w * (1 - scale) / 2
      panX = clamp(panX, centerX - limitX, centerX + limitX)
      panY = clamp(panY, -limitY, limitY)
      for (const p of nodes) {
        const single = hero && nodes.length === 1 && count(p)
        p.x = xOf(p) * scale + panX + (single && w >= 550 ? Math.min(180, w * 0.225) : 0)
        p.y = h / 2 + yOf(p) * stretch() + panY - (single && w < 550 ? 15 : 0)
      }
      svg.setAttribute("viewBox", "0 0 " + w + " " + h)
      svg.replaceChildren()
      drawBranches({svg, nodes, lookup, plan: rails, selected: active, ref: selectedRef, pitch, dy, tier, width: w, height: h, draft, preview, hero})
      light?.plot({mode: views.indexOf(view), width: w, height: h,
        sites: [active, ...nodes.filter(p => p !== active && p.x > 0 && p.x < w)].slice(0, 8)
          .map(p => [p.x, p.y, count(p), p === active ? 1 : 0])})
      if (!mini) {
        drawHistory(overview, nodes, active)
        markTier(tier)
      }
      return
    }
    const vertical = compact ? (h - (compact ? 16 : 55)) / Math.max(1, rows - 1) : space() * stretch()
    const range = view === "orbit" ? radius() * scale : ((rows - 1) * vertical) / 2
    panX = clamp(panX, w * (1 - scale), 0)
    const offset = tier === 2 ? -10 : 0
    const maxY = Math.max(0, range + (tier === 2 ? 66 : 60) - h / 2)
    panY = clamp(panY, -maxY, maxY)
    svg.setAttribute("viewBox", `0 0 ${w} ${h}`)
    svg.replaceChildren()
    const tracks = add(svg, "g", {class: "sm-tracks"})
    const routes = add(svg, "g", {class: "sm-routes"})
    const dots = add(svg, "g")
    const labels = add(svg, "g", {class: "sm-labels"})
    // Terrain and Spectrum share horizontal space, even across branches.
    const channel = (p: Place) => view === "circuit" ? p.row : 0
    const previous = new Map<number, number>()
    const next = new Map<number, number>()
    for (let i = nodes.length - 1; i >= 0; i--) {
      const p = nodes[i]
      p.x = compact
        ? pad + (w - 2 * pad) * (nodes.length === 1 ? 0.5 : i / (nodes.length - 1))
        : xOf(p) * scale + panX
      p.y = h / 2 + offset + panY + (compact ? vertical * p.row - range : yOf(p) * stretch())
      next.set(i, previous.get(channel(p)) ?? Infinity)
      previous.set(channel(p), p.x)
    }
    const visible = (p: Place) => p.x >= -130 && p.x <= w + 130 && p.y >= -140 && p.y < h + 50
    if (light) {
      const sites = [active, ...nodes.filter(p => p !== active && visible(p))].slice(0, 8)
      light.plot({mode: views.indexOf(view), width: w, height: h,
        sites: sites.map(p => [p.x, p.y, count(p), p === active ? 1 : 0])})
    }
    if (view === "orbit") {
      const dial = add(tracks, "g", {transform: "translate(" + (w / 2 * scale + panX) + " " + (h / 2 + offset + panY) + ")"})
      for (const size of [0.43, 0.87, 1, 1.12]) {
        add(dial, "ellipse", {rx: size * w * 0.346 * scale, ry: size * radius() * scale, "stroke-dasharray": size === 1 ? "none" : "1 5"})
      }
      for (let i = 0; i < 96; i++) {
        const theta = i * Math.PI / 48
        const x = Math.cos(theta) * w * 0.346 * scale, y = Math.sin(theta) * radius() * scale
        const tick = i % 8 === 0 ? 1.11 : 1.05
        add(dial, "line", {x1: x * 1.025, y1: y * 1.025, x2: x * tick, y2: y * tick})
      }
    }
    let lastTick = -999
    for (const p of nodes) {
      if (!visible(p)) continue
      if (view === "orbit") continue
      if (view === "spectrum") {
        const height = Math.min(1, count(p) / peak) * radius() * 1.64 * stretch()
        add(tracks, "path", {d: "M" + p.x + " " + p.y + "v" + height, class: "graph-stem", "stroke-width": clamp(span() * scale / nodes.length * 0.36, 2, 28)})
      }
      if (view === "terrain") {
        const rise = Math.min(count(p), 5) * 7 * stretch()
        add(tracks, "path", {d: "M" + p.x + " " + p.y + "v" + rise, class: "graph-stem", "stroke-width": 18})
        add(tracks, "path", {d: "M" + p.x + " " + (p.y + rise) + "l20 10 -20 10 -20 -10z"})
      }
      if (!compact && (mini || (p.x >= 33 && p.x <= w - 33)) && p.x - lastTick >= (mini ? 48 : 101)) {
        add(tracks, "path", {d: `M${p.x} 0v${h}`, class: "sm-gridline"})
        if (!mini) {
          add(tracks, "path", {d: `M${p.x} 0v6`})
          add(
            tracks,
            "text",
            {x: p.x, y: 21, "text-anchor": "middle"},
            p.date?.split(" · ").at(-1)?.replace(" UTC", "")?.replace("Added ", ""),
          )
        }
        lastTick = p.x
      }
      if (view === "circuit" && !p.links.some((l) => l.to === p.id)) {
        const x = pad * 0.16 * scale + panX
        const y = h / 2 + offset + panY
        const turn = Math.min(pad * 0.31, Math.abs(p.y - y) / 2)
        const dir = Math.sign(p.y - y)
        add(tracks, "path", {
          d: `M${x} ${y}h${pad * 0.22}l${turn} ${dir * turn}V${p.y - dir * turn}l${turn} ${dir * turn}H${p.x}`,
          class: "sm-origin",
        })
        add(tracks, "rect", {x: x - 2, y: y - 2, width: 4, height: 4, fill: "currentColor"})
      }
    }
    for (const l of graph.links) {
      const a = lookup.get(l.from),
        b = lookup.get(l.to)
      if (!a || !b || Math.max(a.x, b.x) < 0 || Math.min(a.x, b.x) > w) continue
      const dx = b.x - a.x,
        dy = b.y - a.y
      const turn = Math.min(Math.abs(dx) * 0.35, Math.abs(dy) * 0.4, compact ? 6 : 23)
      const elbow = a.x + dx * 0.4
      let d =
        dy === 0
          ? `M${a.x} ${a.y}H${b.x}`
          : `M${a.x} ${a.y}H${elbow}l${Math.sign(dx) * turn} ${Math.sign(dy) * turn}V${b.y - Math.sign(dy) * turn}l${Math.sign(dx) * turn} ${Math.sign(dy) * turn}H${b.x}`
      if (view === "orbit") {
        const midX = (a.x + b.x) / 2, midY = (a.y + b.y) / 2
        d = "M" + a.x + " " + a.y + "Q" + (midX * 0.32 + (w * scale / 2 + panX) * 0.68) + " " +
          (midY * 0.32 + (h / 2 + panY) * 0.68) + " " + b.x + " " + b.y
      }
      if (view === "terrain") d = "M" + a.x + " " + a.y + "l" + dx / 2 + " " + dx / 4 + "L" + b.x + " " + b.y
      if (view === "spectrum") {
        const arch = Math.min(h * 0.18, Math.abs(dx) / 3)
        d = "M" + a.x + " " + a.y + "C" + (a.x + dx / 3) + " " + (a.y - arch) + " " +
          (b.x - dx / 3) + " " + (b.y - arch) + " " + b.x + " " + b.y
      }
      if (!compact && nodes.length <= 64) add(routes, "path", {d, class: "graph-filament"})
      add(routes, "path", {
        d,
        "data-relation": l.relation,
        class: a === active || b === active ? "sm-current" : "",
      })
      if (view === "circuit" && !mini && tier === 1 && Math.abs(dx) > 205 && Math.abs(dy) > 102 && Math.abs(a.row - b.row) === 1) {
        add(labels, "text", {x: elbow + Math.sign(dx) * turn + 6, y: (a.y + b.y) / 2}, relation(l))
      }
    }
    previous.clear()
    for (const p of nodes) {
      const before = previous.get(channel(p))
      previous.set(channel(p), p.x)
      if (!visible(p)) continue
      const current = p === active
      const tone = p.tone === "support" ? "rd-up" : p.tone === "dispute" ? "rd-down" : ""
      const g = add(dots, "g", {
        transform: pos(p),
        class: "sm-point " + (current ? "sm-chosen" : tone),
        "data-kind": p.group || p.kind,
        "data-pick": p.id,
      })
      const r = compact ? 2.5 : current ? 7 : 5
      add(g, "circle", {r: compact ? 3 : 16, fill: "transparent"})
      if (!compact && current) {
        add(g, "circle", {r: 15, fill: "none", stroke: "currentColor", opacity: 0.55, "stroke-dasharray": "1 2"})
        add(g, "path", {d: "M-19 0h5M14 0h5M0 -19v5M0 14v5", stroke: "currentColor"})
      }
      const mark = {fill: current ? "currentColor" : "var(--tele-bg)", stroke: "currentColor", "stroke-width": 1.5}
      if (view === "terrain") add(g, "path", {...mark, d: "M0 -6l12 6 -12 6 -12 -6z"})
      else if (view === "orbit") add(g, "circle", {...mark, r})
      else add(g, "rect", {...mark, x: -r, y: -r, width: r * 2, height: r * 2, rx: 1})
      if (!compact) add(g, "rect", {x: -1.65, y: -1.65, width: 3.3, height: 3.3, fill: current ? "var(--tele-bg)" : "currentColor"})
      add(g, "title", {}, p.title)
      if (compact || p.x < 0 || p.x > w) continue
      if (view === "orbit" || (preview && view !== "circuit")) {
        const limited = nodes.length > (w < 440 ? 7 : 14)
        if (current || !limited) {
          const y = p.y < h / 2 || tier === 2 ? -21 : 31
          add(g, "text", {x: 0, y, "text-anchor": "middle", class: "sm-code"}, number(p.index))
          if (tier && !mini && (current || nodes.length < 8)) {
            const x = clamp(p.x, 70, w - 70) - p.x
            add(g, "text", {x, y: y + (y > 0 ? 18 : -17), "text-anchor": "middle", class: "sm-name"}, short(p.title, 17))
          }
        }
        if (view === "orbit" && (tier < 2 || !current)) continue
        if (preview) continue
      }
      // Two neighbouring events share the gap. Keep their captions and source lists
      // inside their own half, even at the edge of a narrow viewport.
      const left = view === "orbit" ? 6 : Math.max(6, (p.x + (before ?? -Infinity)) / 2 + 5)
      const right = view === "orbit" ? w - 6 : Math.min(w - 6, (p.x + next.get(p.index)!) / 2 - 5)
      const room = right - left
      const first = before === undefined
      const overviewLabel = !tier && p.lane !== undefined
      const label = (value: string, y: number, className: string, width: number) => {
        const tag = short(value, Math.floor(width / 8.4))
        const half = tag.length * 3.75
        const x = clamp(p.x, left + half, Math.max(right, left + width) - half) - p.x
        add(g, "text", {x, y, "text-anchor": "middle", class: className}, tag)
      }
      if (view !== "orbit" && vertical > (mini ? 23 : 39) && (mini || p.y > 47)) {
        if (preview && (nodes.length <= 12 || current)) {
          label(number(p.index), -22, "sm-code", 38)
        } else if (overviewLabel && first) {
          label(p.kind, mini ? -13 : -23, "sm-code", Math.min(w - left, Math.max(90, room)))
        } else if (room >= 60 && (tier || (!mini && nodes.length <= 6))) {
          label(p.title, -23, "sm-name", Math.min(room, tier === 2 ? 245 : 180))
        } else if (room > 22 && (!overviewLabel || w > 480 || current)) {
          label(number(p.index), mini ? -13 : -23, "sm-code", room)
        }
      }
      const references = p.sources || []
      if (tier === 2 && vertical >= 95 && room > 50) {
        const spacing = 18
        const count = Math.min(references.length, vertical >= 120 ? 4 : 3)
        const x = clamp(p.x - 24, left + 4, Math.max(left + 4, right - 144))
        const dx = x - p.x
        if (count)
          add(g, "path", {class: "sm-stick", d: `M0 9V13H${dx}V${22 + (count - 1) * spacing}`, fill: "none"})
        references.slice(0, count).forEach((ref, i) => {
          const y = 22 + i * spacing
          const row = add(g, "g", {
            transform: `translate(${dx} ${y})`,
            class: "sm-evidence",
            "data-reference": i,
          })
          if (ref.title === p.verdict) row.setAttribute("data-verdict", "")
          add(row, "path", {d: "M0 0h9", stroke: "currentColor"})
          add(row, "rect", {x: 9, y: -2, width: 4, height: 4, fill: "currentColor"})
          const more = i === count - 1 && references.length > count
          const name = more
            ? "+" + (references.length - i) + " more"
            : p.verdict
              ? ref.title
              : ref.by || ref.title
          const length = Math.min(33, Math.floor((right - x - 18) / 7))
          add(row, "text", {x: 18, y: 4}, short(name, length))
          if (!p.verdict && references.length === 1 && ref.by && ref.title !== name)
            add(row, "text", {x: 18, y: 22}, short(ref.title, length))
          add(row, "title", {}, ref.title)
        })
      } else if (references.length && vertical > 37) {
        const count = Math.min(7, references.length)
        for (let i = 0; i < count; i++)
          add(g, "rect", {
            x: (i - count / 2) * 5,
            y: mini ? 11 : 21,
            width: 3,
            height: 3,
            fill: "currentColor",
            opacity: 0.8,
          })
        if (tier === 1 && room > 58)
          label(
            p.verdict || references.length + (references.length === 1 ? " source" : " sources"),
            39,
            "sm-count",
            room,
          )
      }
    }
    if (mini) return
    overview.replaceChildren()
    overview.setAttribute("viewBox", `0 0 ${w} 34`)
    overview.setAttribute("preserveAspectRatio", "none")
    for (const p of nodes) {
      const x = xAt(p.index),
        height = 5 + Math.min(p.sources?.length || 0, 6) * 3
      add(overview, "path", {
        d: `M${x} 28v-${height}`,
        class: p === active ? "sm-active" : "",
        "stroke-width": Math.max(2, Math.min(10, (w / nodes.length) * 0.25)),
      })
    }
    add(overview, "rect", {x: -panX / scale, y: 1, width: w / scale, height: 32})
    markTier(tier)
  }

  function markTier(tier: number) {
    root
      .querySelectorAll<HTMLElement>("[data-level]")
      .forEach((btn) => btn.setAttribute("aria-pressed", String(Number(btn.dataset.level) === tier)))
  }

  function zoom(to: number, x: number, y: number, smooth = false, center = false) {
    transition?.cancel()
    const end = clamp(to, branches() ? 0.4 : 1, maxScale())
    const start = scale
    const worldX = (x - panX) / scale
    const worldY = (y - panY - h / 2) / stretch()
    const frame = (v: number) => {
      scale = v
      const f = center ? (start === end ? 1 : (v - start) / (end - start)) : 0
      panX = x + f * (w / 2 - x) - worldX * v
      panY = (y - h / 2) * (1 - f) - worldY * stretch()
      render()
    }
    if (smooth && !still(root)) {
      const state = {v: scale}
      transition = animate(state, {v: end, duration: BASE, ease: EASE_OUT, onUpdate: () => frame(state.v)})
    } else frame(end)
  }

  function pick(point: Place, center = false, ref?: number) {
    transition?.cancel()
    inspect(point, ref)
    if (!treeOn() && ref === undefined && (center || point.x < 45 || point.x > w - 45 || point.y < 45 || point.y > h - 45)) {
      panX = w / 2 - xOf(point) * scale
      panY = -yOf(point) * stretch()
    }
    render()
  }

  function resize() {
    const old = w
    w = svg.clientWidth
    h = svg.clientHeight
    if (old) panX *= w / old
    if (branches() && active && scale > 1 && old && old !== w) {
      panX = w / 2 - xOf(active) * scale
      panY = -yOf(active) * stretch()
    }
    render()
  }

  function update() {
    if (root.dataset.mapData === serialized && chosen === root.dataset.selected && route === root.dataset.route) return
    transition?.cancel()
    if (route !== root.dataset.route) group = "report"
    route = root.dataset.route
    const prior = graph?.input
    const previousCount = plotted?.nodes.length || 0
    serialized = root.dataset.mapData!
    graph = JSON.parse(serialized)
    if (hero && graph.forecast) allPoints = layout(graph).nodes
    if (hero) {
      const controls = root.querySelectorAll<HTMLButtonElement>("[data-group]")
      if (!graph.points.some(p => p.group === group)) group = "report"
      for (const control of controls) {
        const all = graph.points.filter(p => p.group === control.dataset.group)
        const size = all.length
        const shown = treeOn() ? size : all.filter(p => p.featured !== false).length
        control.hidden = !size && control.dataset.group !== "report"
        control.setAttribute("aria-pressed", String(control.dataset.group === group))
        control.querySelector("span")!.textContent = shown < size ? shown + " of " + size : String(size)
      }
      const points = graph.points.filter(p => p.group === group && (treeOn() || p.featured !== false))
      const ids = new Set(points.map(p => p.id))
      graph = {...graph, points, links: graph.links.filter(l => ids.has(l.from) && ids.has(l.to))}
      find("no-reports").hidden = points.length > 0
      root.toggleAttribute("data-empty", !points.length)
      svg.setAttribute("tabindex", points.length ? "0" : "-1")
    }
    plotted = layout(graph)
    rails = branchPlan(plotted.nodes, draft)
    const restart = draft && graph.input !== prior
    if (restart) { scale = 1; panX = panY = 0 }
    peak = plotted.nodes.reduce((max, p) => Math.max(max, count(p)), 1)
    const id = chosen === root.dataset.selected ? active?.id : root.dataset.selected
    chosen = root.dataset.selected
    const last = plotted.nodes.at(-1)
    if (!last) {
      active = undefined
      tree?.show(false)
      svg.replaceChildren()
      dialog?.close()
      if (hero) {
        find("selection").textContent = ""
        find("tip").hidden = true
      }
      return
    }
    if (!mini)
      jump.replaceChildren(...plotted.nodes.map(p => {
        const prefix = p.group ? category(p) + " · " : ""
        return new Option(number(p.index) + "  " + prefix + p.title, p.id)
      }))
    const report = !draft && !last.personal && (
      plotted.nodes.find(p => p.lead) || (!mini && plotted.nodes.filter(p => p.group === "report").at(-1))
    )
    const selected = restart ? plotted.nodes.find(p => p.kind === "Effect") || last
      : draft && plotted.nodes.length > previousCount ? last : plotted.lookup.get(id || "") || report || last
    if (dialog?.open && active?.id !== selected.id) dialog.close()
    const ref = dialog?.open && selectedRef !== undefined && selected.sources?.[selectedRef] ? selectedRef : undefined
    inspect(selected, ref)
    if (dialog?.open) showSources(selected, ref)
    resize()
    if (selected.x < 0 || selected.x > w || selected.y < 0 || selected.y > h) pick(selected, true)
  }

  if (stage) {
    style()
    root.addEventListener("click", (event) => {
      const button = (event.target as Element).closest<HTMLElement>("[data-view]")
      const next = views.find((name) => name === button?.dataset.view)
      if (!active || !next) return
      transition?.cancel()
      view = next
      remember(view)
      scale = 1
      panX = panY = 0
      style()
      if (hero) { serialized = undefined; update(); return }
      inspect(active)
      render()
    }, options)
    const tip = find("tip")
    svg.addEventListener("pointermove", e => {
      const hint = (e.target as Element).closest<SVGElement>("[data-hint]")?.dataset.hint
      tip.hidden = !hint || e.buttons !== 0 || e.pointerType === "touch"
      if (tip.hidden) return
      tip.textContent = hint!
      const box = svg.getBoundingClientRect()
      tip.style.left = clamp(e.clientX - box.left + 10, 0, Math.max(0, w - tip.offsetWidth)) + "px"
      tip.style.top = Math.min(h - tip.offsetHeight, e.clientY - box.top + 15) + "px"
    }, options)
    for (const type of ["pointerleave", "pointerdown", "wheel"]) {
      svg.addEventListener(type, () => { tip.hidden = true }, options)
    }
    svg.addEventListener("keydown", (e) => {
      if (!active) return
      if (e.key === "ArrowRight" || e.key === "ArrowLeft")
        pick(plotted.nodes[clamp(active.index + (e.key === "ArrowLeft" ? -1 : 1), 0, plotted.nodes.length - 1)], true)
      else if (dialog && (e.key === "Enter" || e.key === " ")) showSources(active, selectedRef)
      else if (tree && treeOn() && ["+", "=", "-", "Home"].includes(e.key)) {
        if (e.key === "Home") { tree.home(); render() }
        else tree.magnify(e.key === "-" ? 1 / 1.3 : 1.3)
      }
      else if (mini) return
      else if (["+", "=", "-"].includes(e.key))
        zoom(scale * (e.key === "-" ? 1 / 1.45 : 1.45), active.x, active.y)
      else if (e.key === "Home") zoom(1, 0, h / 2)
      else return
      e.preventDefault()
    }, options)
  }
  if (preview) {
    root.addEventListener("click", (event) => {
      const target = event.target as Element
      const filter = target.closest<HTMLButtonElement>("[data-group]")?.dataset.group
      if (filter && filter !== group) {
        group = filter as keyof typeof groupLabels
        serialized = undefined
        update()
        return
      }
      if (!active) return
      if (target.closest("[data-selection]")) showSources(active)
      const data = target.closest<HTMLElement>("[data-pick],[data-move]")?.dataset
      if (data?.move) pick(plotted.nodes[(active.index + Number(data.move) + plotted.nodes.length) % plotted.nodes.length])
      if (data?.pick) {
        const point = plotted.lookup.get(data.pick)
        if (point) {
          pick(point)
          showSources(point)
        }
        if (root.dataset.draft) document.getElementById(root.dataset.draft + "-step-" + data.pick)?.click()
      }
    }, options)
  }
  if (!mini) {
    const expand = find<HTMLButtonElement>("expand")
    expand.hidden = false
    const fill = (open: boolean) => {
      root.toggleAttribute("data-expanded", open)
      expand.title = open ? "Exit full screen" : "Full screen"
      expand.setAttribute("aria-label", expand.title)
      expand.focus({preventScroll: true})
      if (!open) root.scrollIntoView({block: "nearest"})
    }
    expand.addEventListener("click", () => fill(!root.hasAttribute("data-expanded")), options)
    document.addEventListener("keydown", e => {
      if (e.key === "Escape" && !dialog?.open && root.hasAttribute("data-expanded")) fill(false)
    }, options)
    root.addEventListener(
      "click",
      (e) => {
        const target = (e.target as Element).closest<HTMLElement>("[data-pick],button")
        if (!active || !target) return
        const d = target.dataset
        if (d.pick) pick(plotted.lookup.get(d.pick)!)
        if (d.backToStep !== undefined) pick(active, true)
        if (d.move) pick(plotted.nodes[active.index + Number(d.move)], true)
        if (tree && treeOn()) {
          if (d.fit !== undefined) { tree.home(); render() }
          if (d.scale) tree.magnify(Math.pow(1.3, Number(d.scale)))
          if (d.level) tree.scale(1 + Number(d.level) * .48)
          return
        }
        if (d.fit !== undefined) { transition?.cancel(); scale = 1; panX = panY = 0; render() }
        if (d.level !== undefined) {
          const target = scales()[Number(d.level)]
          if (branches()) {
            if (target === 1) zoom(1, 0, h / 2, e.detail > 0)
            else zoom(target, active.x, active.y, e.detail > 0, true)
          } else if (target > 1 && fitsLabels()) {
            panX = (w * (1 - scale)) / 2
            zoom(target, w / 2, h / 2, e.detail > 0)
          } else zoom(target, active.x, active.y, e.detail > 0)
        }
        if (d.scale) zoom(scale * Math.pow(1.45, Number(d.scale)), active.x, active.y, e.detail > 0)
      },
      options,
    )
    jump.addEventListener("change", () => pick(plotted.lookup.get(jump.value)!, true), options)
    svg.addEventListener(
      "wheel",
      (e) => {
        const factor = Math.exp(-clamp(e.deltaY * (e.ctrlKey ? 0.01 : 0.0025), -0.4, 0.4))
        if (tree && treeOn()) {
          if (e.ctrlKey || e.metaKey) { e.preventDefault(); tree.magnify(factor) }
          return
        }
        if (scale <= (branches() ? 0.4 : 1) && factor < 1 && !e.ctrlKey) return
        e.preventDefault()
        const box = svg.getBoundingClientRect()
        zoom(scale * factor, e.clientX - box.left, e.clientY - box.top)
      },
      {...options, passive: false},
    )
    const pointers = new Map<number, {x: number; y: number}>()
    let tapped: SVGElement | undefined,
      distance = 0
    const gap = () => {
      const [a, b] = [...pointers.values()]
      return b ? Math.hypot(a.x - b.x, a.y - b.y) : 0
    }
    svg.addEventListener(
      "pointerdown",
      (e) => {
        if (treeOn() || e.button !== 0) return
        transition?.cancel()
        tapped = pointers.size
          ? undefined
          : (e.target as Element).closest<SVGElement>("[data-new-branch],[data-reference],[data-pick]") || undefined
        pointers.set(e.pointerId, {x: e.clientX, y: e.clientY})
        distance = gap()
        svg.setPointerCapture(e.pointerId)
      },
      options,
    )
    svg.addEventListener(
      "pointermove",
      (e) => {
        const p = pointers.get(e.pointerId)
        if (!p) return
        const dx = e.clientX - p.x,
          dy = e.clientY - p.y
        if (tapped && Math.hypot(dx, dy) < 5) return
        tapped = undefined
        p.x = e.clientX
        p.y = e.clientY
        if (pointers.size === 2 && distance) {
          const [a, b] = [...pointers.values()]
          const box = svg.getBoundingClientRect()
          zoom((scale * gap()) / distance, (a.x + b.x) / 2 - box.left, (a.y + b.y) / 2 - box.top)
          distance = gap()
        } else {
          panX += dx
          panY += dy
          render()
        }
      },
      options,
    )
    svg.addEventListener(
      "pointerup",
      (e) => {
        if (treeOn()) return
        pointers.delete(e.pointerId)
        const id = tapped?.closest<SVGElement>("[data-pick]")?.dataset.pick
        const point = id && plotted.lookup.get(id)
        if (point) {
          if (tapped?.hasAttribute("data-new-branch")) {
            root.querySelector<HTMLButtonElement>("[data-change=branch]")?.click()
            tapped = undefined
            return
          }
          const index = tapped?.dataset.reference
          const reference = index === undefined ? undefined : Number(index)
          pick(point, false, reference)
          showSources(point, reference)
          if (index !== undefined && !draft) {
            const ref = find("reading").querySelectorAll(".sm-ref")[Number(index)]
            ref.setAttribute("aria-current", "true")
          }
        }
        tapped = undefined
      },
      options,
    )
    svg.addEventListener(
      "pointercancel",
      (e) => {
        pointers.delete(e.pointerId)
        tapped = undefined
      },
      options,
    )
    overview.addEventListener(
      "click",
      (e) => {
        const box = overview.getBoundingClientRect()
        const x = ((e.clientX - box.left) / box.width) * w
        const ratio = branches() ? (x / w * 248 - 12) / 224 : (x - padding()) / span()
        const i = Math.round(clamp(ratio, 0, 1) * (plotted.nodes.length - 1))
        pick(plotted.nodes[i], true)
      },
      options,
    )
  }
  update()
  const observer = new ResizeObserver(resize)
  observer.observe(svg)
  return {
    update,
    pause() { light?.connection(false) },
    resume() { light?.connection(true) },
    destroy() {
      light?.destroy()
      events.abort()
      observer.disconnect()
      transition?.cancel()
    },
  }
}
