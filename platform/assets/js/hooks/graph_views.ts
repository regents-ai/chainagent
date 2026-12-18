import {createCanvasIsland} from "../canvas_island"
import type {GraphLight, LightPlot} from "../graph_light"

export const groupLabels = {report: "Report", context: "Background", market: "Market data"}
export const views = ["circuit", "orbit", "terrain", "spectrum", "branches"] as const
export type View = (typeof views)[number]
const preference = "chainagent.graph.view"

export function add<K extends keyof SVGElementTagNameMap>(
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

export function initialView(): View {
  const query = new URLSearchParams(location.search).get("graph")
  const requested = views.find((v) => v === query)
  if (requested) return requested
  try {
    const stored = localStorage.getItem(preference)
    return views.find((v) => v === stored) ?? "branches"
  } catch { return "branches" }
}

export function remember(view: View) {
  try { localStorage.setItem(preference, view) } catch { /* private browsing */ }
}

export function lighting(stage: HTMLElement) {
  let current: LightPlot
  let apply: (() => void) | undefined
  const controller = createCanvasIsland<GraphLight>(stage, {}, {
    canvasSelector: "[data-graph-canvas]",
    readyFlag: "graphReady",
    motionSensitive: true,
    continuous: true,
    browserLoad: async (...args) => (await import("../graph_light")).illuminate(...args),
    interact(island) {
      const events = new AbortController()
      const options = {signal: events.signal}
      const sync = () => { if (current) island.renderer()?.plot(current) }
      apply = () => { sync(); island.nudge() }
      island.onReady(sync)
      island.onStrain(hold => island.renderer()?.hold(hold))
      stage.addEventListener("pointermove", (event) => {
        const box = stage.getBoundingClientRect()
        island.renderer()?.cursor(event.clientX - box.left, event.clientY - box.top)
        island.nudge()
      }, options)
      stage.addEventListener("pointerleave", () => {
        island.renderer()?.cursor(-1000, -1000)
        island.nudge()
      }, options)
      return () => { apply = undefined; events.abort() }
    },
  })
  let connected = true
  const sync = () => {
    if (connected && !stage.closest("[data-motion=reduced]")) controller.resume()
    else controller.pause()
  }
  const motion = new MutationObserver(sync)
  motion.observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ["data-motion"]})
  controller.mount()
  sync()
  return {
    plot(value: LightPlot) {
      current = value
      if (stage.hasAttribute("data-hero")) {
        // The same island extends above and below the graph on Pulse.
        const box = stage.getBoundingClientRect()
        const area = stage.querySelector("[data-drawing]")!.getBoundingClientRect()
        const x = area.left - box.left, y = area.top - box.top
        current = {
          ...value, width: box.width, height: box.height,
          hero: [Number(stage.dataset.ink) + 1, y, area.height, 0],
          // Sample actual incoming paths once when the selection changes.
          // Frames use only coordinates, never a DOM read or a layout pass.
          traces: Array.from(stage.querySelectorAll<SVGPathElement>(".bm-links .bm-trace"))
            .slice(0, 8).map(path => {
              const length = path.getTotalLength()
              return Array.from({length: 121}, (_, i) => {
                const at = path.getPointAtLength(i / 120 * length)
                return [x + at.x, y + at.y]
              })
            }),
          sites: value.sites.map(([px, py, n, selected]) => [px + x, py + y, n, selected]),
        }
      }
      apply?.()
    },
    connection(on: boolean) { connected = on; sync() },
    destroy() { motion.disconnect(); controller.destroy() },
  }
}
