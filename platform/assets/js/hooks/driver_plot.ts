import {clamp} from "../telemetry/palette"
import {add} from "./graph_views"

type Driver = {tag?: string; id: string; name: string; parents: string[]; sign: number}
type Diagram = {nodes: Driver[]; selected: string; moves: Record<string, number>; edits: string[]; yes: string}
type Point = {x: number; y: number; z: number}
const shortNames: Record<string, string> = {
  dollar:"Rates", risk:"Risk", funds:"Funds", supply:"Sales", miners:"Miners",
  leverage:"Longs", books:"Bids", stable:"Pegs", network:"Chain", access:"Access",
}
const strength = (dy: number) => clamp(Math.round(Math.abs(dy) / 5), 1, 20)
const change = (n: number) => {
  if (Math.abs(n) < 1e-7) return "0 pts"
  const value = Math.abs(n * 100)
  return (n > 0 ? "+" : "−") + (value < .005 ? "<0.01" : value.toFixed(2)) + " pts"
}

export function mountDrivers(root: HTMLElement, send: (event: string, data: object) => void) {
  const svg = root.querySelector("svg")!
  const hint = root.querySelector<HTMLElement>("[data-hint]")!
  const controls = new AbortController()
  const options = {signal: controls.signal}
  let model: Diagram
  let yaw = -.12, pitch = .08
  let drag: {pointer: number; x: number; y: number; node?: string; yaw: number; pitch: number} | undefined

  function draw() {
    const w = svg.clientWidth, h = svg.clientHeight
    if (!w || !h) return
    svg.replaceChildren()
    const compact = w < 660
    const rows = model.nodes.filter(n => n.parents[0] === "yes")
    const points = new Map<string, Point>()
    const subject = model.nodes.find(n => n.id === model.selected)!
    const selected = new Set([subject.id, ...subject.parents])
    const center = {x: w / 2, y: h / 2}
    const stage = add(svg, "g")
    const marks = add(svg, "g")

    // Indicators are staggered in depth. Pressures sit one plane behind
    // them and the single forecast at the back. Project all joins together.
    function put(id: string, x: number, y: number, depth: number) {
      const dx = x - center.x, dy = y - center.y
      const z = depth * Math.cos(yaw) - dx * Math.sin(yaw)
      const back = z * Math.cos(pitch) + dy * Math.sin(pitch)
      const scale = 1 / (1 + back / (2.6 * w))
      points.set(id, {
        x: center.x + scale * (dx * Math.cos(yaw) + depth * Math.sin(yaw)),
        y: center.y + scale * (dy * Math.cos(pitch) - z * Math.sin(pitch)),
        z: back,
      })
    }
    const depth = Math.min(w * .12, 96)
    const rowHeight = (h - 42) / rows.length
    put("yes", w * (compact ? .88 : .90), center.y, depth)
    for (const [r, row] of rows.entries()) {
      const y = 21 + (r + .5) * rowHeight
      put(row.id, w * (compact ? .67 : .65), y, depth * .32)
      const children = model.nodes.filter(n => n.id !== "yes" && n.parents[0] === row.id)
      children.forEach((child, k) => {
        const x = w * (.056 + k * (compact ? .055 : .050))
        put(child.id, x, y - (compact ? 4 : 6), -depth * (1 - k / children.length))
      })
    }
    const at = (id: string) => points.get(id)!
    const outcome = at("yes")
    for (const row of rows) {
      const p = at(row.id)
      const trunk = outcome.x - (compact ? 13 : 62) - Math.abs(p.y - outcome.y) * .10
      const bend = Math.sign(outcome.y - p.y) * Math.min(12, Math.abs(outcome.y - p.y) / 2)
      const path = `M${p.x} ${p.y} H${trunk-10} l10 ${bend} V${outcome.y-bend} l10 ${bend} H${outcome.x}`
      add(stage,"path",{d:path, class:selected.has(row.id) || subject.id === "yes" ? "bd-lit" : ""})
      const children = model.nodes.filter(n => n.parents[0] === row.id)
      const first = at(children[0].id)
      const rail = (x: number) => first.y + (compact ? 13 : 17) + (p.y - first.y - 5) * (x - first.x) / (p.x - first.x)
      let route = `M${first.x} ${rail(first.x)} L${p.x - 16} ${rail(p.x-16)} L${p.x} ${p.y}`
      for (const child of children) {
        const c = at(child.id)
        route += `M${c.x} ${c.y}V${rail(c.x)}`
      }
      add(stage,"path",{d:route, class:selected.has(row.id) ? "bd-lit" : ""})
    }
    for (const driver of model.nodes) {
      const [main, shared] = driver.parents
      if (!shared || !(selected.has(driver.id) || subject.id === main || subject.id === shared)) continue
      const from = at(driver.id), to = at(shared)
      const mid = from.x + (to.x - from.x) * .64
      add(stage,"path",{d:`M${from.x} ${from.y} C${mid} ${from.y} ${mid} ${to.y} ${to.x} ${to.y}`,class:"bd-shared"})
    }
    for (const node of model.nodes) {
      const p = at(node.id)
      const delta = model.moves[node.id]
      const branch = node.parents[0] === "yes"
      const outcome = node.id === "yes"
      const hot = subject.id === node.id
      const lit = selected.has(node.id) || node.parents.includes(subject.id)
      const r = (branch || hot || outcome ? 8 : compact ? 4 : 5.5) * (1 - p.z / (w * 2))
      const g = add(marks, "g", {"data-variable":node.id, transform:`translate(${p.x} ${p.y})`,
        class:"bd-pin" + (lit ? " bd-related" : "") + (hot ? " bd-picked" : "")})
      const hit = branch ? (compact ? 42 : 116) : outcome ? 68 : Math.min(w * .044, 33)
      add(g, "rect", {x: -hit / 2, y: -rowHeight * .4, width:hit, height:rowHeight * .8, fill:"transparent"})
      if (branch || outcome) {
        const title = outcome ? model.yes : compact ? shortNames[node.id] : node.name
        add(g,"text",{y:-14,class:outcome ? "bd-yes" : "bd-name"},title)
        add(g,"text",{y:22,class:"bd-value"}, outcome ? "YES" : compact ? "" : change(delta))
      }
      if (node.tag && !compact) add(g, "text", {y:-13, class:"bd-tag"}, node.tag)
      const a = r * .45
      add(g,"path",{class:"bd-dot",d:`M${-r} ${-a}L${-a} ${-r}H${a}L${r} ${-a}V${a}L${a} ${r}H${-a}L${-r} ${a}Z`})
      if (model.edits.includes(node.id) || hot) add(g,"rect",{x:-2,y:-2,width:4,height:4,fill:"currentColor"})
      if (!branch && !outcome && Math.abs(delta) > 1e-7) {
        const up = delta > 0
        const length = clamp(Math.sqrt(Math.abs(delta) * 100) * 9,3,12)
        add(g,"rect",{x:r+2,y:up ? -length : 0,width:3,height:length,class: up ? "bd-up" : "bd-down"})
      }
    }
  }
  function update() {
    model = JSON.parse(root.dataset.diagram!)
    hint.hidden = true
    draw()
  }
  function identify(e: PointerEvent) {
    return (e.target as Element).closest<SVGElement>("[data-variable]")?.dataset.variable
  }
  function preview(e: PointerEvent, id?: string) {
    const node = model.nodes.find(n => n.id === id)
    hint.hidden = !node
    if (!node) return
    const rect = svg.getBoundingClientRect()
    const dy = drag ? drag.y - e.clientY : 0
    hint.textContent = node.name + " · " + (Math.abs(dy) < 9 ? change(model.moves[node.id]) :
      (dy > 0 ? "Higher" : "Lower") + " · " + (1 + strength(dy) / 100).toFixed(2) + "×")
    hint.style.left = clamp(e.clientX - rect.left - hint.offsetWidth / 2, 0, rect.width - hint.offsetWidth) + "px"
    hint.style.top = clamp(e.clientY - rect.top - 44,0,rect.height-32) + "px"
  }
  svg.addEventListener("pointerdown", e => {
    if (e.button !== 0 || !e.isPrimary) return
    svg.setPointerCapture(e.pointerId)
    drag = {pointer:e.pointerId,x:e.clientX,y:e.clientY,node:identify(e),yaw,pitch}
  },options)
  svg.addEventListener("pointermove", e => {
    if (!drag) return preview(e,identify(e))
    if (drag.pointer !== e.pointerId) return
    if (drag.node) return preview(e,drag.node)
    yaw = clamp(drag.yaw + (e.clientX - drag.x) * .004,-.48,.48)
    pitch = clamp(drag.pitch + (e.clientY - drag.y) * .003,-.21,.21)
    draw()
  },options)
  svg.addEventListener("pointerup", e => {
    if (drag?.pointer !== e.pointerId) return
    const {node, y} = drag
    drag = undefined
    hint.hidden = true
    if (node) {
      const dy = y - e.clientY
      if (Math.abs(dy) < 9) send("select",{driver:node})
      else send("shift",{driver:node, direction:dy > 0 ? "up" : "down", strength:strength(dy)})
    }
  },options)
  svg.addEventListener("pointercancel", () => { drag = undefined; hint.hidden = true },options)
  svg.addEventListener("pointerleave", () => {hint.hidden = true},options)
  root.querySelector("[data-face]")!.addEventListener("click", () => {yaw = 0;pitch = 0;draw()},options)
  const observer = new ResizeObserver(draw)
  update()
  observer.observe(svg)
  return {update, destroy() {observer.disconnect(); controls.abort()}}
}
