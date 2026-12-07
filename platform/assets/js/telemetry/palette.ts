export type Tone = "fact" | "signal" | "support" | "dispute" | "hype" | "neutral"

export type RgbTriple = readonly [number, number, number]

export type TelemetryPalette = {
  bg: RgbTriple
  surface: RgbTriple
  surfaceHover: RgbTriple
  border: RgbTriple
  borderStrong: RgbTriple
  grid: RgbTriple
  ink: RgbTriple
  inkMuted: RgbTriple
  inkDim: RgbTriple
  signal: RgbTriple
  fact: RgbTriple
  support: RgbTriple
  dispute: RgbTriple
  particle: RgbTriple
  monoFont: string
}

export type LockInfo = {
  id?: string
  rawId?: string | null
  kind?: string
  code: string
  title: string
  meta?: string
  tone: Tone
  href?: string | null
  patch?: boolean
  archivable?: boolean
}

export type PipelineStageMeta = {
  index: number
  label: string
  count: number
  volume: number
}

export type PipelineNode = {
  id: string
  stage: number
  code: string
  label: string
  title: string
  count: number
  tone: Tone
  spark: number[]
  href?: string | null
}

export type PipelineEdge = {
  id: string
  from: string
  to: string
  weight: number
  tone: Tone
}

export type PipelineFinding = {
  id: string
  code: string
  title: string
  sub: string
  tone: Tone
  badge: string
  edge_id: string | null
  hop_label: string
  path_nodes: string[]
  href?: string | null
}

export type PipelinePayload = {
  kind: "pipeline"
  sample: boolean
  title: string
  slice: string
  stages: PipelineStageMeta[]
  nodes: PipelineNode[]
  edges: PipelineEdge[]
  findings: PipelineFinding[]
  throughput: number[]
  summary: {
    nodes: number
    lanes: number
    stages: number
    volume: number
    flagged: number
    counts: {signal: number; fact: number; hype: number; chains: number; takes: number}
  }
  cmd: string
}

export type ChainGraphNode = {
  id: string
  raw_id: string | null
  code: string
  hop: number
  kind: "claim" | "evidence" | "point" | "series" | "chain" | "supports" | "disputes" | "other"
  label: string
  title: string
  date: string
  importance: number
  tone: Tone
  badge: string
  meta: string
  href?: string | null
  patch?: boolean
}

export type ChainGraphEdge = {
  id: string
  raw_id?: string | null
  editable?: boolean
  from: string
  to: string
  relation: string
  tone: Tone
}

export type ChainPayload = {
  kind: "chain"
  sample: boolean
  editable?: boolean
  title: string
  root_label: string
  selected_id: string | null
  hops: number
  hop_dates?: Record<string, string>
  nodes: ChainGraphNode[]
  edges: ChainGraphEdge[]
  discovered: Array<{
    id: string
    raw_id: string | null
    code: string
    hop: number
    kind: string
    badge: string
    tone: Tone
    title: string
    meta: string
    stamp: string
    href?: string | null
    patch?: boolean
  }>
  summary: {
    nodes: number
    edges: number
    hops: number
    evidence: number
    points: number
    series: number
    supporting: number
    disputing: number
  }
  cmd: string
}

export type LakeTower = {
  id: string
  code: string
  name: string
  title: string
  x: number
  z: number
  width: number
  depth: number
  height: number
  elevation_label: string
  items: number
  citations: number
  signal: number
  fact: number
  hype: number
  tone: Tone
  top_title: string
  href?: string | null
}

export type LakePayload = {
  kind: "lake"
  sample: boolean
  title: string
  slice: string
  terrain: {size: number; heights: number[]}
  towers: LakeTower[]
  histogram: {bins: number[]; p95: number; avg: number}
  logs: Array<{id: string; code: string; stamp: string; line: string; tone: Tone; href?: string | null}>
  summary: {
    points: number
    objects: number
    arrived: number
    signal: number
    fact: number
    hype: number
    p95: number
    avg: number
  }
  pipeline: PipelinePayload
  cmd: string
}

export type StageRenderer = {
  updateData: (payload: unknown) => void
  setMode: (mode: string) => void
  setEditMode?: (editing: boolean) => void
  zoomBy?: (factor: number) => void
  panBy?: (dx: number, dy: number) => void
  clearDrafts?: () => void
  getViewportState?: () => {panX: number; panY: number; zoom: number}
  setFocus: (id: string | null) => void
  fit: () => void
  resize: (width: number, height: number) => void
  render: (timeMs: number, dtSec: number, paused: boolean) => void
  destroy: () => void
}

const FALLBACK_RGB: Record<keyof Omit<TelemetryPalette, "monoFont">, RgbTriple> = {
  bg: [4, 6, 8],
  surface: [10, 13, 17],
  surfaceHover: [17, 22, 29],
  border: [29, 37, 46],
  borderStrong: [50, 63, 77],
  grid: [19, 26, 33],
  ink: [234, 240, 245],
  inkMuted: [132, 147, 161],
  inkDim: [76, 90, 103],
  signal: [240, 164, 66],
  fact: [76, 194, 207],
  support: [95, 214, 141],
  dispute: [238, 108, 101],
  particle: [220, 234, 245],
}

export function parseCssRgb(raw: string, fallback: RgbTriple): RgbTriple {
  const value = raw.trim()
  if (!value) return fallback
  const hex = /^#([0-9a-f]{6})$/i.exec(value)
  if (hex) {
    const n = parseInt(hex[1]!, 16)
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255]
  }
  const rgb = /rgba?\(\s*(\d+)\s*[,\s]\s*(\d+)\s*[,\s]\s*(\d+)/i.exec(value)
  if (rgb) {
    return [Number(rgb[1]), Number(rgb[2]), Number(rgb[3])]
  }
  return fallback
}

export function readPalette(el: HTMLElement): TelemetryPalette {
  const styles = typeof window !== "undefined" ? window.getComputedStyle(el) : null
  const get = (token: string, key: keyof typeof FALLBACK_RGB): RgbTriple =>
    parseCssRgb(styles?.getPropertyValue(token) ?? "", FALLBACK_RGB[key])
  const monoRaw = styles?.getPropertyValue("--font-family-mono").trim()
  return {
    bg: get("--tele-bg", "bg"),
    surface: get("--tele-surface", "surface"),
    surfaceHover: get("--tele-surface-hover", "surfaceHover"),
    border: get("--tele-border", "border"),
    borderStrong: get("--tele-border-strong", "borderStrong"),
    grid: get("--tele-grid", "grid"),
    ink: get("--tele-ink", "ink"),
    inkMuted: get("--tele-ink-muted", "inkMuted"),
    inkDim: get("--tele-ink-dim", "inkDim"),
    signal: get("--tele-signal", "signal"),
    fact: get("--tele-fact", "fact"),
    support: get("--tele-support", "support"),
    dispute: get("--tele-dispute", "dispute"),
    particle: get("--tele-particle", "particle"),
    monoFont: monoRaw || "ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace",
  }
}

export function rgba(rgb: RgbTriple, alpha = 1): string {
  return `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, ${alpha})`
}

export function toneColor(palette: TelemetryPalette, tone: Tone): RgbTriple {
  switch (tone) {
    case "signal":
      return palette.signal
    case "fact":
      return palette.fact
    case "support":
      return palette.support
    case "dispute":
    case "hype":
      return palette.dispute
    default:
      return palette.inkMuted
  }
}

export function prefersReducedMotion(): boolean {
  return typeof window !== "undefined" &&
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches
}

export function clamp(value: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, value))
}

export function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t
}

export function easeOutQuint(t: number): number {
  const inv = 1 - clamp(t, 0, 1)
  return 1 - inv * inv * inv * inv * inv
}

export type Point2D = {x: number; y: number}

export function cubicPoint(p0: Point2D, p1: Point2D, p2: Point2D, p3: Point2D, t: number): Point2D {
  const u = 1 - t
  const tt = t * t
  const uu = u * u
  const uuu = uu * u
  const ttt = tt * t
  return {
    x: uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x,
    y: uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y,
  }
}

export function projectIso3D(
  x: number,
  y: number,
  z: number,
  yaw: number,
  pitch: number,
  scale: number,
  cx: number,
  cy: number,
): {x: number; y: number; depth: number} {
  const cosY = Math.cos(yaw)
  const sinY = Math.sin(yaw)
  const rx = x * cosY - z * sinY
  const rz = x * sinY + z * cosY
  const cosP = Math.cos(pitch)
  const sinP = Math.sin(pitch)
  const py = y * cosP - rz * sinP
  const pz = y * sinP + rz * cosP
  const persp = 1 / (1 + pz * 0.24)
  return {
    x: cx + rx * scale * persp,
    y: cy - py * scale * persp,
    depth: pz,
  }
}

export function drawCornerBrackets(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  len: number,
  strokeStyle: string,
  lineWidth = 1.25,
): void {
  const l = Math.min(len, w * 0.4, h * 0.4)
  ctx.save()
  ctx.strokeStyle = strokeStyle
  ctx.lineWidth = lineWidth
  ctx.beginPath()
  // Top-left
  ctx.moveTo(x, y + l)
  ctx.lineTo(x, y)
  ctx.lineTo(x + l, y)
  // Top-right
  ctx.moveTo(x + w - l, y)
  ctx.lineTo(x + w, y)
  ctx.lineTo(x + w, y + l)
  // Bottom-right
  ctx.moveTo(x + w, y + h - l)
  ctx.lineTo(x + w, y + h)
  ctx.lineTo(x + w - l, y + h)
  // Bottom-left
  ctx.moveTo(x + l, y + h)
  ctx.lineTo(x, y + h)
  ctx.lineTo(x, y + h - l)
  ctx.stroke()
  ctx.restore()
}

export function drawTagBadge(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  text: string,
  bg: string,
  fg: string,
  font: string,
): number {
  ctx.save()
  ctx.font = font
  const padX = 5
  const h = 15
  const w = Math.ceil(ctx.measureText(text).width) + padX * 2
  ctx.fillStyle = bg
  ctx.fillRect(x, y, w, h)
  ctx.fillStyle = fg
  ctx.textBaseline = "middle"
  ctx.textAlign = "left"
  ctx.fillText(text, x + padX, y + h * 0.5 + 0.5)
  ctx.restore()
  return w
}

export function drawSparkBars(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  bars: number[],
  activeColor: string,
  baseColor: string,
  phase = 0,
): void {
  if (bars.length === 0) return
  ctx.save()
  const count = bars.length
  const step = w / count
  const barW = Math.max(1.5, step - 1.5)
  // Subtle baseline
  ctx.fillStyle = baseColor
  ctx.fillRect(x, y + h - 1, w, 1)
  for (let i = 0; i < count; i++) {
    const val = bars[i] ?? 0.2
    const pulse = 0.85 + 0.15 * Math.sin(phase * 2.2 + i * 0.9)
    const bh = Math.max(1.5, Math.min(h - 1, val * pulse * h))
    ctx.fillStyle = i >= count - 2 ? activeColor : baseColor
    ctx.fillRect(x + i * step, y + h - bh, barW, bh)
  }
  ctx.restore()
}
