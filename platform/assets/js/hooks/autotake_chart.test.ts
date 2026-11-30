import {describe, expect, it} from "vitest"
import {hoverIndex, mountChart, path, project, readings, type ChartData} from "./autotake_chart"

const rows = (values: number[]) => values.map((equity_usd, i) => ({
  date: "2026-11-" + String(i + 1).padStart(2, "0"), equity_usd,
}))
const data: ChartData = {points: rows([110, 80, 160]), start: 100, turnover: {"2026-11-01": 50}, parent: [], parentStart: null}
const neutral = {stop: 100, cap: 100, fee: 0}

describe("daily paper equity", () => {
  it("matches parent dates and starting capital, leaving missing dates blank", () => {
    const parent = rows([500, 1000, 1500]).filter((_, i) => i !== 1)
    const {points, label} = readings({...data, parent, parentStart: 500})
    expect(label).toBe("Parent")
    expect(points.map(p => p.comparison)).toEqual([100, null, 300])
    expect(points[1].drawdown).toBeCloseTo(100 * 30 / 110)
    expect(path(points.map(p => p.comparison), 100, 300).match(/M/g)).toHaveLength(2)
  })
  it("uses measured benchmark values, excludes invalid valuations and sorts unique dates", () => {
    const points = [data.points[2], {...data.points[0], equity_usd: -1}, {...data.points[1], benchmark_return_pct: 10}, {...data.points[2], equity_usd: 165}]
    const model = readings({...data, points})
    expect(model.label).toBe("Benchmark")
    expect(model.points.map(p => p.equity)).toEqual([80, 165])
    expect(model.points[0].comparison).toBeCloseTo(110)
    expect(model.points[1].comparison).toBeNull()
  })
  it("reproduces recorded equity with no changes and freezes after the drawdown close", () => {
    const points = readings(data).points
    expect(project(points, 100, neutral).curve.map(Math.round)).toEqual([110, 80, 160])
    const result = project(points, 100, {...neutral, stop: 20})
    expect(result.curve.map(Math.round)).toEqual([110, 80, 80])
    expect(result.drawdown).toBeCloseTo(100 * 30 / 110)
    expect(result.gain).toBeCloseTo(-20)
    expect(result.sharpe).toBeLessThan(0)
  })
  it("scales daily exposure and charges added fees on traded notional", () => {
    const points = readings(data).points
    const r = project(points.slice(0, 1), 100, {cap: 50, stop: 100, fee: 100})
    expect(r.curve[0]).toBeCloseTo(104.75)
    expect(r.sharpe).toBeNull()
    expect(project(points, 100, {...neutral, cap: 0})).toEqual({curve: [100,100,100], gain: 0, drawdown: 0, sharpe: null})
  })
  it("leaves annualized daily Sharpe unavailable across missing trading days", () => {
    const points = readings({...data, points: [data.points[0], data.points[2]]}).points
    expect(project(points, 100, neutral).sharpe).toBeNull()
    expect(project(points, 100, neutral).gain).toBeCloseTo(60)
  })
  it("uses the sample deviation of daily returns and leaves constant returns unscored", () => {
    const daily = readings({...data, points: rows([110, 99])}).points
    expect(project(daily, 100, neutral).sharpe).toBeCloseTo(0)
    const constant = readings({...data, points: rows([110, 121])}).points
    expect(project(constant, 100, neutral).sharpe).toBeNull()
    const variable = readings({...data, points: rows([110, 110])}).points
    const expected = 0.05 * Math.sqrt(365) / Math.sqrt(0.005)
    expect(project(variable, 100, neutral).sharpe).toBeCloseTo(expected)
  })
  it("charges fees at capped exposure and holds cash after reaching the drawdown limit", () => {
    const sample = {...data, points: rows([100, 80, 120]), turnover: {"2026-11-01": 100}}
    const result = project(readings(sample).points, 100, {cap: 50, fee: 100, stop: 10})
    expect(result.curve[0]).toBeCloseTo(99.5)
    expect(result.curve[1]).toBeCloseTo(89.55)
    expect(result.curve[2]).toEqual(result.curve[1])
    expect(result.drawdown).toBeCloseTo(10.45)
  })
  it("handles total losses and a series without equity", () => {
    expect(project(readings({...data, points: rows([0, 0])}).points, 100, neutral).drawdown).toBe(100)
    expect(project([], 0, neutral)).toEqual({curve: [], gain: 0, drawdown: 0, sharpe: null})
    expect(path([100], 100, 100)).toBe("M300.0 90.0")
  })
  it("clamps the pointer on scaled plots including a collapsed or single-day plot", () => {
    expect([0, 109, 10000].map(v => hoverIndex(v, 10, 200, 7))).toEqual([0, 3, 6])
    expect(hoverIndex(99, 10, 0, 10)).toBe(0)
    expect(hoverIndex(99, 10, 90, 1)).toBe(0)
  })
})

class Part extends EventTarget {
  dataset: Record<string, string> = {}
  attrs = new Map<string, string>()
  value = "0"
  textContent = ""
  get valueAsNumber() { return Number(this.value) }
  setAttribute(k: string, v: string) { this.attrs.set(k, v) }
  getBoundingClientRect() { return {left: 0, width: 600} }
  parentElement = {querySelector: () => ({textContent: ""})}
}
it("updates the tooltip, scenario and KPIs independently and releases the listeners on teardown", () => {
  const parts = new Map<string, Part>()
  const part = (key: string) => {
    if (!parts.has(key)) parts.set(key, new Part())
    return parts.get(key)!
  }
  const cap = part("cap")
  cap.dataset.risk = "cap"
  cap.value = "100"
  const root = {dataset: {chart: JSON.stringify(data)}, querySelector: part, querySelectorAll: () => [cap]}
  const stop = mountChart(root as unknown as HTMLElement)
  const pointer = Object.assign(new Event("pointermove"), {clientX: 0})
  part("svg").dispatchEvent(pointer)
  expect(part("[data-tooltip]").textContent).toContain("2026-11-01 · Equity $110.00")
  const scrub = part("[data-scrub]")
  scrub.value = "1"
  scrub.dispatchEvent(new Event("input"))
  expect(part("[data-tooltip]").textContent).toContain("Drawdown 27.27%")
  cap.value = "0"
  cap.dispatchEvent(new Event("input"))
  expect(part("[data-kpis]").textContent).toContain("Scenario return 0.00%")
  expect(part("[data-scenario]").attrs.get("d")).not.toEqual(part("[data-take]").attrs.get("d"))
  stop()
  part("svg").dispatchEvent(pointer)
  expect(scrub.value).toBe("1")
})
