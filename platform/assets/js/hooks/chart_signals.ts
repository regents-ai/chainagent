import type {Hook} from "../hook_composition"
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
  type ChartPayload,
  type PlotRect,
  type PriceBounds,
} from "../chart_signals_math"

type Palette = {
  bg: string
  grid: string
  axisText: string
  ink: string
  pageBg: string
  up: string
  down: string
  newsDot: string
  bandFill: string
  bandEdge: string
  crosshair: string
  pillText: string
}

type ChartHook = Hook & {
  el: HTMLElement
  pushEventTo?: (selector: string | HTMLElement, event: string, payload: Record<string, unknown>) => void
  pushEvent?: (event: string, payload: Record<string, unknown>) => void
  canvas?: HTMLCanvasElement | null
  receiptEl?: HTMLElement | null
  data?: ChartPayload
  hoverIdx?: number | null
  hoverY?: number | null
  dragStartIdx?: number | null
  dragCurrentIdx?: number | null
  dragStartX?: number | null
  isDragging?: boolean
  resizeObserver?: ResizeObserver
  themeObserver?: MutationObserver
  cleanup?: () => void
  readPayload?: () => void
  draw?: () => void
  emitRange?: (fromIdx: number, toIdx: number) => void
}

function resolveColor(el: HTMLElement, token: string, fallback: string): string {
  const probe = document.createElement("span")
  probe.style.position = "absolute"
  probe.style.visibility = "hidden"
  probe.style.pointerEvents = "none"
  probe.style.color = `var(${token}, ${fallback})`
  el.appendChild(probe)
  const resolved = getComputedStyle(probe).color
  probe.remove()
  return resolved || fallback
}

function readPalette(el: HTMLElement): Palette {
  return {
    bg: "transparent",
    grid: resolveColor(el, "--desk-chart-grid", "rgba(148, 163, 184, 0.14)"),
    axisText: resolveColor(el, "--desk-chart-axis", "rgb(148, 163, 184)"),
    ink: resolveColor(el, "--color-text-primary", "rgb(241, 245, 249)"),
    pageBg: resolveColor(el, "--color-bg-page", "rgb(15, 23, 42)"),
    up: resolveColor(el, "--desk-candle-up", "rgb(34, 197, 94)"),
    down: resolveColor(el, "--desk-candle-down", "rgb(239, 68, 68)"),
    newsDot: resolveColor(el, "--desk-news-dot", "rgb(168, 85, 247)"),
    bandFill: resolveColor(el, "--desk-band-fill", "rgba(99, 102, 241, 0.22)"),
    bandEdge: resolveColor(el, "--desk-band-edge", "rgba(99, 102, 241, 0.7)"),
    crosshair: resolveColor(el, "--desk-crosshair", "rgba(148, 163, 184, 0.5)"),
    pillText: resolveColor(el, "--color-text-on-accent", "rgb(255, 255, 255)"),
  }
}

function roundedRect(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
) {
  ctx.beginPath()
  ctx.roundRect(x, y, w, h, r)
}

function drawGrid(
  ctx: CanvasRenderingContext2D,
  plot: PlotRect,
  bounds: PriceBounds,
  palette: Palette,
  width: number,
) {
  const ticks = nicePriceTicks(bounds, 8)
  ctx.save()
  ctx.font = "11px ui-monospace, SFMono-Regular, Menlo, monospace"
  ctx.textBaseline = "middle"
  ctx.textAlign = "right"
  for (const val of ticks) {
    const y = Math.round(priceToY(val, bounds, plot)) + 0.5
    ctx.strokeStyle = palette.grid
    ctx.lineWidth = 1
    ctx.beginPath()
    ctx.moveTo(plot.left, y)
    ctx.lineTo(plot.right, y)
    ctx.stroke()

    ctx.fillStyle = palette.axisText
    ctx.fillText(formatAxisPrice(val), width - 8, y)
  }
  ctx.restore()
}

function drawXAxis(
  ctx: CanvasRenderingContext2D,
  data: ChartPayload,
  plot: PlotRect,
  palette: Palette,
  height: number,
) {
  const count = data.candles.length
  if (count === 0) return
  const maxLabels = Math.max(4, Math.floor(plot.width / 86))
  const step = Math.max(1, Math.floor(count / maxLabels))
  ctx.save()
  ctx.font = "11px ui-sans-serif, system-ui, -apple-system, sans-serif"
  ctx.fillStyle = palette.axisText
  ctx.textAlign = "center"
  ctx.textBaseline = "bottom"
  for (let i = Math.floor(step / 2); i < count; i += step) {
    const x = indexToX(i, count, plot)
    const label = formatShortAxisDate(data.candles[i].date, data.timeframe)
    ctx.fillText(label, x, height - 7)
  }
  ctx.restore()
}

function drawSelectionBand(
  ctx: CanvasRenderingContext2D,
  data: ChartPayload,
  range: {fromIdx: number; toIdx: number; liveDrag?: boolean} | null,
  plot: PlotRect,
  palette: Palette,
) {
  if (!range || data.candles.length === 0) return
  const count = data.candles.length
  const step = plot.width / count
  const {fromIdx, toIdx} = normalizeRange(range.fromIdx, range.toIdx, count)
  const x1 = indexToX(fromIdx, count, plot) - step * 0.5
  const x2 = indexToX(toIdx, count, plot) + step * 0.5
  const bandW = Math.max(x2 - x1, Math.max(step, 8))

  ctx.save()
  ctx.fillStyle = palette.bandFill
  ctx.fillRect(x1, plot.top, bandW, plot.height)

  ctx.strokeStyle = palette.bandEdge
  ctx.lineWidth = 1.25
  ctx.beginPath()
  ctx.moveTo(x1 + 0.5, plot.top)
  ctx.lineTo(x1 + 0.5, plot.bottom)
  ctx.moveTo(x1 + bandW - 0.5, plot.top)
  ctx.lineTo(x1 + bandW - 0.5, plot.bottom)
  ctx.stroke()

  if (range.liveDrag) {
    const pct = rangePctDelta(data.candles, fromIdx, toIdx)
    const sign = pct > 0 ? "+" : ""
    const tag = `${sign}${pct.toFixed(1)}%`
    ctx.font = "600 11px ui-monospace, SFMono-Regular, Menlo, monospace"
    const tw = ctx.measureText(tag).width + 14
    const tx = Math.max(plot.left + 4, Math.min(plot.right - tw - 4, x1 + bandW / 2 - tw / 2))
    const ty = plot.top + 8
    ctx.fillStyle = pct >= 0 ? palette.up : palette.down
    roundedRect(ctx, tx, ty, tw, 20, 5)
    ctx.fill()
    ctx.fillStyle = palette.pillText
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    ctx.fillText(tag, tx + tw / 2, ty + 10.5)
  }
  ctx.restore()
}

function drawCandles(
  ctx: CanvasRenderingContext2D,
  data: ChartPayload,
  plot: PlotRect,
  bounds: PriceBounds,
  palette: Palette,
) {
  const count = data.candles.length
  if (count === 0) return
  const step = plot.width / count
  const bodyW = Math.max(2, Math.min(step * 0.68, 12))
  const newsSet = new Set(data.showNews ? data.newsIndices : [])
  const fillMap = new Map(data.fills.map(f => [f.index, f]))

  ctx.save()
  for (let i = 0; i < count; i++) {
    const c = data.candles[i]
    const cx = indexToX(i, count, plot)
    const yOpen = priceToY(c.open, bounds, plot)
    const yClose = priceToY(c.close, bounds, plot)
    const yHigh = priceToY(c.high, bounds, plot)
    const yLow = priceToY(c.low, bounds, plot)
    const up = c.close >= c.open
    const color = up ? palette.up : palette.down

    ctx.strokeStyle = color
    ctx.lineWidth = 1.15
    ctx.beginPath()
    ctx.moveTo(Math.round(cx) + 0.5, yHigh)
    ctx.lineTo(Math.round(cx) + 0.5, yLow)
    ctx.stroke()

    const top = Math.min(yOpen, yClose)
    const h = Math.max(Math.abs(yClose - yOpen), 1.5)
    ctx.fillStyle = color
    ctx.fillRect(cx - bodyW / 2, top, bodyW, h)

    const fill = fillMap.get(i)
    if (fill) {
      ctx.fillStyle = fill.side === "buy" ? palette.up : palette.down
      ctx.beginPath()
      if (fill.side === "buy") {
        const ay = Math.min(yLow + 10, plot.bottom - 3)
        ctx.moveTo(cx, ay - 5)
        ctx.lineTo(cx - 4, ay + 2)
        ctx.lineTo(cx + 4, ay + 2)
      } else {
        const ay = Math.max(yHigh - 10, plot.top + 3)
        ctx.moveTo(cx, ay + 5)
        ctx.lineTo(cx - 4, ay - 2)
        ctx.lineTo(cx + 4, ay - 2)
      }
      ctx.closePath()
      ctx.fill()
    }

    if (newsSet.has(i)) {
      const dotY = Math.max(plot.top + 7, Math.min(plot.bottom - 7, up ? yHigh - 7 : yLow + 7))
      ctx.fillStyle = palette.newsDot
      ctx.beginPath()
      ctx.arc(cx, dotY, 3.3, 0, Math.PI * 2)
      ctx.fill()
    }
  }
  ctx.restore()
}

function drawLastPrice(
  ctx: CanvasRenderingContext2D,
  data: ChartPayload,
  plot: PlotRect,
  bounds: PriceBounds,
  palette: Palette,
  width: number,
) {
  const last = data.candles.at(-1)
  if (!last) return
  const y = Math.round(priceToY(last.close, bounds, plot)) + 0.5
  const color = last.close >= last.open ? palette.up : palette.down

  ctx.save()
  ctx.setLineDash([2, 3])
  ctx.strokeStyle = color
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.moveTo(plot.left, y)
  ctx.lineTo(plot.right, y)
  ctx.stroke()
  ctx.setLineDash([])

  const pillW = Math.max(66, width - plot.right - 6)
  const pillY = Math.max(plot.top, Math.min(plot.bottom - 18, y - 9))
  ctx.fillStyle = color
  roundedRect(ctx, plot.right + 4, pillY, pillW, 18, 4)
  ctx.fill()

  ctx.fillStyle = palette.pillText
  ctx.font = "600 11px ui-monospace, SFMono-Regular, Menlo, monospace"
  ctx.textAlign = "right"
  ctx.textBaseline = "middle"
  ctx.fillText(formatAxisPrice(last.close), width - 7, pillY + 9.5)
  ctx.restore()
}

function drawCrosshair(
  ctx: CanvasRenderingContext2D,
  data: ChartPayload,
  hoverIdx: number,
  hoverY: number,
  plot: PlotRect,
  bounds: PriceBounds,
  palette: Palette,
  width: number,
  height: number,
) {
  const candle = data.candles[hoverIdx]
  if (!candle) return
  const cx = Math.round(indexToX(hoverIdx, data.candles.length, plot)) + 0.5
  const cy = Math.round(Math.max(plot.top, Math.min(plot.bottom, hoverY))) + 0.5

  ctx.save()
  ctx.setLineDash([4, 4])
  ctx.strokeStyle = palette.crosshair
  ctx.lineWidth = 1
  ctx.beginPath()
  ctx.moveTo(cx, plot.top)
  ctx.lineTo(cx, plot.bottom)
  ctx.moveTo(plot.left, cy)
  ctx.lineTo(plot.right, cy)
  ctx.stroke()
  ctx.setLineDash([])

  const hoverPrice = yToPrice(cy, bounds, plot)
  const pillW = Math.max(66, width - plot.right - 6)
  const py = Math.max(plot.top, Math.min(plot.bottom - 18, cy - 9))
  ctx.fillStyle = palette.ink
  roundedRect(ctx, plot.right + 4, py, pillW, 18, 4)
  ctx.fill()
  ctx.fillStyle = palette.pageBg
  ctx.font = "600 11px ui-monospace, SFMono-Regular, Menlo, monospace"
  ctx.textAlign = "right"
  ctx.textBaseline = "middle"
  ctx.fillText(formatAxisPrice(hoverPrice), width - 7, py + 9.5)

  const dateText = candle.date
  const dw = ctx.measureText(dateText).width + 14
  const dx = Math.max(plot.left, Math.min(plot.right - dw, cx - dw / 2))
  ctx.fillStyle = palette.ink
  roundedRect(ctx, dx, height - 24, dw, 19, 4)
  ctx.fill()
  ctx.fillStyle = palette.pageBg
  ctx.textAlign = "center"
  ctx.fillText(dateText, dx + dw / 2, height - 14)
  ctx.restore()
}

export const ChartSignals: Hook = {
  mounted(this: ChartHook) {
    this.canvas = this.el.querySelector("canvas")
    this.receiptEl = this.el.querySelector<HTMLElement>("[data-hover-receipt]")
    this.hoverIdx = null
    this.hoverY = null
    this.dragStartIdx = null
    this.dragCurrentIdx = null
    this.dragStartX = null
    this.isDragging = false

    this.readPayload = () => {
      const raw = this.el.dataset.chart
      if (!raw) return
      try {
        this.data = JSON.parse(raw) as ChartPayload
      } catch {
        this.data = undefined
      }
    }

    this.emitRange = (fromIdx: number, toIdx: number) => {
      const target = this.el.dataset.target
      const payload = {from_idx: fromIdx, to_idx: toIdx}
      if (target && typeof this.pushEventTo === "function") {
        this.pushEventTo(target, "select_range", payload)
      } else if (typeof this.pushEvent === "function") {
        this.pushEvent("select_range", payload)
      }
    }

    this.draw = () => {
      const canvas = this.canvas
      const data = this.data
      if (!canvas || !data) return
      const rect = canvas.getBoundingClientRect()
      if (rect.width < 40 || rect.height < 40) return
      const dpr = Math.min(window.devicePixelRatio || 1, 2)
      const w = Math.floor(rect.width)
      const h = Math.floor(rect.height)
      if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
        canvas.width = Math.floor(w * dpr)
        canvas.height = Math.floor(h * dpr)
      }
      const ctx = canvas.getContext("2d")
      if (!ctx) return
      ctx.save()
      ctx.scale(dpr, dpr)
      ctx.clearRect(0, 0, w, h)

      const palette = readPalette(this.el)
      const plot = plotRect(w, h)
      const bounds = priceBounds(data.candles)

      drawGrid(ctx, plot, bounds, palette, w)
      drawXAxis(ctx, data, plot, palette, h)

      const activeRange =
        this.isDragging &&
        typeof this.dragStartIdx === "number" &&
        typeof this.dragCurrentIdx === "number"
          ? {fromIdx: this.dragStartIdx, toIdx: this.dragCurrentIdx, liveDrag: true}
          : data.selection
            ? {fromIdx: data.selection.fromIdx, toIdx: data.selection.toIdx, liveDrag: false}
            : null

      drawSelectionBand(ctx, data, activeRange, plot, palette)
      drawCandles(ctx, data, plot, bounds, palette)
      drawLastPrice(ctx, data, plot, bounds, palette, w)

      if (typeof this.hoverIdx === "number" && typeof this.hoverY === "number" && !this.isDragging) {
        drawCrosshair(ctx, data, this.hoverIdx, this.hoverY, plot, bounds, palette, w, h)
      }
      ctx.restore()
    }

    const updateReceipt = () => {
      if (!this.receiptEl || !this.data) return
      const idx = this.hoverIdx
      const fill = idx !== null ? this.data.fills.find(f => f.index === idx) : undefined
      if (fill) {
        this.receiptEl.textContent = fill.label
        this.receiptEl.dataset.side = fill.side
        this.receiptEl.hidden = false
      } else {
        this.receiptEl.hidden = true
      }
    }

    const pointerToCanvas = (ev: PointerEvent) => {
      if (!this.canvas) return null
      const rect = this.canvas.getBoundingClientRect()
      const x = ev.clientX - rect.left
      const y = ev.clientY - rect.top
      const plot = plotRect(rect.width, rect.height)
      return {x, y, plot}
    }

    const onPointerDown = (ev: PointerEvent) => {
      if (!this.data || this.data.candles.length === 0 || ev.button !== 0) return
      const pt = pointerToCanvas(ev)
      if (!pt) return
      const idx = xToIndex(pt.x, this.data.candles.length, pt.plot)
      this.dragStartIdx = idx
      this.dragCurrentIdx = idx
      this.dragStartX = pt.x
      this.isDragging = Boolean(this.data.selectMode || ev.shiftKey)
      this.canvas?.setPointerCapture?.(ev.pointerId)
      this.draw?.()
    }

    const onPointerMove = (ev: PointerEvent) => {
      if (!this.data || this.data.candles.length === 0) return
      const pt = pointerToCanvas(ev)
      if (!pt) return
      const idx = xToIndex(pt.x, this.data.candles.length, pt.plot)
      this.hoverIdx = idx
      this.hoverY = pt.y
      if (typeof this.dragStartIdx === "number" && typeof this.dragStartX === "number") {
        if (!this.isDragging && Math.abs(pt.x - this.dragStartX) >= 12) {
          this.isDragging = true
        }
        if (this.isDragging) {
          this.dragCurrentIdx = idx
        }
      }
      updateReceipt()
      this.draw?.()
    }

    const finishPointer = (ev: PointerEvent) => {
      if (typeof this.dragStartIdx !== "number" || !this.data) return
      const pt = pointerToCanvas(ev)
      const endIdx = pt
        ? xToIndex(pt.x, this.data.candles.length, pt.plot)
        : (this.dragCurrentIdx ?? this.dragStartIdx)
      const startIdx = this.dragStartIdx
      const wasDrag = this.isDragging && startIdx !== endIdx
      this.dragStartIdx = null
      this.dragCurrentIdx = null
      this.dragStartX = null
      this.isDragging = false
      const {fromIdx, toIdx} = wasDrag
        ? normalizeRange(startIdx, endIdx, this.data.candles.length)
        : {fromIdx: endIdx, toIdx: endIdx}
      this.emitRange?.(fromIdx, toIdx)
      this.draw?.()
    }

    const onPointerLeave = () => {
      if (!this.isDragging) {
        this.hoverIdx = null
        this.hoverY = null
        updateReceipt()
        this.draw?.()
      }
    }

    const onKeyDown = (ev: KeyboardEvent) => {
      if (!this.data || this.data.candles.length === 0) return
      const maxIdx = this.data.candles.length - 1
      if (ev.key === "Escape" && this.data.selection) {
        const target = this.el.dataset.target
        if (target && typeof this.pushEventTo === "function") {
          this.pushEventTo(target, "close_attribution", {})
        }
        return
      }
      if (ev.key === "ArrowLeft" || ev.key === "ArrowRight") {
        ev.preventDefault()
        const current = this.data.selection ? this.data.selection.toIdx : maxIdx
        const delta = ev.key === "ArrowLeft" ? -1 : 1
        const next = Math.max(0, Math.min(maxIdx, current + delta))
        this.emitRange?.(next, next)
      }
    }

    const canvas = this.canvas
    canvas?.addEventListener("pointerdown", onPointerDown)
    canvas?.addEventListener("pointermove", onPointerMove)
    canvas?.addEventListener("pointerup", finishPointer)
    canvas?.addEventListener("pointercancel", onPointerLeave)
    canvas?.addEventListener("pointerleave", onPointerLeave)
    canvas?.addEventListener("keydown", onKeyDown)

    this.resizeObserver = new ResizeObserver(() => this.draw?.())
    if (canvas) this.resizeObserver.observe(canvas)

    this.themeObserver = new MutationObserver(() => this.draw?.())
    this.themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme"],
    })

    this.cleanup = () => {
      canvas?.removeEventListener("pointerdown", onPointerDown)
      canvas?.removeEventListener("pointermove", onPointerMove)
      canvas?.removeEventListener("pointerup", finishPointer)
      canvas?.removeEventListener("pointercancel", onPointerLeave)
      canvas?.removeEventListener("pointerleave", onPointerLeave)
      canvas?.removeEventListener("keydown", onKeyDown)
      this.resizeObserver?.disconnect()
      this.themeObserver?.disconnect()
    }

    this.readPayload()
    this.draw()
  },

  updated(this: ChartHook) {
    this.readPayload?.()
    this.draw?.()
  },

  destroyed(this: ChartHook) {
    this.cleanup?.()
  },
}
