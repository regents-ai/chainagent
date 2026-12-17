// The parts lab demonstrates the original path morph. Its cursor is shared
// with the particle charts on product pages.
import {chartCursor} from "../../../vendor/regent_ui/particle_charts.mjs"
import {animate, svg} from "animejs"
import {BASE, EASE_IN_OUT, SLOW, play, still} from "./shared"
import type {Hook} from "../../hook_composition"

export {nearest} from "../../../vendor/regent_ui/particle_charts.mjs"

type ChartHook = {
  el: HTMLElement
  lines?: (string | null)[]
  points?: number
  cursor: ReturnType<typeof chartCursor>
}

const points = (chart: HTMLElement) => [...chart.querySelectorAll<HTMLElement>("tr[data-chart-point]")]
const lines = (chart: HTMLElement) => [...chart.querySelectorAll<SVGPathElement>("path[data-chart-line]")]

// A line whose points kept their count morphs to its new shape; one that
// gained or lost points fades in, as does the fill under it.
function redraw(hook: ChartHook, before: (string | null)[], count: number) {
  const same = points(hook.el).length === count
  const changed = lines(hook.el).filter((path, i) => before[i] !== path.getAttribute("d"))
  if (changed.length === 0) return
  lines(hook.el).forEach((path, i) => {
    const was = before[i]
    const now = path.getAttribute("d")
    if (!changed.includes(path)) return
    if (same && was && now) {
      const shape = document.createElementNS("http://www.w3.org/2000/svg", "path")
      shape.setAttribute("d", now)
      path.setAttribute("d", was)
      animate(path, {d: svg.morphTo(shape, 0), duration: SLOW, ease: EASE_IN_OUT})
    } else play(path, {opacity: {from: 0}, duration: BASE, ease: EASE_IN_OUT})
  })
  const fill = hook.el.querySelector(".rg-chart__fill")
  if (fill) play(fill, {opacity: {from: 0}, duration: SLOW, ease: EASE_IN_OUT})
}

/** On the chart, through `phx-hook`. */
export const MotionChart: Hook = {
  mounted(this: ChartHook) {
    this.cursor = chartCursor(this.el)
  },

  beforeUpdate(this: ChartHook) {
    this.cursor.release()
    this.lines = lines(this.el).map(path => path.getAttribute("d"))
    this.points = points(this.el).length
  },

  updated(this: ChartHook) {
    this.cursor.prepare()
    if (!this.cursor.byKey() && !still(this.el)) redraw(this, this.lines ?? [], this.points ?? 0)
  },

  destroyed(this: ChartHook) {
    this.cursor.destroy()
  },
}
