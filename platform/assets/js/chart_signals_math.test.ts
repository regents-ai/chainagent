import {describe, expect, it} from "vitest"
import {
  formatAxisPrice,
  formatShortAxisDate,
  indexToX,
  nicePriceTicks,
  normalizeRange,
  plotRect,
  priceBounds,
  priceToY,
  rangePctDelta,
  xToIndex,
  yToPrice,
  type OhlcCandle,
} from "./chart_signals_math"

const sampleCandles: OhlcCandle[] = [
  {ts: 1, date: "2026-08-14", open: 60000, high: 64000, low: 59000, close: 63500, volume: 100},
  {ts: 2, date: "2026-08-15", open: 63500, high: 70000, low: 63000, close: 69000, volume: 140},
  {ts: 3, date: "2026-08-16", open: 69000, high: 76500, low: 68500, close: 75000, volume: 220},
]

describe("chart_signals_math", () => {
  it("maps candle indices and prices round-trip cleanly", () => {
    const plot = plotRect(800, 420)
    const bounds = priceBounds(sampleCandles)

    expect(bounds.min).toBeLessThan(59000)
    expect(bounds.max).toBeGreaterThan(76500)

    const x1 = indexToX(1, sampleCandles.length, plot)
    expect(xToIndex(x1, sampleCandles.length, plot)).toBe(1)
    expect(xToIndex(-50, sampleCandles.length, plot)).toBe(0)
    expect(xToIndex(9999, sampleCandles.length, plot)).toBe(2)

    const y = priceToY(68000, bounds, plot)
    expect(Math.round(yToPrice(y, bounds, plot))).toBe(68000)
  })

  it("normalizes forward and backward drags and computes range pct delta", () => {
    expect(normalizeRange(2, 0, sampleCandles.length)).toEqual({fromIdx: 0, toIdx: 2})
    expect(rangePctDelta(sampleCandles, 0, 2)).toBe(25)
    expect(rangePctDelta(sampleCandles, 2, 0)).toBe(25)
  })

  it("generates monotonic price ticks and compact labels", () => {
    const bounds = priceBounds(sampleCandles)
    const ticks = nicePriceTicks(bounds, 6)
    expect(ticks.length).toBeGreaterThanOrEqual(4)
    for (let i = 1; i < ticks.length; i++) {
      expect(ticks[i]).toBeGreaterThan(ticks[i - 1])
    }
    expect(formatAxisPrice(46562)).toBe("46562.00")
    expect(formatAxisPrice(0.4521)).toBe("0.4521")
    expect(formatShortAxisDate("2026-08-19", "1D")).toBe("Aug 19")
    expect(formatShortAxisDate("2026-08-19", "1W")).toBe("Aug '26")
  })
})
