import {animate, type JSAnimation} from "animejs"
import {BASE, EASE_OUT, still} from "./motion/shared"
import {clamp} from "../telemetry/palette"

type Reference = {title: string; by: string; quote?: string; status?: string; href?: string}
type Step = {
  id: string
  kind: string
  title: string
  lane?: number
  date?: string
  sources?: Reference[]
  detail?: string
  tone?: string
  verdict?: string
  agent?: boolean
  personal?: boolean
  href?: string
}
type Link = {from: string; to: string; relation: string; leaving?: string; reaching?: string}
type Graph = {points: Step[]; links: Link[]}
type Place = Step & {row: number; index: number; x: number; y: number; links: Link[]}

function add<K extends keyof SVGElementTagNameMap>(
  parent: SVGElement,
  tag: K,
  attrs: Record<string, string | number> = {},
  words?: string,
) {
  const element = document.createElementNS("http://www.w3.org/2000/svg", tag)
  for (const [key, value] of Object.entries(attrs)) element.setAttribute(key, String(value))
  if (words !== undefined) element.textContent = words
  parent.append(element)
  return element
}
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
  const events = new AbortController()
  const options = {signal: events.signal}
  let graph: Graph, plotted: ReturnType<typeof layout>
  let active: Place | undefined, serialized: string | undefined, chosen: string | undefined
  let w = 0,
    h = 0,
    scale = 1,
    panX = 0,
    panY = 0
  let transition: JSAnimation | undefined
  const level = () => {
    const [, events, evidence] = scales()
    if (scale >= evidence - Math.min(0.12, (evidence - events) / 2)) return 2
    return scale >= Math.min(events, 1.25) ? 1 : 0
  }
  const padding = () => Math.min(100, w * 0.115)
  const span = () => Math.max(1, w - 2 * padding())
  const space = () => Math.min(122, Math.max(1, (h - 158) / Math.max(1, plotted.rows - 1)))
  const stretch = () => Math.min(1 + (scale - 1) * 0.21, Math.max(1, Math.min(145, (h - 158) / 2) / space()))
  const xAt = (i: number) =>
    plotted.nodes.length === 1 ? w / 2 : padding() + (span() * i) / (plotted.nodes.length - 1)
  const yAt = (r: number) => (r - (plotted.rows - 1) / 2) * space()
  const maxScale = () => Math.max(4, scales()[2] * 1.4)
  const fitsLabels = () => plotted.nodes.length <= 4 && span() / Math.max(1, plotted.nodes.length - 1) >= 210
  const scales = () => {
    const length = plotted.nodes.length
    const gap = plotted.gap
    if (fitsLabels()) return [1, 1.08, 1.18]
    const step = Math.max(1.45, ((length - 1) * 116) / (gap * span()))
    return [1, step, Math.max(2.4, step * 1.65, 1 + (122 / space() - 1) / 0.21)]
  }
  const pos = (point: Place) => `translate(${point.x} ${point.y})`

  function inspect(point: Place) {
    active = point
    if (mini) return
    const detail = find("reading")
    detail.replaceChildren()
    detail.scrollTop = 0
    find("position").textContent = `Event ${number(point.index)} / ${plotted.nodes.length}`
    find("selection").textContent = `↓  ${number(point.index)}  ·  ${point.title}`
    jump.value = point.id
    for (const btn of root.querySelectorAll<HTMLButtonElement>("[data-move]")) {
      btn.disabled = !plotted.nodes[point.index + Number(btn.dataset.move)]
    }
    const heading = text(
      detail,
      "small",
      (point.agent && !point.verdict ? "Agent · " : "") + point.kind + " · " + point.date,
    )
    heading.className = point.tone === "support" ? "rd-up" : point.tone === "dispute" ? "rd-down" : ""
    text(detail, "h3", point.title)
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
    if (!sources.length) text(detail, "p", "No source attached to this event.")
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
    else permalink.setAttribute("href", root.dataset.route + "?node=" + node)
    const monitor = root.closest("article")?.querySelector("#chain-monitor-open")
    const selection = point.personal || (point === plotted.nodes.at(-1) && !chosen) ? "" : "&node=" + node
    monitor?.setAttribute("href", root.dataset.route + "?show=monitor" + selection)
  }

  function render() {
    if (!w || !h || !active) return
    const {nodes, rows, lookup} = plotted
    const compact = mini && (h < 105 || w < 275)
    const pad = compact ? 9 : padding()
    const tier = level()
    const vertical = mini ? (h - (compact ? 16 : 55)) / Math.max(1, rows - 1) : space() * stretch()
    const range = ((rows - 1) * vertical) / 2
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
    const previous = new Map<number, number>()
    const next = new Map<number, number>()
    for (let i = nodes.length - 1; i >= 0; i--) {
      const p = nodes[i]
      p.x = mini
        ? pad + (w - 2 * pad) * (nodes.length === 1 ? 0.5 : i / (nodes.length - 1))
        : xAt(i) * scale + panX
      p.y = h / 2 + offset + panY + vertical * p.row - range
      next.set(i, previous.get(p.row) ?? Infinity)
      previous.set(p.row, p.x)
    }
    const visible = (p: Place) => p.x >= -130 && p.x <= w + 130 && p.y >= -140 && p.y < h + 50
    let lastTick = -999
    for (const p of nodes) {
      if (!visible(p)) continue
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
      if (!p.links.some((l) => l.to === p.id)) {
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
      const d =
        dy === 0
          ? `M${a.x} ${a.y}H${b.x}`
          : `M${a.x} ${a.y}H${elbow}l${Math.sign(dx) * turn} ${Math.sign(dy) * turn}V${b.y - Math.sign(dy) * turn}l${Math.sign(dx) * turn} ${Math.sign(dy) * turn}H${b.x}`
      add(routes, "path", {
        d,
        "data-relation": l.relation,
        class: a === active || b === active ? "sm-current" : "",
      })
      if (!mini && tier === 1 && Math.abs(dx) > 205 && Math.abs(dy) > 102 && Math.abs(a.row - b.row) === 1) {
        add(labels, "text", {x: elbow + Math.sign(dx) * turn + 6, y: (a.y + b.y) / 2}, relation(l))
      }
    }
    previous.clear()
    for (const p of nodes) {
      const before = previous.get(p.row)
      previous.set(p.row, p.x)
      if (!visible(p)) continue
      const current = p === active
      const tone = p.tone === "support" ? "rd-up" : p.tone === "dispute" ? "rd-down" : ""
      const g = add(dots, "g", {
        transform: pos(p),
        class: "sm-point " + (current ? "sm-chosen" : tone),
        "data-pick": p.id,
      })
      const r = compact ? 2.5 : current ? 6 : 4
      add(g, "circle", {r: compact ? 3 : 13, fill: "transparent"})
      if (current && !compact) {
        add(g, "circle", {r: 12, fill: "none", stroke: "currentColor", opacity: 0.46})
        add(g, "path", {d: "M-17 0h3M14 0h3M0 -17v3M0 14v3", stroke: "currentColor"})
      }
      add(g, "circle", {
        r,
        fill: current ? "currentColor" : "var(--tele-bg)",
        stroke: "currentColor",
        "stroke-width": 1.6,
      })
      if (!compact && !current) add(g, "circle", {r: 1.45, fill: "currentColor"})
      add(g, "title", {}, p.title)
      if (compact || p.x < 0 || p.x > w) continue
      // Two neighbouring events share the gap. Keep their captions and source lists
      // inside their own half, even at the edge of a narrow viewport.
      const left = Math.max(6, (p.x + (before ?? -Infinity)) / 2 + 5)
      const right = Math.min(w - 6, (p.x + next.get(p.index)!) / 2 - 5)
      const room = right - left
      const first = before === undefined
      const overviewLabel = !tier && p.lane !== undefined
      const label = (value: string, y: number, className: string, width: number) => {
        const tag = short(value, Math.floor(width / 7.5))
        const half = tag.length * 3.75
        const x = clamp(p.x, left + half, Math.max(right, left + width) - half) - p.x
        add(g, "text", {x, y, "text-anchor": "middle", class: className}, tag)
      }
      if (vertical > (mini ? 23 : 39) && (mini || p.y > 47)) {
        if (overviewLabel && first) {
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
    root
      .querySelectorAll<HTMLElement>("[data-level]")
      .forEach((btn) => btn.setAttribute("aria-pressed", String(Number(btn.dataset.level) === tier)))
  }

  function zoom(to: number, x: number, y: number, smooth = false) {
    transition?.cancel()
    const end = clamp(to, 1, maxScale())
    const worldX = (x - panX) / scale
    const worldY = (y - panY - h / 2) / stretch()
    const frame = (v: number) => {
      scale = v
      panX = x - worldX * v
      panY = y - h / 2 - worldY * stretch()
      render()
    }
    if (smooth && !still(root)) {
      const state = {v: scale}
      transition = animate(state, {v: end, duration: BASE, ease: EASE_OUT, onUpdate: () => frame(state.v)})
    } else frame(end)
  }

  function pick(point: Place, center = false) {
    transition?.cancel()
    inspect(point)
    if (center || point.x < 45 || point.x > w - 45 || point.y < 45 || point.y > h - 45) {
      panX = w / 2 - xAt(point.index) * scale
      panY = -yAt(point.row) * stretch()
    }
    render()
  }

  function resize() {
    const old = w
    w = svg.clientWidth
    h = svg.clientHeight
    if (old) panX *= w / old
    render()
  }

  function update() {
    if (root.dataset.mapData === serialized && chosen === root.dataset.selected) return
    serialized = root.dataset.mapData!
    graph = JSON.parse(serialized)
    plotted = layout(graph)
    const id = chosen === root.dataset.selected ? active?.id : root.dataset.selected
    chosen = root.dataset.selected
    const last = plotted.nodes.at(-1)
    if (!last) {
      active = undefined
      svg.replaceChildren()
      return
    }
    if (!mini)
      jump.replaceChildren(...plotted.nodes.map((p) => new Option(number(p.index) + "  " + p.title, p.id)))
    const selected = plotted.lookup.get(id || "") || last
    inspect(selected)
    resize()
    if (selected.x < 0 || selected.x > w) pick(selected, true)
  }

  if (!mini) {
    root.addEventListener(
      "click",
      (e) => {
        const target = (e.target as Element).closest<HTMLElement>("[data-pick],button")
        if (!active || !target) return
        const d = target.dataset
        if (d.pick) pick(plotted.lookup.get(d.pick)!)
        if (d.move) pick(plotted.nodes[active.index + Number(d.move)], true)
        if (d.fit !== undefined) zoom(1, 0, h / 2, false)
        if (d.level !== undefined) {
          const target = scales()[Number(d.level)]
          if (target > 1 && fitsLabels()) {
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
      "keydown",
      (e) => {
        if (!active) return
        if (e.key === "ArrowRight" || e.key === "ArrowLeft")
          pick(
            plotted.nodes[clamp(active.index + (e.key === "ArrowLeft" ? -1 : 1), 0, plotted.nodes.length - 1)],
            true,
          )
        else if (["+", "=", "-"].includes(e.key))
          zoom(scale * (e.key === "-" ? 1 / 1.45 : 1.45), active.x, active.y)
        else if (e.key === "Home") zoom(1, 0, h / 2)
        else return
        e.preventDefault()
      },
      options,
    )
    svg.addEventListener(
      "wheel",
      (e) => {
        const factor = Math.exp(-clamp(e.deltaY * (e.ctrlKey ? 0.01 : 0.0025), -0.4, 0.4))
        if (scale === 1 && factor < 1 && !e.ctrlKey) return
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
        if (e.button !== 0) return
        transition?.cancel()
        tapped = pointers.size
          ? undefined
          : (e.target as Element).closest<SVGElement>("[data-reference],[data-pick]") || undefined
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
        pointers.delete(e.pointerId)
        const id = tapped?.closest<SVGElement>("[data-pick]")?.dataset.pick
        const point = id && plotted.lookup.get(id)
        if (point) {
          pick(point)
          const index = tapped?.dataset.reference
          if (index !== undefined) {
            const ref = find("reading").querySelectorAll(".sm-ref")[Number(index)]
            ref.setAttribute("aria-current", "true")
            ref.scrollIntoView({block: "nearest"})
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
        const i = Math.round(clamp((x - padding()) / span(), 0, 1) * (plotted.nodes.length - 1))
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
    destroy() {
      events.abort()
      observer.disconnect()
      transition?.cancel()
    },
  }
}
