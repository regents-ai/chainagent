import {add, groupLabels} from "./graph_views"
import type {Place} from "./semantic_map"

const count = (p: Place) => p.sourceCount ?? p.sources?.length ?? 0
const num = (i: number) => String(i + 1).padStart(2, "0")
const clip = (s: string, n: number) => s.length <= n ? s : s.slice(0, n - 1).trimEnd() + "…"
export const station = "M-3-6H3L6-3V3L3 6H-3L-6 3V-3Z"

// Real steps keep their chronology. Suggested outcomes sit on separate dashed
// rails. They never participate in the causal links or the saved chain.
export function branchPlan(nodes: Place[], draft: boolean) {
  let bottom = 0, top = 0, last = nodes.length - 1
  const rows = nodes.map(p => {
    const row = p.row % 2 === 1 ? (p.row + 1) / 2 : -p.row / 2
    bottom = Math.max(bottom, row)
    top = Math.min(top, row)
    return row
  })
  const tracks = []
  if (draft) {
    for (let i = nodes.length - 1; i >= 0; i--) {
      const p = nodes[i]
      if (!count(p)) continue
      const row = rows[i] > 0 ? ++bottom : --top
      tracks.push({p, row})
      last = Math.max(last, p.index + count(p))
    }
  }
  return {top, bottom, rows, tracks, last, middle: (bottom + top) / 2}
}

export function route(x: number, y: number, end: number, level: number, bend = Math.min(Math.abs(end - x) * .55, 70)) {
  const dx = end - x, dy = level - y
  if (!dy) return "M" + x + " " + y + "H" + end
  const corner = Math.min(17, Math.abs(dy) / 3, Math.abs(dx) / 6)
  const a = Math.sign(dx) * corner, b = Math.sign(dy) * corner
  const junction = x + Math.sign(dx) * bend
  return "M" + x + " " + y + "H" + (junction - a) + "l" + a + " " + b +
    "V" + (level - b) + "l" + a + " " + b + "H" + end
}

function mark(parent: SVGElement, x: number, y: number, down: boolean) {
  if (down) add(parent, "path", {d: "M" + (x - 3) + " " + (y - 3) + "l6 6m-6 0 6-6", class: "bm-down"})
  else add(parent, "rect", {x: x - 2.5, y: y - 2.5, width: 5, height: 5, fill: "currentColor"})
}

type Scene = {
  svg: SVGSVGElement
  nodes: Place[]
  lookup: Map<string, Place>
  plan: ReturnType<typeof branchPlan>
  selected: Place
  ref?: number
  pitch: number
  dy: number
  tier: number
  width: number
  height: number
  draft: boolean
  preview: boolean
  hero: boolean
}

export function drawBranches(scene: Scene) {
  const {svg, nodes, lookup, plan, selected, pitch, dy, tier, width, height, draft, preview} = scene
  const links = add(svg, "g", {class: "bm-links"})
  const stops = add(svg, "g", {class: "bm-stops"})
  const line = (d: string, name: string) => add(links, "path", {d, class: name})
  const tiny = pitch < 44 || dy < 33
  const room = Math.max(3, Math.floor((pitch - 12) / 7.25))
  const spacing = new Map<number, number>()
  const labelGap = nodes.map(p => {
    const prev = spacing.get(p.row)
    spacing.set(p.row, p.index)
    return prev === undefined ? Infinity : p.index - prev
  })
  const lastGap = new Map<number, number>()
  for (let i = nodes.length - 1; i >= 0; i--) {
    const r = nodes[i].row
    labelGap[i] = Math.min(labelGap[i], (lastGap.get(r) ?? Infinity) - i, 3)
    lastGap.set(r, i)
  }
  const inView = (x: number, y: number) => x > -160 && x < width + 160 && y > -150 && y < height + 70
  const label = (g: SVGElement, value: string, y: number, name = "") =>
    add(g, "text", {x: 0, y, class: name, "text-anchor": "middle"}, value.toUpperCase())
  const first = new Set<number>()

  // Follow actual incoming links, including forks and joins, back from the cursor.
  const path = new Set<Place>()
  const queue = [selected]
  while (queue.length) {
    const p = queue.pop()!
    if (path.has(p)) continue
    path.add(p)
    for (const l of p.links) {
      const from = lookup.get(l.from)
      if (from && l.to === p.id && l.relation !== "excluded") queue.push(from)
    }
  }
  for (const p of nodes) {
    for (const l of p.links) {
      const from = lookup.get(l.from)
      if (!from || l.to !== p.id || from === p) continue
      const chosen = path.has(p) && path.has(from)
      const quiet = l.relation === "excluded"
      const edge = line(route(from.x, from.y, p.x, p.y), quiet ? "bm-muted" : chosen ? "bm-trace" : "bm-wire")
      edge.setAttribute("data-relation", l.relation)
      add(edge, "title", {}, from.title + " / " + (l.leaving || l.relation.replaceAll("_", " ")) + " / " + p.title)
    }
  }

  // Dashes show reading order only. Solid edges are reserved for authored links.
  if (scene.hero && nodes[0]?.group === "report") {
    for (const p of nodes.slice(1)) {
      const previous = nodes[p.index - 1]
      if (p.links.some(link => link.from === previous.id || link.to === previous.id)) continue
      const guide = line(route(previous.x, previous.y, p.x, p.y), "bm-wire")
      guide.setAttribute("stroke-dasharray", "3 5")
      add(guide, "title", {}, "Report dates · " + previous.date + " – " + p.date)
    }
  }

  for (const {p, row} of plan.tracks) {
    const y = p.y + (row - plan.rows[p.index]) * dy
    const end = p.x + pitch * count(p)
    line(route(p.x, p.y, p.x + pitch, y) + "H" + end, p.off ? "bm-muted" : p === selected ? "bm-projection bm-follow" : "bm-projection")
    const refs = p.sources!
    refs.forEach((r, i) => {
      const x = p.x + (i + 1) * pitch
      if (!inView(x, y)) return
      const chosen = p === selected && scene.ref === i
      const g = add(stops, "g", {
        transform: "translate(" + x + " " + y + ")",
        class: "bm-stop bm-suggestion" + (p.off ? " bm-off" : chosen ? " bm-hot" : ""),
        "data-pick": p.id, "data-reference": i,
        "data-hint": r.by + " / " + r.title,
      })
      add(g, "rect", {x: -20, y: -31, width: 40, height: 52, fill: "transparent"})
      add(g, "path", {d: station, class: "bm-ring", transform: tiny ? "scale(.52)" : "scale(.83)"})
      if (tiny) {
        if (pitch >= 24 && dy >= 42) label(g, r.by === "Asset" && (r.code?.length ?? 0) <= 3 ? r.code! : num(i), -11, "bm-count")
        return
      }
      if (!i && dy >= 56 && room >= 10) {
        const title = refs.some(r => r.by === "Input") ? "Watch list" : refs.some(r => r.by === "Asset") ? "Possible moves" : "Predictions"
        label(g, title, dy < 73 ? -32 : -39, "bm-rail")
      }
      label(g, clip(r.code || r.by, room), -16)
      if (r.tone === "down" || r.tone === "up") mark(g, 0, 16, r.tone === "down")
      if (tier > 0 && dy > 80) label(g, clip(r.title, room), 34, "bm-dim")
    })
  }

  for (const p of nodes) {
    const start = !first.has(p.row)
    first.add(p.row)
    if (!inView(p.x, p.y)) continue
    const current = p === selected
    const g = add(stops, "g", {
      transform: "translate(" + p.x + " " + p.y + ")",
      class: "bm-stop" + (current ? " bm-hot" : path.has(p) ? " bm-lit" : "") + (p.off ? " bm-off" : ""),
      "data-pick": p.id, "data-kind": p.group || p.kind, "data-hint": num(p.index) + " / " + p.title,
    })
    add(g, "rect", {x: -21, y: -34, width: 42, height: 58, fill: "transparent"})
    add(g, "path", {d: station, class: "bm-ring", transform: tiny ? "scale(.65)" : tier === 2 ? "scale(1.24)" : "scale(1)"})
    if (!tiny) add(g, "path", {d: "M-2.5 0H2.5M0-2.5V2.5", class: "bm-cross"})
    if (scene.hero) {
      // A single report can still show a real connection to its publisher.
      const source = p.sources?.[0]
      if (nodes.length === 1 && source) {
        const wide = width >= 550
        const dx = wide ? -Math.min(360, width * 0.45) : 0
        const dy = wide ? 0 : 64
        const length = Math.floor((wide ? Math.abs(dx) - 16 : width - 22) / 7.2)
        const publisher = source.domain || source.publisher || source.by
        line(route(p.x + dx, p.y + dy, p.x, p.y), "bm-trace")
        const origin = add(g, "g", {transform: "translate(" + dx + " " + dy + ")"})
        add(origin, "rect", {x: -30, y: -23, width: 60, height: 55, fill: "transparent"})
        add(origin, "rect", {x: -5, y: -5, width: 10, height: 10, class: "bm-ring"})
        if (wide) label(origin, "Source", -19, "bm-count")
        label(origin, clip(publisher, length) + (count(p) > 1 ? " +" + (count(p) - 1) : ""), 26)
        label(g, p.date || num(p.index), -21, "bm-count")
      }
      // Keep each headline in its own column, away from the incoming line.
      const single = nodes.length === 1 && source
      const column = single ? width >= 550 ? Math.min(width * 0.45, 360) : width : pitch
      const cap = Math.floor((column - 15) / 7.2)
      const under = p.y > height / 2
      const sign = under ? 1 : -1
      const stop = num(p.index)
      if (cap >= 11) {
        const words = p.title.split(/\s+/)
        let top = words.shift()!
        while (words.length && top.length + words[0].length + 1 <= cap) top += " " + words.shift()
        const rest = words.join(" ")
        const baseline = under ? 39 : rest ? -52 : -38
        label(g, clip(top, cap), baseline)
        if (rest) label(g, clip(rest, cap), baseline + 15)
      }
      if (!single && pitch >= 30) label(g, stop, sign * 20 + 3, "bm-count")
      continue
    }
    const chars = Math.min(44, Math.floor((labelGap[p.index] * pitch - 12) / 7.25))
    if (tiny && !current && (chars < 2 || dy < 40)) continue
    if ((start || draft || p.group && pitch > 100) && dy >= (draft ? 56 : 72) && chars >= 10) {
      const group = p.group ? groupLabels[p.group] :
        draft || p.lane !== undefined ? p.kind : p.row ? "Branch " + num(p.row - 1) : "Mainline"
      label(g, clip(group, chars - 2), dy < 73 ? -32 : -40, "bm-rail")
    }
    const name = tier > 0 ? num(p.index) + " / " + p.title : p.title
    if (dy >= 48 || current) {
      const text = tiny || chars < 6 ? num(p.index) : clip(name, Math.min(chars, Math.floor((width - 10) / 7.25)))
      const half = text.length * 3.6 + 6
      const at = Math.max(half, Math.min(width - half, p.x))
      const shift = p.x >= 0 && p.x <= width ? at - p.x : 0
      label(g, text, -16).setAttribute("x", String(shift))
    }
    if (draft && current && !p.off && scene.ref === undefined && pitch >= 85 && p.x < width - 52) {
      const action = add(g, "g", {"data-new-branch": "", "data-hint": "Add branch from " + p.title, class: "bm-add", transform: "translate(34 0)"})
      add(action, "rect", {x: -15, y: -13, width: 30, height: 28, fill: "transparent"})
      add(action, "circle", {r: 9})
      add(action, "path", {d: "M-4 0H4M0-4V4"})
    }
    const n = count(p)
    if (!n || tiny || dy < 55) continue
    if (tier < 2 || preview) {
      const dots = Math.min(n, 12, Math.max(1, Math.floor((pitch - 9) / 7)))
      for (let i = 0; i < dots; i++) {
        const tone = p.sources?.[i]?.tone ?? p.tone
        add(g, "rect", {x: (i - (dots - 1) / 2) * 7 - 2, y: 13, width: 4.5, height: 4.5,
          class: tone === "down" || tone === "dispute" ? "bm-negative" : "bm-tick"})
      }
      if (dy > 72 || (!draft && dy > 60)) label(g, "×" + n, 32, "bm-count")
      continue
    }
    const columns = Math.min(4, Math.max(1, Math.floor(pitch / 44)))
    const size = Math.min(n, columns * Math.max(1, Math.floor((dy - 65) / 32)))
    const x0 = -(Math.min(size, columns) - 1) * 21
    line("M" + p.x + " " + (p.y + 8) + "v6H" + (p.x + x0 - 13) + "v" +
      (10 + 32 * (Math.ceil(size / columns) - 1)), "bm-stem")
    for (let i = 0; i < size; i++) {
      const r = p.sources?.[i]
      const x = x0 + (i % columns) * 42, y = 24 + Math.floor(i / columns) * 32
      const more = i === size - 1 && n > size
      const item = add(g, "g", {class: "bm-entry" + (current && scene.ref === i ? " bm-hot" : ""),
        transform: "translate(" + x + " " + y + ")", "data-reference": i,
        "data-hint": r ? r.by + " / " + r.title : p.title})
      add(item, "path", {d: "M" + (i % columns === 0 ? -13 : -42) + " 0H0", class: "bm-stem"})
      add(item, "rect", {x: -19, y: -8, width: 38, height: 30, fill: "transparent"})
      mark(item, 0, 0, r?.tone === "down" || p.tone === "dispute")
      label(item, more ? "+" + (n - i) : clip(r?.code || num(i), 5), 16)
    }
  }
}

// The corner plot measures actual items on each stop, never a fabricated price.
export function drawHistory(svg: SVGSVGElement, nodes: Place[], active: Place) {
  const x = (p: Place) => nodes.length > 1 ? 12 + p.index * 224 / (nodes.length - 1) : 124
  const peak = nodes.reduce((m, n) => Math.max(m, count(n)), 1)
  const y = (p: Place) => 49 - count(p) * 37 / peak
  svg.replaceChildren()
  svg.setAttribute("viewBox", "0 0 248 64")
  svg.setAttribute("preserveAspectRatio", "none")
  add(svg, "path", {d: "M12 12H236M12 49H236", class: "bm-axis"})
  add(svg, "path", {d: "M" + nodes.map(p => x(p) + "," + y(p)).join("L"), class: "bm-spark"})
  for (const p of nodes) {
    const hot = p === active
    add(svg, "rect", {x: x(p) - 2.5, y: y(p) - 2.5, width: 5, height: 5, class: hot ? "bm-hot" : "bm-tick"})
    if (nodes.length < 10 || hot) add(svg, "text", {x: x(p), y: 62, "text-anchor": "middle"}, num(p.index))
  }
  add(svg, "text", {x: x(active), y: y(active) - 5, "text-anchor": "middle", class: "bm-hot"}, String(count(active)))
}
