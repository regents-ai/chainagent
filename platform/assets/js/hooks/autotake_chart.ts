interface Valuation {date: string; equity_usd: number; benchmark_return_pct?: number}
export interface ChartData {
  points: Valuation[]
  start: number
  parent: Valuation[]
  parentStart: number | null
  turnover: Record<string, number>
}
interface Point {
  date: string
  equity: number
  drawdown: number
  comparison: number | null
  turnover: number
}
export interface Risk {stop: number; cap: number; fee: number}

function ordered(rows: Valuation[]) {
  return [...new Map(rows.filter(row => row && /^\d{4}-\d\d-\d\d$/.test(row.date)
    && Number.isFinite(row.equity_usd) && row.equity_usd >= 0).map(row => [row.date, row])).values()]
    .sort((a, b) => a.date.localeCompare(b.date))
}

export function readings(data: ChartData) {
  const parent = new Map(ordered(data.parent).map(row => [row.date, row.equity_usd]))
  const rows = ordered(data.points)
  const useParent = !!data.parentStart && data.parentStart > 0 && rows.some(row => parent.has(row.date))
  let peak = data.start
  const points: Point[] = rows.map(row => {
    peak = Math.max(peak, row.equity_usd)
    const matched = parent.get(row.date)
    let comparison: number | null = null
    if (useParent && matched !== undefined) comparison = matched * data.start / data.parentStart!
    if (!useParent && row.benchmark_return_pct !== undefined && Number.isFinite(row.benchmark_return_pct))
      comparison = data.start * (1 + row.benchmark_return_pct / 100)
    return {
      date: row.date, equity: row.equity_usd, drawdown: peak ? (1 - row.equity_usd / peak) * 100 : 0,
      turnover: Math.max(0, data.turnover[row.date] || 0), comparison,
    }
  })
  return {points, label: useParent ? "Parent" : "Benchmark"}
}

// A daily-rebalanced allocation to the recorded strategy, with the remainder in cash.
// Turnover is scaled from the actual trade receipts for that date and execution.
export function project(points: Point[], start: number, risk: Risk) {
  let prior = start, equity = start, peak = start, drawdown = 0, stopped = false
  const returns: number[] = []
  const curve = points.map(point => {
    const allocation = stopped ? 0 : risk.cap / 100
    const change = prior > 0 ? (point.equity - prior - point.turnover * risk.fee / 10000) / prior : 0
    const periodReturn = Math.max(-1, allocation * change)
    equity = Math.max(0, equity * (1 + periodReturn))
    prior = point.equity
    peak = Math.max(peak, equity)
    const dip = peak ? 100 * (1 - equity / peak) : 0
    drawdown = Math.max(drawdown, dip)
    if (dip + 1e-10 >= risk.stop) stopped = true
    returns.push(periodReturn)
    return equity
  })
  const day = 86_400_000
  const daily = points.every((p, i) => i === 0 || Date.parse(p.date) - Date.parse(points[i - 1].date) === day)
  const n = returns.length
  const mean = returns.reduce((a, b) => a + b, 0) / Math.max(1, n)
  const variance = returns.reduce((sum, r) => sum + (r - mean) ** 2, 0) / Math.max(1, n - 1)
  return {curve, drawdown, gain: start > 0 ? 100 * (equity / start - 1) : 0,
    sharpe: daily && n > 1 && variance > 1e-16 ? mean * Math.sqrt(365 / variance) : null}
}

const usd = new Intl.NumberFormat("en-US", {style: "currency", currency: "USD"})
const pct = (n: number) => n.toFixed(2) + "%"
const x = (i: number, count: number) => count <= 1 ? 300 : 3 + i / (count - 1) * 594
export function hoverIndex(pointer: number, left: number, width: number, count: number) {
  if (width <= 0 || count < 2) return 0
  return Math.round(Math.min(1, Math.max(0, (((pointer - left) / width) * 600 - 3) / 594)) * (count - 1))
}

export function path(values: (number | null)[], low: number, high: number) {
  let pen = false
  return values.map((v, i) => {
    if (v === null) { pen = false; return "" }
    const y = high === low ? 90 : 173 - (v - low) / (high - low) * 166
    const command = pen ? "L" : "M"
    pen = true
    return command + x(i, values.length).toFixed(1) + " " + y.toFixed(1)
  }).join(" ")
}

export function mountChart(el: HTMLElement) {
  const data: ChartData = JSON.parse(el.dataset.chart!)
  const {points, label} = readings(data)
  if (!points.length) return () => {}
  const find = <T extends Element>(selector: string) => el.querySelector<T>(selector)!
  const svg = find<SVGSVGElement>("svg")
  const cursor = find("[data-cursor]")
  const scrub = find<HTMLInputElement>("[data-scrub]")
  const controls = Array.from(el.querySelectorAll<HTMLInputElement>("[data-risk]"))
  const tip = find("[data-tooltip]")
  const kpis = find("[data-kpis]")
  const hasComparison = points.some(point => point.comparison !== null)
  find("[data-legend]").textContent = "Teal · Take. " + (hasComparison ? "Gold · " + label + " at the same starting capital. " : "Comparison history unavailable. ") + "Dashed indigo · Risk scenario."
  scrub.max = String(points.length - 1)
  let index = points.length - 1

  function show(i: number) {
    index = i
    const point = points[i]
    const delta = point.comparison === null ? "Unavailable" : usd.format(point.equity - point.comparison)
    const position = String(x(i, points.length))
    cursor.setAttribute("x1", position)
    cursor.setAttribute("x2", position)
    scrub.value = String(i)
    scrub.setAttribute("aria-valuetext", point.date)
    tip.textContent = point.date + " · Equity " + usd.format(point.equity) + " · Drawdown " + pct(point.drawdown) + " · Δ vs " + label + " " + delta
  }

  function draw() {
    const risk: Risk = {stop: 100, cap: 100, fee: 0}
    for (const input of controls) {
      risk[input.dataset.risk as keyof Risk] = input.valueAsNumber
      input.parentElement!.querySelector("output")!.textContent = input.value
    }
    const scenario = project(points, data.start, risk)
    const actual = points.map(point => point.equity)
    const comparison = points.map(point => point.comparison)
    const values = [...actual, ...scenario.curve, ...comparison.filter((v): v is number => v !== null)]
    const low = Math.min(...values), high = Math.max(...values)
    find("[data-take]").setAttribute("d", path(actual, low, high))
    find("[data-comparison]").setAttribute("d", path(comparison, low, high))
    find("[data-scenario]").setAttribute("d", path(scenario.curve, low, high))
    kpis.textContent = "Scenario return " + pct(scenario.gain) + " · Max drawdown " + pct(scenario.drawdown) + " · Annualized Sharpe (365 days) " + (scenario.sharpe?.toFixed(2) ?? "Unavailable")
    show(index)
  }

  const events = new AbortController()
  const options = {signal: events.signal}
  svg.addEventListener("pointermove", event => {
    const rect = svg.getBoundingClientRect()
    const next = hoverIndex(event.clientX, rect.left, rect.width, points.length)
    if (next !== index) show(next)
  }, options)
  scrub.addEventListener("input", () => show(scrub.valueAsNumber), options)
  for (const input of controls) input.addEventListener("input", draw, options)
  draw()
  return () => events.abort()
}
