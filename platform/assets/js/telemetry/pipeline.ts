import {
  clamp,
  cubicPoint,
  drawCornerBrackets,
  drawSparkBars,
  easeOutQuint,
  lerp,
  prefersReducedMotion,
  rgba,
  toneColor,
  type LockInfo,
  type PipelineEdge,
  type PipelineFinding,
  type PipelineNode,
  type PipelinePayload,
  type Point2D,
  type StageRenderer,
  type TelemetryPalette,
} from "./palette"

export type PipelineMode = "bezier" | "radial"

export type NodeBox = {
  node: PipelineNode
  x: number
  y: number
  w: number
  h: number
}

export type PipelineLayout = {
  boxes: Map<string, NodeBox>
  stageXs: number[]
  center: Point2D
  radii: number[]
}

export function computePipelineLayout(
  payload: PipelinePayload,
  width: number,
  height: number,
  mode: PipelineMode,
): PipelineLayout {
  const boxes = new Map<string, NodeBox>()
  const compact = width < 560
  const cardW = compact
    ? clamp(Math.floor((width - 28) / 5.7), 56, 76)
    : clamp(Math.floor(width / 7.8), 104, 134)
  const cardH = compact ? 30 : 38
  const topPad = 48
  const bottomPad = 46
  const usableH = Math.max(120, height - topPad - bottomPad)
  const sidePad = compact ? 8 : 22
  const stageCount = Math.max(payload.stages.length, 5)
  const colSpan = Math.max(1, width - sidePad * 2 - cardW)
  const stageXs: number[] = []
  for (let s = 0; s < stageCount; s++) {
    stageXs.push(sidePad + cardW * 0.5 + (colSpan * s) / Math.max(1, stageCount - 1))
  }

  const center = {x: width * 0.5, y: topPad + usableH * 0.49}
  const maxR = Math.min(width * 0.44, usableH * 0.47)
  const radii = [maxR * 0.98, maxR * 0.68, maxR * 0.34, maxR * 0.68, maxR * 0.98]

  const byStage = new Map<number, PipelineNode[]>()
  for (const node of payload.nodes) {
    const list = byStage.get(node.stage) ?? []
    list.push(node)
    byStage.set(node.stage, list)
  }

  if (mode === "bezier") {
    for (let s = 0; s < stageCount; s++) {
      const list = byStage.get(s) ?? []
      const cx = stageXs[s] ?? width * 0.5
      const step = usableH / Math.max(1, list.length + 1)
      for (let i = 0; i < list.length; i++) {
        const node = list[i]!
        // Subtle organic vertical stagger between adjacent columns
        const stagger = list.length === 1 ? 0 : (s % 2 === 1 ? -4 : 4)
        const cy = clamp(topPad + step * (i + 1) + stagger, topPad + cardH * 0.5, height - bottomPad - cardH * 0.5)
        boxes.set(node.id, {node, x: cx, y: cy, w: cardW, h: cardH})
      }
    }
  } else {
    // Radial hub-and-spoke layout: stage 2 (Jev) forms the inner core column,
    // stages 0 & 1 form left outer/mid arcs, stages 3 & 4 form right mid/outer arcs.
    const arcSpecs: Record<number, {r: number; start: number; end: number}> = {
      0: {r: maxR * 0.98, start: Math.PI * 0.72, end: Math.PI * 1.28},
      1: {r: maxR * 0.66, start: Math.PI * 0.66, end: Math.PI * 1.34},
      2: {r: maxR * 0.28, start: -Math.PI * 0.48, end: Math.PI * 0.48},
      3: {r: maxR * 0.66, start: -Math.PI * 0.34, end: Math.PI * 0.34},
      4: {r: maxR * 0.98, start: -Math.PI * 0.38, end: Math.PI * 0.38},
    }
    const radialW = compact ? clamp(Math.floor(width / 5.4), 60, 78) : clamp(Math.floor(width / 9.8), 86, 102)
    const radialH = compact ? 28 : 30

    for (let s = 0; s < stageCount; s++) {
      const list = byStage.get(s) ?? []
      if (s === 2) {
        // Place the core Jev classifiers cleanly stacked vertically down the hub center
        const hubSpan = Math.min(usableH * 0.74, list.length * (radialH + 14))
        const startY = center.y - hubSpan * 0.5 + radialH * 0.5
        const stepY = list.length <= 1 ? 0 : (hubSpan - radialH) / (list.length - 1)
        for (let i = 0; i < list.length; i++) {
          const node = list[i]!
          boxes.set(node.id, {
            node,
            x: center.x,
            y: clamp(startY + stepY * i, topPad + radialH * 0.5, height - bottomPad - radialH * 0.5),
            w: radialW,
            h: radialH,
          })
        }
        continue
      }
      const spec = arcSpecs[s] ?? {r: maxR * 0.75, start: 0, end: Math.PI * 2}
      const rxMult = width > height * 1.25 ? Math.min(1.52, (width * 0.44) / Math.max(1, maxR)) : 1.05
      for (let i = 0; i < list.length; i++) {
        const node = list[i]!
        const frac = list.length <= 1 ? 0.5 : i / (list.length - 1)
        const angle = lerp(spec.start, spec.end, frac)
        const rx = spec.r * rxMult
        const ry = spec.r * 0.94
        const cx = clamp(center.x + Math.cos(angle) * rx, radialW * 0.5 + 8, width - radialW * 0.5 - 8)
        const cy = clamp(center.y + Math.sin(angle) * ry, topPad + radialH * 0.5, height - bottomPad - radialH * 0.5)
        boxes.set(node.id, {node, x: cx, y: cy, w: radialW, h: radialH})
      }
    }
  }

  return {boxes, stageXs, center, radii}
}

type EdgeParticle = {
  edgeIdx: number
  t: number
  speed: number
  size: number
  bright: boolean
}

type PipelineCallbacks = {
  onLock: (lock: LockInfo | null) => void
  onFocusFinding: (findingId: string | null) => void
  onNavigate?: (href: string, patch?: boolean) => void
}

export function createPipelineRenderer(
  canvas: HTMLCanvasElement,
  initialPayload: PipelinePayload,
  palette: TelemetryPalette,
  callbacks: PipelineCallbacks,
  initialMode: PipelineMode = "bezier",
): StageRenderer {
  const ctx = canvas.getContext("2d")
  let payload = initialPayload
  let mode: PipelineMode = initialMode
  let width = 800
  let height = 420
  let dpr = 1

  let currentLayout = computePipelineLayout(payload, width, height, mode)
  let fromPositions = new Map<string, Point2D>()
  let morphProgress = 1
  const MORPH_DURATION = 0.42

  let hoverNodeId: string | null = null
  let lockedNodeId: string | null = null
  let focusFindingId: string | null = null
  let particles: EdgeParticle[] = []
  let simTime = 0

  const rebuildParticles = () => {
    const next: EdgeParticle[] = []
    payload.edges.forEach((edge, edgeIdx) => {
      const count = clamp(Math.round(2 + edge.weight * 0.65), 2, 11)
      for (let i = 0; i < count; i++) {
        const hash = ((edgeIdx + 1) * 37 + (i + 1) * 97) % 100
        next.push({
          edgeIdx,
          t: (i / count + hash / 420) % 1,
          speed: 0.14 + (hash % 17) * 0.009 + Math.min(edge.weight, 10) * 0.008,
          size: hash % 5 === 0 ? 2.1 : 1.4,
          bright: hash % 4 === 0,
        })
      }
    })
    particles = next
  }

  const snapshotPositions = () => {
    const snap = new Map<string, Point2D>()
    for (const [id, box] of currentLayout.boxes) {
      snap.set(id, {x: box.x, y: box.y})
    }
    return snap
  }

  const getActivePositions = (): Map<string, NodeBox> => {
    if (morphProgress >= 1 || fromPositions.size === 0) return currentLayout.boxes
    const eased = easeOutQuint(morphProgress)
    const blended = new Map<string, NodeBox>()
    for (const [id, box] of currentLayout.boxes) {
      const prev = fromPositions.get(id)
      if (prev) {
        blended.set(id, {
          ...box,
          x: lerp(prev.x, box.x, eased),
          y: lerp(prev.y, box.y, eased),
        })
      } else {
        blended.set(id, box)
      }
    }
    return blended
  }

  const edgeControlPoints = (edge: PipelineEdge, boxes: Map<string, NodeBox>): [Point2D, Point2D, Point2D, Point2D] | null => {
    const a = boxes.get(edge.from)
    const b = boxes.get(edge.to)
    if (!a || !b) return null
    if (mode === "bezier") {
      const p0 = {x: a.x + a.w * 0.5, y: a.y}
      const p3 = {x: b.x - b.w * 0.5, y: b.y}
      const dx = Math.max(24, Math.abs(p3.x - p0.x))
      return [p0, {x: p0.x + dx * 0.48, y: p0.y}, {x: p3.x - dx * 0.48, y: p3.y}, p3]
    }
    const p0 = {x: a.x, y: a.y}
    const p3 = {x: b.x, y: b.y}
    const midX = (p0.x + p3.x) * 0.5
    const midY = (p0.y + p3.y) * 0.5
    const pullX = lerp(midX, currentLayout.center.x, 0.22)
    const pullY = lerp(midY, currentLayout.center.y, 0.22)
    return [p0, {x: pullX, y: p0.y * 0.35 + pullY * 0.65}, {x: pullX, y: p3.y * 0.35 + pullY * 0.65}, p3]
  }

  const activeHighlightSets = (): {nodes: Set<string>; edges: Set<string>; active: boolean} => {
    const hNodes = new Set<string>()
    const hEdges = new Set<string>()

    if (focusFindingId) {
      const finding = payload.findings.find(f => f.id === focusFindingId)
      if (finding) {
        for (const id of finding.path_nodes) hNodes.add(id)
        for (const edge of payload.edges) {
          if (hNodes.has(edge.from) && hNodes.has(edge.to)) hEdges.add(edge.id)
        }
        if (finding.edge_id) hEdges.add(finding.edge_id)
        return {nodes: hNodes, edges: hEdges, active: true}
      }
    }

    const focusNode = hoverNodeId ?? lockedNodeId
    if (!focusNode) return {nodes: hNodes, edges: hEdges, active: false}

    hNodes.add(focusNode)
    // Walk upstream and downstream connected neighbors
    for (let pass = 0; pass < 3; pass++) {
      for (const edge of payload.edges) {
        if (hNodes.has(edge.from) || hNodes.has(edge.to)) {
          hEdges.add(edge.id)
        }
      }
      for (const edge of payload.edges) {
        if (hEdges.has(edge.id)) {
          hNodes.add(edge.from)
          hNodes.add(edge.to)
        }
      }
    }
    return {nodes: hNodes, edges: hEdges, active: true}
  }

  const emitLock = () => {
    if (focusFindingId) {
      const finding = payload.findings.find(f => f.id === focusFindingId)
      if (finding) {
        callbacks.onLock({
          code: finding.code,
          title: finding.title,
          meta: `${finding.badge} · ${finding.sub}`,
          tone: finding.tone,
          href: finding.href,
        })
        return
      }
    }
    const id = lockedNodeId ?? hoverNodeId
    if (!id) {
      callbacks.onLock(null)
      return
    }
    const node = payload.nodes.find(n => n.id === id)
    if (!node) {
      callbacks.onLock(null)
      return
    }
    callbacks.onLock({
      code: node.code,
      title: node.title,
      meta: `${node.count} records · stage 0${node.stage + 1}`,
      tone: node.tone,
      href: node.href,
    })
  }

  const hitTestNode = (mx: number, my: number): PipelineNode | null => {
    const boxes = getActivePositions()
    for (const box of boxes.values()) {
      if (
        mx >= box.x - box.w * 0.5 - 4 &&
        mx <= box.x + box.w * 0.5 + 4 &&
        my >= box.y - box.h * 0.5 - 4 &&
        my <= box.y + box.h * 0.5 + 4
      ) {
        return box.node
      }
    }
    return null
  }

  const pointerPos = (event: PointerEvent): Point2D => {
    const rect = canvas.getBoundingClientRect()
    return {x: event.clientX - rect.left, y: event.clientY - rect.top}
  }

  const onPointerMove = (event: PointerEvent) => {
    const pt = pointerPos(event)
    const hit = hitTestNode(pt.x, pt.y)
    const nextId = hit ? hit.id : null
    if (nextId !== hoverNodeId) {
      hoverNodeId = nextId
      canvas.style.cursor = nextId ? "pointer" : "default"
      emitLock()
    }
  }

  const onPointerLeave = () => {
    if (hoverNodeId !== null) {
      hoverNodeId = null
      canvas.style.cursor = "default"
      emitLock()
    }
  }

  const onClick = (event: MouseEvent) => {
    const rect = canvas.getBoundingClientRect()
    const hit = hitTestNode(event.clientX - rect.left, event.clientY - rect.top)
    if (hit) {
      focusFindingId = null
      callbacks.onFocusFinding(null)
      if (lockedNodeId === hit.id && hit.href && callbacks.onNavigate) {
        callbacks.onNavigate(hit.href, false)
        return
      }
      lockedNodeId = lockedNodeId === hit.id ? null : hit.id
      emitLock()
    } else {
      lockedNodeId = null
      focusFindingId = null
      callbacks.onFocusFinding(null)
      emitLock()
    }
  }

  canvas.addEventListener("pointermove", onPointerMove)
  canvas.addEventListener("pointerleave", onPointerLeave)
  canvas.addEventListener("click", onClick)
  rebuildParticles()

  const drawTopRuler = (c: CanvasRenderingContext2D) => {
    c.save()
    c.strokeStyle = rgba(palette.border, 0.7)
    c.lineWidth = 1
    c.beginPath()
    c.moveTo(0, 12)
    c.lineTo(width, 12)
    c.stroke()
    // Fine graduation ticks across top border
    const tickStep = 24
    c.beginPath()
    for (let x = 12; x < width; x += tickStep) {
      const tall = x % (tickStep * 4) === 12
      c.moveTo(x, 12)
      c.lineTo(x, tall ? 6 : 9)
    }
    c.strokeStyle = rgba(palette.inkDim, 0.45)
    c.stroke()
    c.restore()
  }

  const drawStageGuides = (c: CanvasRenderingContext2D) => {
    c.save()
    if (mode === "bezier") {
      c.setLineDash([2, 4])
      c.strokeStyle = rgba(palette.grid, 0.95)
      c.lineWidth = 1
      for (const sx of currentLayout.stageXs) {
        c.beginPath()
        c.moveTo(sx, 36)
        c.lineTo(sx, height - 34)
        c.stroke()
      }
      c.setLineDash([])
      c.textAlign = "center"
      for (const stage of payload.stages) {
        const sx = currentLayout.stageXs[stage.index]
        if (sx === undefined) continue
        c.font = `500 9.5px ${palette.monoFont}`
        c.fillStyle = rgba(palette.inkMuted, 0.9)
        const label = width < 520 ? `0${stage.index + 1}` : stage.label
        c.fillText(label, sx, 25)
        if (width >= 520) {
          c.font = `400 8.5px ${palette.monoFont}`
          c.fillStyle = rgba(palette.inkDim, 0.9)
          c.fillText(`n=${stage.count} · ${String(stage.volume).padStart(3, "0")}`, sx, 36)
        }
      }
    } else {
      // Radial concentric rings
      const {center, radii} = currentLayout
      c.strokeStyle = rgba(palette.grid, 0.95)
      c.lineWidth = 1
      for (const r of [radii[2]!, radii[1]!, radii[0]!]) {
        c.beginPath()
        c.ellipse(center.x, center.y, r * (width > height * 1.3 ? 1.18 : 1.0), r * 0.92, 0, 0, Math.PI * 2)
        c.stroke()
      }
      // Subtle radial axis hairlines
      c.setLineDash([2, 5])
      c.strokeStyle = rgba(palette.inkDim, 0.28)
      c.beginPath()
      c.moveTo(16, center.y)
      c.lineTo(width - 16, center.y)
      c.moveTo(center.x, 22)
      c.lineTo(center.x, height - 34)
      c.stroke()
      c.setLineDash([])
      c.font = `500 9px ${palette.monoFont}`
      c.fillStyle = rgba(palette.inkDim, 0.85)
      c.textAlign = "center"
      c.fillText("RADIAL.HUB // JEV CORE", center.x, 26)
    }
    c.restore()
  }

  const drawThroughputBar = (c: CanvasRenderingContext2D) => {
    const samples = payload.throughput
    if (samples.length < 2) return
    const barY = height - 24
    const barH = 14
    const leftX = 96
    const rightX = width - 16
    if (rightX - leftX < 60) return

    c.save()
    c.font = `500 8.5px ${palette.monoFont}`
    c.fillStyle = rgba(palette.inkDim, 0.9)
    c.textAlign = "left"
    c.textBaseline = "middle"
    c.fillText("THROUGHPUT", 14, barY + barH * 0.5)

    c.strokeStyle = rgba(palette.border, 0.85)
    c.lineWidth = 1
    c.beginPath()
    c.moveTo(leftX, barY + barH)
    c.lineTo(rightX, barY + barH)
    c.stroke()

    const step = (rightX - leftX) / (samples.length - 1)
    c.beginPath()
    for (let i = 0; i < samples.length; i++) {
      const idx = (i + Math.floor(simTime * 3.5)) % samples.length
      const v = samples[idx] ?? 0.3
      const wave = clamp(v + 0.08 * Math.sin(simTime * 2.4 + i * 0.6), 0.08, 1)
      const x = leftX + i * step
      const y = barY + barH - wave * barH
      if (i === 0) c.moveTo(x, y)
      else c.lineTo(x, y)
    }
    c.strokeStyle = rgba(palette.fact, 0.72)
    c.lineWidth = 1.2
    c.stroke()
    c.restore()
  }

  const drawFlaggedReticles = (
    c: CanvasRenderingContext2D,
    boxes: Map<string, NodeBox>,
    highlight: {nodes: Set<string>; edges: Set<string>; active: boolean},
  ) => {
    const edgeById = new Map(payload.edges.map(e => [e.id, e]))
    const activeFindings: Array<{finding: PipelineFinding; edge: PipelineEdge}> = []
    const usedEdges = new Set<string>()
    const maxCount = focusFindingId ? 1 : 2

    const pickEdgeFor = (finding: PipelineFinding): PipelineEdge | null => {
      if (finding.edge_id && !usedEdges.has(finding.edge_id)) {
        const direct = edgeById.get(finding.edge_id)
        if (direct) return direct
      }
      // Walk finding's path pairs for an unused edge so floating reticles stay well separated
      for (let i = 0; i < finding.path_nodes.length - 1; i++) {
        const a = finding.path_nodes[i]
        const b = finding.path_nodes[i + 1]
        const match = payload.edges.find(e => e.from === a && e.to === b && !usedEdges.has(e.id))
        if (match) return match
      }
      return payload.edges.find(e => !usedEdges.has(e.id)) ?? null
    }

    const candidates: PipelineFinding[] = []
    if (focusFindingId) {
      const sel = payload.findings.find(f => f.id === focusFindingId)
      if (sel) candidates.push(sel)
    } else {
      // Prioritize Signal/Fact/Hype labeled findings over generic intake
      const ranked = [...payload.findings].sort((a, b) => {
        const score = (f: PipelineFinding) =>
          f.tone === "signal" ? 3 : f.tone === "fact" ? 2 : f.tone === "hype" ? 1 : 0
        return score(b) - score(a)
      })
      candidates.push(...ranked)
    }

    for (const finding of candidates) {
      if (activeFindings.length >= maxCount) break
      const edge = pickEdgeFor(finding)
      if (!edge) continue
      usedEdges.add(edge.id)
      activeFindings.push({finding, edge})
    }

    const compact = width < 580
    activeFindings.forEach(({finding, edge}, idx) => {
      const pts = edgeControlPoints(edge, boxes)
      if (!pts) return
      const focused = finding.id === focusFindingId
      // Keep floating reticles centered in the open Bezier gap between columns
      const t = ((0.18 + idx * 0.19 + simTime * 0.065) % 0.36) + 0.18
      const pos = cubicPoint(pts[0], pts[1], pts[2], pts[3], t)
      const col = toneColor(palette, finding.tone)
      const alpha = highlight.active && !focused ? 0.35 : 0.96

      drawCornerBrackets(c, pos.x - 10, pos.y - 10, 20, 20, 5, rgba(col, alpha), focused ? 1.5 : 1.15)

      c.save()
      c.fillStyle = rgba(col, alpha)
      c.translate(pos.x, pos.y)
      c.rotate(Math.PI / 4)
      c.fillRect(-2.5, -2.5, 5, 5)
      c.restore()

      if (!compact || focused) {
        c.save()
        const boxW = 122
        const placeAbove = true
        const tx = clamp(pos.x - boxW * 0.5, 10, width - boxW - 10)
        const ty = placeAbove ? clamp(pos.y - 36, 42, height - 60) : clamp(pos.y + 14, 42, height - 56)
        // Dark backing plate so callout stays razor-legible over crossing lanes
        c.fillStyle = rgba(palette.bg, 0.88)
        c.fillRect(tx - 4, ty - 2, boxW, 24)
        c.font = `600 8.5px ${palette.monoFont}`
        c.textAlign = "left"
        c.textBaseline = "top"
        c.fillStyle = rgba(palette.ink, alpha)
        c.fillText(`${finding.code}`, tx, ty)
        const codeW = c.measureText(`${finding.code} `).width
        c.fillStyle = rgba(col, alpha)
        c.fillText(finding.badge, tx + codeW, ty)
        c.font = `400 8px ${palette.monoFont}`
        c.fillStyle = rgba(palette.inkMuted, alpha * 0.88)
        c.fillText(finding.hop_label, tx, ty + 11)
        c.restore()
      }
    })
  }

  return {
    updateData(next: unknown) {
      payload = next as PipelinePayload
      fromPositions = snapshotPositions()
      currentLayout = computePipelineLayout(payload, width, height, mode)
      morphProgress = 1
      rebuildParticles()
      emitLock()
    },

    setMode(nextMode: string) {
      const m: PipelineMode = nextMode === "radial" ? "radial" : "bezier"
      if (m === mode) return
      fromPositions = snapshotPositions()
      mode = m
      currentLayout = computePipelineLayout(payload, width, height, mode)
      morphProgress = prefersReducedMotion() ? 1 : 0
    },

    setFocus(id: string | null) {
      focusFindingId = id
      if (id) lockedNodeId = null
      emitLock()
    },

    fit() {
      lockedNodeId = null
      focusFindingId = null
      callbacks.onFocusFinding(null)
      emitLock()
    },

    resize(w: number, h: number) {
      width = Math.max(240, w)
      height = Math.max(200, h)
      dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      currentLayout = computePipelineLayout(payload, width, height, mode)
      morphProgress = 1
    },

    render(_timeMs: number, dtSec: number, paused: boolean) {
      if (!ctx) return
      const reduced = prefersReducedMotion()
      if (!paused && !reduced) {
        simTime += dtSec
        if (morphProgress < 1) {
          morphProgress = clamp(morphProgress + dtSec / MORPH_DURATION, 0, 1)
        }
        for (const p of particles) {
          p.t = (p.t + p.speed * dtSec) % 1
        }
      } else if (morphProgress < 1) {
        morphProgress = 1
      }

      ctx.save()
      ctx.scale(dpr, dpr)
      ctx.fillStyle = rgba(palette.bg, 1)
      ctx.fillRect(0, 0, width, height)

      drawTopRuler(ctx)
      drawStageGuides(ctx)

      const boxes = getActivePositions()
      const highlight = activeHighlightSets()

      // 1. Cubic Bezier lanes
      for (const edge of payload.edges) {
        const pts = edgeControlPoints(edge, boxes)
        if (!pts) continue
        const isHit = highlight.edges.has(edge.id)
        const alpha = highlight.active ? (isHit ? 0.72 : 0.08) : 0.24
        const strokeRgb = isHit ? toneColor(palette, edge.tone) : palette.inkMuted

        ctx.save()
        ctx.beginPath()
        ctx.moveTo(pts[0].x, pts[0].y)
        ctx.bezierCurveTo(pts[1].x, pts[1].y, pts[2].x, pts[2].y, pts[3].x, pts[3].y)
        ctx.strokeStyle = rgba(strokeRgb, alpha)
        ctx.lineWidth = isHit ? 1.5 : 0.95
        ctx.stroke()
        ctx.restore()
      }

      // 2. Flowing luminous micro-particles along lanes
      for (const p of particles) {
        const edge = payload.edges[p.edgeIdx]
        if (!edge) continue
        const pts = edgeControlPoints(edge, boxes)
        if (!pts) continue
        const isHit = highlight.edges.has(edge.id)
        if (highlight.active && !isHit) continue
        const col = p.bright || isHit ? toneColor(palette, edge.tone) : palette.particle
        const pos = cubicPoint(pts[0], pts[1], pts[2], pts[3], p.t)

        // Short luminous comet wake behind head
        const tailT = Math.max(0, p.t - 0.025)
        const tail = cubicPoint(pts[0], pts[1], pts[2], pts[3], tailT)
        ctx.save()
        ctx.strokeStyle = rgba(col, isHit ? 0.55 : 0.32)
        ctx.lineWidth = p.size * 0.85
        ctx.beginPath()
        ctx.moveTo(tail.x, tail.y)
        ctx.lineTo(pos.x, pos.y)
        ctx.stroke()

        ctx.fillStyle = rgba(p.bright ? palette.ink : col, isHit ? 0.98 : 0.82)
        ctx.beginPath()
        ctx.arc(pos.x, pos.y, p.size, 0, Math.PI * 2)
        ctx.fill()
        ctx.restore()
      }

      // 3. Rectangular telemetry node cards with embedded micro sparklines
      for (const box of boxes.values()) {
        const {node, x, y, w, h} = box
        const left = x - w * 0.5
        const top = y - h * 0.5
        const isHovered = node.id === hoverNodeId || node.id === lockedNodeId
        const isHit = highlight.nodes.has(node.id)
        const dimmed = highlight.active && !isHit
        const col = toneColor(palette, node.tone)

        ctx.save()
        ctx.globalAlpha = dimmed ? 0.34 : 1
        ctx.fillStyle = rgba(isHovered ? palette.surfaceHover : palette.surface, 0.96)
        ctx.fillRect(left, top, w, h)

        ctx.strokeStyle = isHovered
          ? rgba(col, 0.95)
          : isHit
            ? rgba(col, 0.65)
            : rgba(palette.borderStrong, 0.88)
        ctx.lineWidth = isHovered ? 1.4 : 1
        ctx.strokeRect(left + 0.5, top + 0.5, w - 1, h - 1)

        // Tiny port ticks on left and right edges
        ctx.fillStyle = rgba(col, 0.8)
        ctx.fillRect(left - 1.5, y - 1.5, 3, 3)
        ctx.fillRect(left + w - 1.5, y - 1.5, 3, 3)

        // Monospace node label top-left
        ctx.font = `500 ${w < 92 ? 8.5 : 9.5}px ${palette.monoFont}`
        ctx.fillStyle = rgba(palette.ink, 0.95)
        ctx.textAlign = "left"
        ctx.textBaseline = "top"
        const maxChars = Math.max(7, Math.floor((w - 14) / 6))
        const text = node.label.length > maxChars ? `${node.label.slice(0, maxChars - 1)}…` : node.label
        ctx.fillText(text, left + 7, top + 5)

        // Micro sparkline bars bottom-left + right-aligned tabular counter bottom-right
        const countStr = String(node.count).padStart(4, "0")
        const countW = w < 92 ? 26 : 34
        const sparkW = Math.max(18, w - countW - 18)
        drawSparkBars(
          ctx,
          left + 7,
          top + h - 14,
          sparkW,
          9,
          node.spark,
          rgba(col, 0.92),
          rgba(palette.inkMuted, 0.48),
          simTime,
        )

        ctx.font = `400 ${w < 92 ? 8 : 8.5}px ${palette.monoFont}`
        ctx.fillStyle = rgba(palette.inkMuted, 0.92)
        ctx.textAlign = "right"
        ctx.textBaseline = "bottom"
        ctx.fillText(countStr, left + w - 6, top + h - 5)

        if (isHovered) {
          drawCornerBrackets(ctx, left - 4, top - 4, w + 8, h + 8, 6, rgba(col, 0.92), 1.25)
        }
        ctx.restore()
      }

      // 4. Flagged in-flight packet reticles float cleanly above lanes and cards
      drawFlaggedReticles(ctx, boxes, highlight)

      drawThroughputBar(ctx)
      ctx.restore()
    },

    destroy() {
      canvas.removeEventListener("pointermove", onPointerMove)
      canvas.removeEventListener("pointerleave", onPointerLeave)
      canvas.removeEventListener("click", onClick)
    },
  }
}
