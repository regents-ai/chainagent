import {clamp} from "./palette"
import {svg, type Data, type Reading} from "./inventory_scene"

const hours = [1, 3, 6, 12, 24, 48, 72]
type Inlet = {key: string | null; name: string; items: Reading[]; hidden: boolean}

// The last inlet pools the long tail. Keep the same sites on the switches
// across time changes, including a window with no matching arrivals.
function inlets(events: Reading[], since: number, muted: Set<string | null>, feeds: boolean) {
  const counts = new Map<string, number>()
  for (const {origin} of events) counts.set(origin!, (counts.get(origin!) || 0) + 1)
  const sites = Array.from(counts.keys()).sort((a, b) => counts.get(b)! - counts.get(a)! || a.localeCompare(b))
  const keys: (string | null)[] = sites.length > 6 ? [...sites.slice(0, 5), null] : sites
  const rows = keys.map((key): Inlet => ({
    key, name: key ?? `${sites.length - 5} other ${feeds ? "feeds" : "sites"}`,
    items: [], hidden: muted.has(key),
  }))
  for (const item of events) {
    if (Date.parse(item.at) >= since) rows[Math.min(5, sites.indexOf(item.origin!))].items.push(item)
  }
  return {rows, count: sites.length}
}

export function streamView(root: HTMLElement, refresh: () => void, signal: AbortSignal) {
  const find = <T extends HTMLElement = HTMLElement>(key: string) => root.querySelector<T>(`[data-${key}]`)!
  const all = (key: string) => Array.from(root.querySelectorAll<HTMLButtonElement>(`[data-${key}]`))
  const flow = root.querySelector<SVGSVGElement>("[data-flow]")!
  const range = find<HTMLInputElement>("window")
  const switches = all("switch"), sites = all("site"), outlets = all("outlet"), ticks = all("tick")
  const muted = new Set<string | null>()
  let rows: Inlet[] = [], groups: string[] = []

  function reset() {
    muted.clear()
    range.value = range.max
  }

  function filter(data: Data) {
    const feeds = data.mode === "pulls"
    groups = feeds ? ["Public", "Private"] : ["Fact", "Signal", "Hype", "No label"]
    const step = range.valueAsNumber
    const unlimited = feeds && step === hours.length - 1
    const since = unlimited ? -Infinity : Date.now() - hours[step] * 3600000
    const sources = inlets(data.events, since, muted, feeds)
    rows = sources.rows
    const shown = new Set(rows.flatMap((row) => row.hidden ? [] : row.items))
    const events = data.events.filter((event) => shown.has(event))

    find("origins").textContent = `${feeds ? "Feeds" : "Sites"} · ${sources.count}`
    find("destinations").textContent = feeds ? "Feed visibility" : "Jev’s labels"
    find("count").textContent = `${events.length} of ${data.events.length}`
    find("empty").hidden = events.length > 0
    find("empty").textContent = rows.some((r) => r.items.length) ? "Sources hidden" : "No arrivals in this window"
    range.setAttribute("aria-valuetext", unlimited ? "All recent pulls" : `Last ${hours[step]} hours`)
    ticks.at(-1)!.textContent = feeds ? "All" : "72h"
    ticks.forEach((tick, i) => tick.setAttribute("aria-pressed", String(i === step)))

    sites.forEach((button, i) => {
      const row = rows[i]
      button.parentElement!.hidden = !row
      if (!row) return
      const count = row.items.length
      button.title = row.name
      button.setAttribute("aria-label", `Inspect ${row.name}, ${count} arrivals`)
      button.disabled = row.hidden || !count
      button.querySelector("b")!.textContent = row.key ? row.name.slice(0, 2).toUpperCase() : "+"
      button.querySelector("span")!.textContent = row.name
      button.querySelector("small")!.textContent = String(count)
      const toggle = switches[i]
      toggle.setAttribute("aria-checked", String(!row.hidden))
      toggle.setAttribute("aria-label", `Include ${row.name} in this view`)
      toggle.title = (row.hidden ? "Show " : "Hide ") + row.name + " in this view"
    })
    outlets.forEach((button, i) => {
      const group = groups[i]
      button.hidden = !group
      if (!group) return
      const count = events.filter((item) => item.group === group).length
      button.querySelector("span")!.textContent = group
      button.querySelector("strong")!.textContent = String(count)
      button.setAttribute("aria-label", `Inspect ${group}, ${count} arrivals`)
      button.disabled = !count
    })
    return events
  }

  range.addEventListener("input", refresh, {signal})
  ticks.forEach((button, i) => button.addEventListener("click", () => {
    range.valueAsNumber = i
    refresh()
  }, {signal}))

  // A click or Space toggles. On drag, commit once on release and let
  // pointer cancellation leave the view as it was.
  switches.forEach((button, i) => {
    let start = 0, moved = false
    function toggle() {
      const {key, hidden} = rows[i]
      if (hidden) muted.delete(key)
      else muted.add(key)
      refresh()
    }
    button.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || !e.isPrimary) return
      button.setPointerCapture(e.pointerId)
      start = e.clientX
      moved = false
    }, {signal})
    button.addEventListener("pointermove", (e) => {
      if (!button.hasPointerCapture(e.pointerId)) return
      const delta = e.clientX - start
      if (Math.abs(delta) < 4 && !moved) return
      moved = true
      const travel = button.clientWidth - button.firstElementChild!.clientWidth
      const x = clamp((rows[i].hidden ? travel : 0) + delta, 0, travel)
      button.style.setProperty("--slide", x + "px")
    }, {signal})
    button.addEventListener("pointerup", (e) => {
      if (!button.hasPointerCapture(e.pointerId) || !moved) return
      const distance = (e.clientX - start) * (rows[i].hidden ? -1 : 1)
      if (distance > 8) toggle()
    }, {signal})
    button.addEventListener("lostpointercapture", () => button.style.removeProperty("--slide"), {signal})
    button.addEventListener("click", (e) => {
      if (!moved || !e.detail) toggle()
    }, {signal})
  })

  function matches(button: DOMStringMap, item: Reading) {
    return button.site !== undefined
      ? rows[Number(button.site)].items.includes(item)
      : groups[Number(button.outlet)] === item.group
  }

  function draw(events: Reading[]) {
    const w = flow.clientWidth, h = flow.clientHeight
    flow.replaceChildren()
    if (!w || !h || !rows.length) return
    const stem = find("inlets").offsetWidth
    const start = switches[0].getBoundingClientRect().left - flow.getBoundingClientRect().left
    const end = start + switches[0].clientWidth
    const paint = particles(flow, rows, groups, w, h, start, end, stem)
    let last: Reading | undefined
    for (const button of [...sites, ...outlets]) button.removeAttribute("data-active")
    return (time: number, index: number) => {
      const item = events[index]
      if (item !== last) {
        sites.forEach((b, i) => b.toggleAttribute("data-active", !!item && !!rows[i]?.items.includes(item)))
        outlets.forEach((b, i) => b.toggleAttribute("data-active", !!item && item.group === groups[i]))
        last = item
      }
      paint(time, item)
    }
  }
  return {filter, reset, matches, draw}
}

// Grain density encodes volume. Only real site → label pairs carry traffic.
// Move a few dashed strokes together instead of animating each speck.
function particles(
  flow: SVGSVGElement, rows: Inlet[], groups: string[], w: number, h: number,
  start: number, end: number, stem: number,
) {
  const width = clamp(w * 0.036, 13, 27)
  const pitch = h / rows.length, top = pitch / 2
  const radius = Math.min(width, pitch * 0.42, (w - stem) / groups.length / 4)
  const targets = groups.map((_, i) => stem + (w - stem) * (i + 0.5) / groups.length)
  const defs = svg(flow, "defs")
  for (const [i] of groups.entries()) {
    const gradient = svg(defs, "linearGradient", {
      id: `iv-dye-${i}`, gradientUnits: "userSpaceOnUse", x1: stem - width, x2: stem + width,
    })
    svg(gradient, "stop", {"stop-color": "var(--graphite-50)"})
    svg(gradient, "stop", {offset: 1, "stop-color": `var(--out-${i})`})
  }

  // All inputs share one rising channel and split along the top rail.
  function route(row: number, x: number, offset = 0) {
    const y = top + row * pitch, r = radius
    let path = `M${start} ${y + offset}`
    if (row) {
      path += `H${stem - r} Q${stem + offset} ${y + offset} ${stem + offset} ${y - r}`
      path += `V${top + r} Q${stem + offset} ${top + offset} ${stem + r} ${top + offset}`
    }
    return path + `H${x - r} Q${x - offset} ${top + offset} ${x - offset} ${top + r} V${h}`
  }

  const bed = rows.map((_, i) => route(i, targets[0])).join("") + targets.slice(1).map((x) => route(0, x)).join("")
  for (const [stroke, size] of [["var(--graphite-720)", width + 2], ["var(--graphite-975)", width]] as const)
    svg(flow, "path", {d: bed, fill: "none", stroke, "stroke-width": size})
  const layers = [0.9, 1.3, 1.65].map((size, i) =>
    svg(flow, "g", {fill: "none", "stroke-width": size, "stroke-linecap": "round", opacity: 0.62 + i * 0.18}),
  )
  function grain(count: number, seed: number, stroke: string, track: (offset: number) => string) {
    const gap = 6 + 95 / count
    const strands = Math.round(width * 0.75)
    for (let k = 0; k < strands; k++) {
      const phase = (seed + 1) * 13.2 + k * 21.735
      const offset = ((k + 0.5) / strands - 0.5) * (width - 4)
      const dashes = Array.from({length: 12}, (_, n) =>
        "0.45 " + (gap * (0.98 + 0.86 * Math.sin(phase * (n + 1)))).toFixed(1))
      svg(layers[k % layers.length], "path", {
        d: track(offset), stroke, "stroke-dasharray": dashes.join(" "),
      })
    }
  }
  rows.forEach((row, i) => {
    if (row.hidden && row.items.length) {
      grain(45, i, "var(--chain-7-line)", (shift) => `M${start} ${top + i * pitch + shift}H${end - 8}`)
    } else {
      groups.forEach((group, j) => {
        const n = row.items.filter((item) => item.group === group).length
        if (n) grain(n, i * groups.length + j, `url(#iv-dye-${j})`, (shift) => route(i, targets[j], shift))
      })
    }
  })
  const trace = svg(flow, "path", {
    fill: "none", stroke: "var(--amber-300)", "stroke-width": 2, "stroke-dasharray": "7 142",
  })
  let selected: Reading | undefined
  return (time: number, item: Reading | undefined) => {
    if (selected !== item) {
      selected = item
      trace.setAttribute("d", item ? route(rows.findIndex((r) => r.items.includes(item)), targets[groups.indexOf(item.group!)]) : "")
    }
    layers.forEach((g, i) => g.setAttribute("stroke-dashoffset", String(-time * (42 + i * 14))))
    trace.setAttribute("stroke-dashoffset", String(-time * 80))
  }
}
