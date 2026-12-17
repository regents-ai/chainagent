import {clamp} from "./palette"

type Input = {name: string; key: string; description: string}
export type Reading = {
  id: string
  input: string | null
  at: string
  title: string
  detail?: string
  delta?: number | null
  publisher?: string
  label?: string
  url?: string
}
export type Data = {inputs: Input[]; events: Reading[]; mode: "riders" | "lake" | "pulls"; take: string}
export type Camera = {yaw: number; pitch: number}
type Group = SVGSVGElement | SVGGElement | SVGDefsElement | SVGLinearGradientElement
type Point = [number, number]

const ink = "var(--tele-ink)",
  grid = "var(--tele-border-strong)",
  water = "var(--tele-fact)"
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
function svg<K extends keyof SVGElementTagNameMap>(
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
const smooth = (x: number) => x * x * (3 - 2 * x)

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
  const sample = data.take === "demo"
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
    let prior = -1
    g.setAttribute("opacity", matches.length ? ".92" : ".68")
    function render(now: number, elapsed: number) {
      flow.setAttribute("stroke-dashoffset", String(-elapsed * (43 + (i % 5) * 4) - 17 * i))
      if (prior === now || (prior >= 0 && !matches.length)) return
      prior = now
      let total = 0,
        last = 0
      let d = "M" + start + "," + base(0)
      const visible = marks
        .map(({dot, index}) => {
          const age = now - index
          return {dot, index, age: sample && age < 0 ? count + age : age}
        })
        .sort((a, b) => b.age - a.age)
      for (const {dot, index, age} of visible) {
        const u = 0.92 - (age * 0.88) / count
        const weight = sample
          ? smooth(clamp((age + 0.4) / 0.8, 0, 1)) * smooth(clamp((count - age) / 1.4, 0, 1))
          : 1
        const before = displacement(total)
        total += (data.events[index].delta || 0) * weight
        const after = displacement(total)
        const half = Math.min(0.035, 0.4 / count)
        const a = Math.max(last, u - half),
          b = u + half
        const mid = start + (width * (a + b)) / 2
        d += `L${start + width * a},${base(a) - before} C${mid},${base(a) - before} ${mid},${base(b) - after} ${start + width * b},${base(b) - after}`
        move(dot, start + width * b, base(b) - after)
        dot.setAttribute("opacity", String(weight))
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
    }
    return {g, render}
  })

  let focused = -1,
    selected = -1
  return (elapsed: number, index: number, input: number) => {
    const now = sample ? (data.events.length - 1 + elapsed / 3) % data.events.length : data.events.length - 1
    if (focused !== input) {
      lanes[focused]?.g.classList.remove("iv-selected")
      focused = input
      lanes[input]?.g.classList.add("iv-selected")
      if (lanes[input]) root.append(lanes[input].g)
    }
    lanes.forEach((lane) => lane.render(now, elapsed))
    if (selected !== index) {
      root.querySelector(".iv-picked")?.classList.remove("iv-picked")
      root.querySelector(`[data-record="${index}"]`)?.classList.add("iv-picked")
      selected = index
    }
  }
}

// Orthographic projection of the pipe, falling packets, surface and lake bed.
// The same camera maps the hit targets and the drawn geometry.
export function lake(root: SVGSVGElement, data: Data, w: number, h: number, camera: Camera) {
  const angle = camera.yaw * 0.54
  const c = Math.cos(angle),
    s = Math.sin(angle)
  const scale = camera.pitch
  const project = (x: number, y: number, z: number): Point => [
    w * (0.5 + 0.385 * x * c - 0.196 * z * s),
    h * (0.685 + scale * (0.17 * x * s + 0.142 * z * c) - y * 0.51),
  ]
  const surface = (y: number) =>
    [
      [-1, -1],
      [1, -1],
      [1, 1],
      [-1, 1],
    ].map(([x, z]) => project(x, y, z))
  const defs = svg(root, "defs")
  const metal = svg(defs, "linearGradient", {id: "iv-alloy", x1: 0, x2: 0, y1: 0, y2: 1})
  for (const [offset, tone] of [
    [0, grid],
    [0.12, ink],
    [0.28, grid],
    [0.57, "var(--tele-bg)"],
    [0.78, grid],
    [1, water],
  ] as const) {
    svg(metal, "stop", {offset, "stop-color": tone})
  }
  const tray = svg(root, "g", {fill: "none", stroke: water, "stroke-width": 0.9})
  for (let i = 0; i <= 9; i++) {
    svg(tray, "path", {d: path(surface(-0.022 * i)) + "Z", opacity: i === 0 ? 0.8 : i === 9 ? 0.54 : 0.12})
  }
  svg(tray, "path", {d: path(surface(0)) + "Z", fill: water, "fill-opacity": 0.085, stroke: water})
  for (let i = 0; i <= 24; i++) {
    const z = (2 * i) / 24 - 1
    svg(tray, "path", {
      d: path([project(-1, 0, z), project(1, 0, z)]) + path([project(z, 0, -1), project(z, 0, 1)]),
      opacity: 0.19,
    })
    svg(tray, "path", {d: path([project(z, 0, 1), project(z, -0.2, 1)]), opacity: 0.23})
  }
  const waves = Array.from({length: 15}, () => svg(tray, "path", {opacity: 0.28}))
  const [ax, ay] = project(-1.1, 1, 0),
    [bx, by] = project(1.1, 1, 0)
  const length = Math.hypot(bx - ax, by - ay)
  const pipe = svg(root, "g", {
    transform: `translate(${ax},${ay}) rotate(${(Math.atan2(by - ay, bx - ax) * 180) / Math.PI})`,
  })
  const pipeWidth = Math.min(18, w / 31)
  svg(pipe, "rect", {width: length, y: -pipeWidth, height: pipeWidth * 2, fill: "url(#iv-alloy)", stroke: grid})
  const dots = svg(pipe, "path", {
    d: "M0 0H" + length,
    stroke: water,
    "stroke-width": 3,
    "stroke-dasharray": "8 6 1 4 2 15",
    class: "iv-light",
  })
  for (let i = 0; i <= 10; i++) {
    const socket = svg(pipe, "g", {transform: `translate(${(length * i) / 10} 0)`})
    for (const x of [-4, 0, 3])
      svg(socket, "ellipse", {
        cx: x,
        rx: 5,
        ry: pipeWidth + 3,
        stroke: x === 0 ? water : grid,
        fill: i === 10 || x === -4 ? "var(--tele-surface)" : "none",
      })
    if (i > 0 && i < 10) {
      svg(socket, "path", {d: `M-5 ${pipeWidth - 1}v7h10v-7`, stroke: grid, fill: "var(--tele-bg)"})
      svg(socket, "path", {d: `M-4 ${pipeWidth + 6}h8`, stroke: water, "stroke-width": 2})
    }
  }
  const arrivals = data.events.map((event, i) => {
    const rank = data.events.length - 1 - i
    const col = (rank * 5) % 9
    const row = Math.floor(rank / 9)
    const z = (((row * 5 + col * 3) % 6) - 2.5) * 0.31
    const x = (col - 4) * 0.22
    const [px, py] = project(x, 1, 0)
    const [tx, ty] = project(x, 0, z)
    const slot = data.inputs.findIndex((input) => input.key === event.input)
    const group = svg(root, "g", {
      "data-record": i,
      color: slot >= 0 ? color(slot) : color(col),
      class: "iv-packet",
    })
    const base = svg(group, "g", {transform: `translate(${tx} ${ty})`})
    svg(base, "ellipse", {rx: 13, ry: 10, fill: "transparent"})
    svg(base, "path", {d: "M-7 0L0 -3.5L7 0L0 3.5Z", fill: "currentColor"})
    svg(base, "path", {d: "M-7 0L0 3.5L7 0V4L0 8L-7 4Z", fill: "currentColor", opacity: 0.52})
    svg(base, "path", {d: "M0 8v15", stroke: "currentColor", opacity: 0.28})
    const ring = svg(base, "ellipse", {rx: 15, ry: 7, stroke: "currentColor", fill: "none"})
    const trail = svg(group, "path", {
      fill: "none",
      stroke: "currentColor",
      "stroke-dasharray": "2 5",
      d: path([
        [px, py + pipeWidth + 7],
        [tx, ty],
      ]),
    })
    const packet = svg(group, "g")
    svg(packet, "rect", {x: -11, y: -16, width: 22, height: 32, fill: "transparent"})
    svg(packet, "path", {d: "M0 -22V-8", stroke: "currentColor", "stroke-width": 1.6, opacity: 0.58})
    svg(packet, "path", {d: "M-4 -9L1 -11L5 -9V1L0 5L-4 2Z", fill: "currentColor", class: "iv-light"})
    svg(packet, "path", {d: "M-3 -7L0 -5V3L-3 1Z", fill: ink, opacity: 0.7})
    return {group, base, ring, trail, packet, px, py: py + pipeWidth + 7, tx, ty}
  })
  const caption = svg(root, "g", {class: "iv-callout"})
  const stem = svg(caption, "path", {fill: "none", stroke: water, opacity: 0.8})
  const box = svg(caption, "g")
  const boxW = Math.min(w * 0.66, 362)
  svg(box, "rect", {
    x: -boxW / 2,
    y: -16,
    width: boxW,
    height: 32,
    fill: "var(--tele-surface)",
    stroke: water,
    rx: 5,
  })
  const text = svg(box, "text", {"text-anchor": "middle", fill: ink, y: 4})
  const short = (title: string) => {
    const len = Math.floor((boxW - 26) / 7.6)
    return title.length > len ? title.slice(0, len - 1) + "…" : title
  }
  const n = arrivals.length
  const streams = Math.min(3, Math.ceil(n / 6))
  return (elapsed: number, index: number, _input: number) => {
    waves.forEach((line, j) => {
      const z = (j - 7) / 7.5
      line.setAttribute(
        "d",
        path(
          Array.from({length: 40}, (_, k) => {
            const x = k / 19.5 - 1
            const y =
              0.018 * Math.sin(x * 12 + z * 8 - elapsed * 1.5) + 0.012 * Math.cos(x * 6 - z * 4 + elapsed * 2)
            return project(x, y, z)
          }),
        ),
      )
    })
    dots.setAttribute("stroke-dashoffset", String(-elapsed * 46))
    caption.style.display = index < 0 ? "none" : ""
    arrivals.forEach((a, i) => {
      const active = index === i
      const rank = n - 1 - i
      // A looping tour of the archive stays distinct from a new live arrival.
      const phase = (elapsed / 3 + rank) % n
      let age = phase * 3
      for (let j = 1; j < streams; j++) {
        const offset = Math.floor((n * j) / streams) + j / streams
        age = Math.min(age, ((phase + n - offset) % n) * 3)
      }
      const f = Math.min(1, age / 2.15)
      const t = f * f
      const x = a.px + (a.tx - a.px) * t,
        y = a.py + (a.ty - a.py) * t
      const falling = f < 1
      const burst = age >= 2.15 && age < 3.6
      a.packet.style.display = falling ? "" : "none"
      a.trail.setAttribute("opacity", falling ? ".5" : active ? ".34" : "0")
      a.trail.style.pointerEvents = falling || active ? "stroke" : "none"
      a.group.setAttribute("opacity", active || falling || burst ? "1" : ".65")
      a.ring.style.display = burst || active ? "" : "none"
      if (falling) move(a.packet, x, y)
      if (burst || active) {
        const wave = burst ? (age - 2.15) / 1.45 : 0.24
        a.ring.setAttribute("transform", `scale(${0.5 + wave * 2.2} ${(0.5 + wave * 2.2) * scale})`)
        a.ring.setAttribute("opacity", active ? ".95" : String(1 - wave))
      }
      if (active) {
        const cx = clamp(x, boxW / 2 + 8, w - boxW / 2 - 8)
        const cy = clamp(y - 53, h * 0.31, h * 0.49)
        move(box, cx, cy)
        stem.setAttribute(
          "d",
          path([
            [cx, cy + 16],
            [x, y],
          ]),
        )
        const value = short(data.events[i].title)
        if (text.textContent !== value) text.textContent = value
      }
    })
  }
}
