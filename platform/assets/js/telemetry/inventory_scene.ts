type Input = {name: string; key: string; description: string}
export type Reading = {
  id: string
  input: string | null
  at: string
  title: string
  detail?: string
  delta?: number | null
  publisher?: string
  origin?: string
  group?: string
  label?: string
  url?: string
}
export type Data = {inputs: Input[]; events: Reading[]; mode: "riders" | "lake" | "pulls"; take: string | null}
export type Camera = {yaw: number; pitch: number}
type Group = SVGSVGElement | SVGGElement | SVGDefsElement | SVGLinearGradientElement
type Point = [number, number]

const ink = "var(--tele-ink)",
  grid = "var(--tele-border-strong)"
const label: Record<string, string> = {
  fed_press: "Fed",
  sec_edgar: "EDGAR",
  arxiv_qfin: "arXiv QF",
  ethereum_blog: "Ethereum",
  ethresearch: "ETH Research",
  base_blog: "Base",
  coindesk: "CoinDesk",
  the_block: "The Block",
  openai_news: "OpenAI",
  arxiv_ai: "arXiv AI",
  hf_blog: "Hugging Face",
  arxiv_cl: "arXiv CL",
  flashbots_writings: "Flashbots",
  geth_releases: "Geth",
  optimism_releases: "OP Stack",
  cloudflare_blog: "Cloudflare",
  hn_frontpage: "Hacker News",
  lobsters: "Lobsters",
}
export const number = (i: number) => String(i + 1).padStart(2, "0")
export const color = (i: number) =>
  `oklch(from var(--tele-fact) l c calc(h + ${(i * 140 + Math.floor(i / 3) * 3) % 360}))`
export function svg<K extends keyof SVGElementTagNameMap>(
  parent: Group,
  name: K,
  attrs: Record<string, string | number> = {},
) {
  const el = document.createElementNS("http://www.w3.org/2000/svg", name)
  for (const [key, value] of Object.entries(attrs)) el.setAttribute(key, String(value))
  parent.append(el)
  return el
}
function move(el: SVGElement, x: number, y: number) {
  el.setAttribute("transform", `translate(${x},${y})`)
}
function path(points: Point[]) {
  return "M" + points.map(([x, y]) => x.toFixed(1) + "," + y.toFixed(1)).join("L")
}

// Each track has its own baseline. Compress repeated moves so one input
// can't bury its neighbors. Nothing here represents a probability.
export function riders(root: SVGSVGElement, data: Data, w: number, h: number, camera: Camera) {
  const short = w < 620
  const labels = short ? 36 : 119
  const end = w - labels
  const depth = ((h - 90) / (data.inputs.length - 1)) * camera.pitch
  const skew = camera.yaw * (short ? 23 : 52)
  const slope = camera.yaw * 19
  const count = data.events.length
  const displacement = (total: number) => depth * 0.88 * Math.tanh(total)
  const guides = svg(root, "g", {stroke: grid, "stroke-width": 0.65, opacity: 0.59})
  const top = h / 2 - (depth * (data.inputs.length - 1)) / 2
  const bottom = h - top
  for (let i = 0; i <= 12; i++) {
    const u = i / 12
    const x = 14 + (end - 50) * u
    svg(guides, "path", {
      d: path([
        [x + skew / 2, top + slope * (0.5 - u) - 12],
        [x - skew / 2, bottom + slope * (0.5 - u) + 12],
      ]),
    })
  }
  const lanes = data.inputs.map((input, i) => {
    const matches = data.events.flatMap((e, j) => (e.input === input.key ? [j] : []))
    const z = i / (data.inputs.length - 1) - 0.5
    const y = h / 2 + depth * z * (data.inputs.length - 1)
    const start = 14 - z * skew
    const tip = end - 36 - z * skew - (i % 2) * 22
    const width = tip - start
    const base = (u: number) => y + slope * (0.5 - u)
    const g = svg(root, "g", {"data-input": i, class: "iv-lane", color: color(i)})
    const line = svg(g, "g", {
      fill: "none",
      stroke: "currentColor",
      "stroke-linecap": "round",
      "stroke-linejoin": "round",
    })
    svg(line, "path", {
      d: path([
        [start, base(0)],
        [tip, base(1)],
      ]),
      opacity: 0.19,
      "stroke-dasharray": "2 5",
    })
    const halo = svg(line, "path", {"stroke-width": 6, opacity: 0.1})
    const trace = svg(line, "path", {"stroke-width": matches.length ? 1.8 : 1.2})
    const flow = svg(line, "path", {
      stroke: ink,
      "stroke-dasharray": "3 69",
      "stroke-width": 1.7,
      opacity: 0.85,
    })
    const area = svg(line, "path", {stroke: "transparent", "stroke-width": 10})
    const marks = matches.map((index) => {
      const dot = svg(g, "g", {"data-record": index})
      svg(dot, "circle", {r: 8, fill: "transparent"})
      svg(dot, "circle", {r: 3.3, fill: "var(--tele-bg)", stroke: "currentColor", "stroke-width": 1.5})
      return {dot, index}
    })
    const leader = svg(line, "path", {opacity: 0.45})
    const rider = svg(g, "g", {class: "iv-rider"})
    svg(rider, "path", {
      d: "M-5 10 L-10 -8 L9 0 L1 3 L-5 10",
      fill: "currentColor",
      opacity: 0.2,
      transform: "translate(1 3)",
    })
    svg(rider, "path", {
      d: "M-5 10 L-10 -8 L9 0 L1 3 Z",
      fill: "currentColor",
      stroke: "currentColor",
      "stroke-linejoin": "round",
    })
    svg(rider, "path", {d: "M-10 -8 L1 3 L9 0 Z", fill: ink, opacity: 0.61})
    svg(rider, "path", {d: "M-10 -8 L-5 10 L1 3 Z", fill: "var(--tele-bg)", opacity: 0.33})
    svg(rider, "path", {d: "M-10 -8 L1 3", stroke: ink, opacity: 0.8})
    const name = svg(g, "text", {x: end + 3, y: base(1) + 4, fill: "currentColor"})
    name.textContent = number(i) + (short ? "" : "  " + (label[input.key] || input.name))
    svg(g, "rect", {x: end, y: base(1) - 9, width: labels, height: 18, fill: "transparent"})
    g.setAttribute("opacity", matches.length ? ".92" : ".68")
    let total = 0,
      last = 0
    let d = "M" + start + "," + base(0)
    for (const {dot, index} of marks) {
      const u = 0.92 - ((count - 1 - index) * 0.88) / count
      const before = displacement(total)
      total += data.events[index].delta || 0
      const after = displacement(total)
      const half = Math.min(0.035, 0.4 / count)
      const a = Math.max(last, u - half),
        b = u + half
      const mid = start + (width * (a + b)) / 2
      d += `L${start + width * a},${base(a) - before} C${mid},${base(a) - before} ${mid},${base(b) - after} ${start + width * b},${base(b) - after}`
      move(dot, start + width * b, base(b) - after)
      last = b
    }
    const yy = base(1) - displacement(total)
    d += "L" + tip + "," + yy
    for (const p of [trace, halo, flow, area]) p.setAttribute("d", d)
    move(rider, tip, yy)
    leader.setAttribute(
      "d",
      path([
        [tip + 7, yy],
        [end - 5, base(1)],
      ]),
    )
    function render(elapsed: number) {
      flow.setAttribute("stroke-dashoffset", String(-elapsed * (43 + (i % 5) * 4) - 17 * i))
    }
    return {g, render}
  })

  let focused = -1,
    selected = -1
  return (elapsed: number, index: number, input: number) => {
    if (focused !== input) {
      lanes[focused]?.g.classList.remove("iv-selected")
      focused = input
      lanes[input]?.g.classList.add("iv-selected")
      if (lanes[input]) root.append(lanes[input].g)
    }
    lanes.forEach((lane) => lane.render(elapsed))
    if (selected !== index) {
      root.querySelector(".iv-picked")?.classList.remove("iv-picked")
      root.querySelector(`[data-record="${index}"]`)?.classList.add("iv-picked")
      selected = index
    }
  }
}
