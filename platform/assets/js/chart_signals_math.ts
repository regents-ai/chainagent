export type OhlcCandle = {
  ts: number
  date: string
  open: number
  high: number
  low: number
  close: number
  volume: number
}

export type TradeFill = {
  index: number
  side: "buy" | "sell"
  date: string
  price: number
  label: string
}

export type ChartSelection = {
  fromIdx: number
  toIdx: number
  pctLabel?: string
  direction?: "up" | "down" | "flat"
}

export type ChartPayload = {
  symbol: string
  timeframe: string
  candles: OhlcCandle[]
  fills: TradeFill[]
  newsIndices: number[]
  showNews: boolean
  selectMode: boolean
  selection: ChartSelection | null
}

export type PlotRect = {
  left: number
  top: number
  right: number
  bottom: number
  width: number
  height: number
}

export type PriceBounds = {
  min: number
  max: number
  span: number
}

export function plotRect(width: number, height: number): PlotRect {
  const left = 12
  const top = 16
  const right = Math.max(left + 80, width - 76)
  const bottom = Math.max(top + 60, height - 30)
  return {left, top, right, bottom, width: right - left, height: bottom - top}
}

export function priceBounds(candles: OhlcCandle[]): PriceBounds {
  if (candles.length === 0) return {min: 0, max: 100, span: 100}
  let lo = Number.POSITIVE_INFINITY
  let hi = Number.NEGATIVE_INFINITY
  for (const c of candles) {
    if (c.low < lo) lo = c.low
    if (c.high > hi) hi = c.high
  }
  const rawSpan = Math.max(hi - lo, hi * 0.01, 0.0001)
  const pad = rawSpan * 0.1
  const min = Math.max(0, lo - pad)
  const max = hi + pad
  return {min, max, span: Math.max(max - min, 0.0001)}
}

export function indexToX(idx: number, count: number, plot: PlotRect): number {
  if (count <= 0) return plot.left
  const step = plot.width / count
  return plot.left + idx * step + step * 0.5
}

export function xToIndex(x: number, count: number, plot: PlotRect): number {
  if (count <= 0) return 0
  const rel = (x - plot.left) / Math.max(plot.width, 1)
  const raw = Math.floor(rel * count)
  return Math.max(0, Math.min(count - 1, raw))
}

export function priceToY(price: number, bounds: PriceBounds, plot: PlotRect): number {
  const ratio = (bounds.max - price) / bounds.span
  return plot.top + ratio * plot.height
}

export function yToPrice(y: number, bounds: PriceBounds, plot: PlotRect): number {
  const ratio = (y - plot.top) / Math.max(plot.height, 1)
  return bounds.max - ratio * bounds.span
}

export function normalizeRange(a: number, b: number, count: number): {fromIdx: number; toIdx: number} {
  const maxIdx = Math.max(count - 1, 0)
  const lo = Math.max(0, Math.min(a, b, maxIdx))
  const hi = Math.max(0, Math.min(Math.max(a, b), maxIdx))
  return {fromIdx: lo, toIdx: hi}
}

export function rangePctDelta(candles: OhlcCandle[], fromIdx: number, toIdx: number): number {
  if (candles.length === 0) return 0
  const {fromIdx: lo, toIdx: hi} = normalizeRange(fromIdx, toIdx, candles.length)
  const open = candles[lo]?.open ?? 0
  const close = candles[hi]?.close ?? 0
  if (open <= 0) return 0
  return Math.round(((close - open) / open) * 1000) / 10
}

export function formatAxisPrice(price: number): string {
  const abs = Math.abs(price)
  if (abs >= 1000) return price.toFixed(2)
  if (abs >= 10) return price.toFixed(2)
  return price.toFixed(4)
}

export function formatShortAxisDate(isoDate: string, timeframe: string): string {
  const parts = isoDate.split("-")
  if (parts.length !== 3) return isoDate
  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  const monthIdx = Math.max(0, Math.min(11, Number(parts[1]) - 1))
  const day = Number(parts[2])
  if (timeframe === "1W") return `${months[monthIdx]} '${parts[0].slice(2)}`
  return day <= 3 ? months[monthIdx] : `${months[monthIdx]} ${day}`
}

export function nicePriceTicks(bounds: PriceBounds, targetCount = 8): number[] {
  const rawStep = bounds.span / Math.max(targetCount, 2)
  const pow = Math.pow(10, Math.floor(Math.log10(Math.max(rawStep, 1e-9))))
  const frac = rawStep / pow
  const niceFrac = frac <= 1 ? 1 : frac <= 2 ? 2 : frac <= 5 ? 5 : 10
  const step = niceFrac * pow
  const first = Math.ceil(bounds.min / step) * step
  const ticks: number[] = []
  for (let v = first; v <= bounds.max; v += step) {
    ticks.push(Number(v.toFixed(6)))
    if (ticks.length > 16) break
  }
  return ticks
}
