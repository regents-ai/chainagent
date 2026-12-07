import {
  clamp,
  drawCornerBrackets,
  drawTagBadge,
  lerp,
  prefersReducedMotion,
  rgba,
  toneColor,
  type ChainGraphEdge,
  type ChainGraphNode,
  type ChainPayload,
  type LockInfo,
  type Point2D,
  type StageRenderer,
  type TelemetryPalette,
} from "./palette"

export type ChainNodePos = {
  node: ChainGraphNode
  x: number
  y: number
}

export type ChainLayout = {
  positions: Map<string, ChainNodePos>
  hopXs: number[]
  hopCount: number
}

export function computeChainLayout(
  payload: ChainPayload,
  width: number,
  height: number,
): ChainLayout {
  const positions = new Map<string, ChainNodePos>()
  const hopCount = Math.max(payload.hops, 1)
  const padLeft = width < 520 ? 44 : 68
  const padRight = width < 520 ? 48 : 96
  const padTop = 52
  const padBottom = 46
  const usableW = Math.max(120, width - padLeft - padRight)
  const usableH = Math.max(120, height - padTop - padBottom)

  const hopXs: number[] = []
  for (let h = 0; h <= hopCount; h++) {
    hopXs.push(padLeft + (usableW * h) / hopCount)
  }

  const byHop = new Map<number, ChainGraphNode[]>()
  for (const node of payload.nodes) {
    const h = clamp(node.hop, 0, hopCount)
    const list = byHop.get(h) ?? []
    list.push(node)
    byHop.set(h, list)
  }

  for (let h = 0; h <= hopCount; h++) {
    const list = byHop.get(h) ?? []
    const baseX = hopXs[h] ?? padLeft
    const step = usableH / Math.max(1, list.length + 1)
    for (let i = 0; i < list.length; i++) {
      const node = list[i]!
      // Slight organic horizontal stagger within crowded hop columns to avoid label collisions
      const jitterX = list.length <= 2 || h === 0 ? 0 : ((i % 2 === 0 ? -1 : 1) * Math.min(22, usableW / (hopCount * 5)))
      const y = padTop + step * (i + 1)
      positions.set(node.id, {node, x: baseX + jitterX, y})
    }
  }

  return {positions, hopXs, hopCount}
}

type EdgeStreak = {
  edgeIdx: number
  t: number
  speed: number
  length: number
}

type ChainCallbacks = {
  onLock: (lock: LockInfo | null) => void
  onFocusNode: (nodeId: string | null) => void
  onNavigate?: (href: string, patch?: boolean) => void
  onDragState?: (dragging: boolean) => void
}

export function createChainGraphRenderer(
  canvas: HTMLCanvasElement,
  initialPayload: ChainPayload,
  palette: TelemetryPalette,
  callbacks: ChainCallbacks,
): StageRenderer {
  const ctx = canvas.getContext("2d")
  let payload = initialPayload
  let width = 800
  let height = 420
  let dpr = 1
  let layout = computeChainLayout(payload, width, height)

  let panX = 0
  let panY = 0
  let zoom = 1
  let dragging = false
  let movedDuringDrag = false
  let dragStartX = 0
  let dragStartY = 0
  let panStartX = 0
  let panStartY = 0

  let hoverNodeId: string | null = null
  let railFocusId: string | null = null
  let selectedNodeId: string | null = payload.selected_id
  let simTime = 0
  let streaks: EdgeStreak[] = []

  const rebuildStreaks = () => {
    const list: EdgeStreak[] = []
    payload.edges.forEach((_edge, idx) => {
      const count = 2
      for (let i = 0; i < count; i++) {
        const hash = ((idx + 1) * 53 + (i + 1) * 29) % 100
        list.push({
          edgeIdx: idx,
          t: (i * 0.5 + hash / 200) % 1,
          speed: 0.22 + (hash % 15) * 0.014,
          length: 0.09 + (hash % 7) * 0.015,
        })
      }
    })
    streaks = list
  }

  const worldToScreen = (pt: Point2D): Point2D => ({
    x: (pt.x - width * 0.5) * zoom + width * 0.5 + panX,
    y: (pt.y - height * 0.5) * zoom + height * 0.5 + panY,
  })

  const screenToWorld = (sx: number, sy: number): Point2D => ({
    x: (sx - panX - width * 0.5) / zoom + width * 0.5,
    y: (sy - panY - height * 0.5) / zoom + height * 0.5,
  })

  const activeFocusId = (): string | null => hoverNodeId ?? railFocusId ?? selectedNodeId

  const collectLineage = (targetId: string): {nodes: Set<string>; edges: Set<string>} => {
    const nodes = new Set<string>([targetId])
    const edges = new Set<string>()
    // Walk ancestors
    const upQueue = [targetId]
    while (upQueue.length > 0) {
      const cur = upQueue.shift()!
      for (const e of payload.edges) {
        if (e.to === cur && !edges.has(e.id)) {
          edges.add(e.id)
          if (!nodes.has(e.from)) {
            nodes.add(e.from)
            upQueue.push(e.from)
          }
        }
      }
    }
    // Walk descendants
    const downQueue = [targetId]
    while (downQueue.length > 0) {
      const cur = downQueue.shift()!
      for (const e of payload.edges) {
        if (e.from === cur && !edges.has(e.id)) {
          edges.add(e.id)
          if (!nodes.has(e.to)) {
            nodes.add(e.to)
            downQueue.push(e.to)
          }
        }
      }
    }
    return {nodes, edges}
  }

  const emitLock = () => {
    const id = activeFocusId()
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
      meta: `HOP ${node.hop} · ${node.meta}`,
      tone: node.tone,
      href: node.href,
      patch: node.patch,
    })
  }

  const hitTest = (sx: number, sy: number): ChainGraphNode | null => {
    const wpt = screenToWorld(sx, sy)
    const radius = 18 / zoom
    let closest: ChainGraphNode | null = null
    let bestD2 = radius * radius
    for (const pos of layout.positions.values()) {
      const dx = pos.x - wpt.x
      const dy = pos.y - wpt.y
      const d2 = dx * dx + dy * dy
      if (d2 <= bestD2) {
        bestD2 = d2
        closest = pos.node
      }
    }
    return closest
  }

  const onPointerDown = (event: PointerEvent) => {
    if (event.button !== 0) return
    dragging = true
    movedDuringDrag = false
    dragStartX = event.clientX
    dragStartY = event.clientY
    panStartX = panX
    panStartY = panY
    canvas.setPointerCapture(event.pointerId)
    callbacks.onDragState?.(true)
  }

  const onPointerMove = (event: PointerEvent) => {
    const rect = canvas.getBoundingClientRect()
    const sx = event.clientX - rect.left
    const sy = event.clientY - rect.top

    if (dragging) {
      const dx = event.clientX - dragStartX
      const dy = event.clientY - dragStartY
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringDrag = true
      panX = panStartX + dx
      panY = panStartY + dy
      return
    }

    const hit = hitTest(sx, sy)
    const nextId = hit ? hit.id : null
    if (nextId !== hoverNodeId) {
      hoverNodeId = nextId
      canvas.style.cursor = nextId ? "pointer" : "grab"
      callbacks.onFocusNode(nextId ?? selectedNodeId)
      emitLock()
    }
  }

  const onPointerUp = (event: PointerEvent) => {
    if (dragging) {
      dragging = false
      if (canvas.hasPointerCapture(event.pointerId)) {
        canvas.releasePointerCapture(event.pointerId)
      }
      callbacks.onDragState?.(false)
    }
    if (movedDuringDrag) return
    const rect = canvas.getBoundingClientRect()
    const hit = hitTest(event.clientX - rect.left, event.clientY - rect.top)
    if (hit) {
      selectedNodeId = hit.id
      callbacks.onFocusNode(hit.id)
      emitLock()
      if (hit.href && callbacks.onNavigate) {
        callbacks.onNavigate(hit.href, Boolean(hit.patch))
      }
    }
  }

  const onPointerLeave = () => {
    if (!dragging && hoverNodeId !== null) {
      hoverNodeId = null
      callbacks.onFocusNode(selectedNodeId)
      emitLock()
    }
  }

  const onWheel = (event: WheelEvent) => {
    event.preventDefault()
    const rect = canvas.getBoundingClientRect()
    const mx = event.clientX - rect.left
    const my = event.clientY - rect.top
    const before = screenToWorld(mx, my)
    const factor = event.deltaY < 0 ? 1.12 : 0.89
    zoom = clamp(zoom * factor, 0.65, 2.4)
    const after = worldToScreen(before)
    panX += mx - after.x
    panY += my - after.y
  }

  canvas.addEventListener("pointerdown", onPointerDown)
  canvas.addEventListener("pointermove", onPointerMove)
  canvas.addEventListener("pointerup", onPointerUp)
  canvas.addEventListener("pointerleave", onPointerLeave)
  canvas.addEventListener("wheel", onWheel, {passive: false})
  rebuildStreaks()

  const drawRadarBackdrop = (c: CanvasRenderingContext2D) => {
    c.save()
    // Subtle left & right concentric radar scope circles (echoing Still #2)
    const leftCenter = worldToScreen({x: layout.hopXs[0] ?? 68, y: height * 0.52})
    const rightCenter = worldToScreen({x: layout.hopXs[layout.hopCount] ?? width - 90, y: height * 0.48})
    const baseR = Math.min(width, height) * 0.36 * zoom

    c.strokeStyle = rgba(palette.grid, 0.95)
    c.lineWidth = 1
    for (const mult of [0.58, 1.0]) {
      c.beginPath()
      c.arc(leftCenter.x, leftCenter.y, baseR * mult, 0, Math.PI * 2)
      c.stroke()
    }
    c.beginPath()
    c.arc(rightCenter.x, rightCenter.y, baseR * 0.82, 0, Math.PI * 2)
    c.stroke()

    // Vertical dashed hop columns
    c.setLineDash([2, 5])
    c.strokeStyle = rgba(palette.inkDim, 0.25)
    for (let h = 0; h <= layout.hopCount; h++) {
      const sp = worldToScreen({x: layout.hopXs[h] ?? 0, y: 0})
      c.beginPath()
      c.moveTo(sp.x, 30)
      c.lineTo(sp.x, height - 22)
      c.stroke()
    }
    c.setLineDash([])

    // Hop labels along top
    c.font = `500 9px ${palette.monoFont}`
    c.fillStyle = rgba(palette.inkDim, 0.92)
    c.textAlign = "center"
    c.textBaseline = "top"
    for (let h = 0; h <= layout.hopCount; h++) {
      const sp = worldToScreen({x: layout.hopXs[h] ?? 0, y: 0})
      if (sp.x < 12 || sp.x > width - 12) continue
      c.fillText(`HOP ${h}`, sp.x, 12)
    }
    c.restore()
  }

  const drawNodeGlyph = (
    c: CanvasRenderingContext2D,
    node: ChainGraphNode,
    sx: number,
    sy: number,
    active: boolean,
  ) => {
    const col = toneColor(palette, node.tone)
    c.save()
    switch (node.kind) {
      case "claim": {
        c.strokeStyle = rgba(palette.ink, active ? 0.95 : 0.72)
        c.lineWidth = 1.2
        c.beginPath()
        c.arc(sx, sy, 9.5, 0, Math.PI * 2)
        c.stroke()
        c.strokeStyle = rgba(col, 0.85)
        c.beginPath()
        c.arc(sx, sy, 5.5, 0, Math.PI * 2)
        c.stroke()
        c.fillStyle = rgba(palette.ink, 0.96)
        c.beginPath()
        c.arc(sx, sy, 2.2, 0, Math.PI * 2)
        c.fill()
        break
      }
      case "evidence": {
        const s = active ? 7 : 5.5
        c.fillStyle = rgba(col, 0.94)
        c.fillRect(sx - s * 0.5, sy - s * 0.5, s, s)
        break
      }
      case "series": {
        const r = active ? 6 : 4.8
        c.translate(sx, sy)
        c.rotate(Math.PI / 4)
        c.strokeStyle = rgba(col, 0.95)
        c.lineWidth = 1.4
        c.fillStyle = rgba(palette.bg, 1)
        c.fillRect(-r * 0.7, -r * 0.7, r * 1.4, r * 1.4)
        c.strokeRect(-r * 0.7, -r * 0.7, r * 1.4, r * 1.4)
        break
      }
      case "supports":
      case "disputes": {
        const r = active ? 6.5 : 5.2
        c.strokeStyle = rgba(col, 0.45)
        c.lineWidth = 1
        c.beginPath()
        c.arc(sx, sy, r + 3.5, 0, Math.PI * 2)
        c.stroke()
        c.fillStyle = rgba(col, 0.96)
        c.beginPath()
        c.moveTo(sx, sy - r)
        c.lineTo(sx + r * 0.9, sy + r * 0.75)
        c.lineTo(sx - r * 0.9, sy + r * 0.75)
        c.closePath()
        c.fill()
        break
      }
      case "chain": {
        c.strokeStyle = rgba(col, 0.92)
        c.lineWidth = 1.25
        c.strokeRect(sx - 5, sy - 5, 10, 10)
        c.fillStyle = rgba(col, 0.9)
        c.fillRect(sx - 2, sy - 2, 4, 4)
        break
      }
      default: {
        // Point node: open circle with center dot
        c.fillStyle = rgba(palette.bg, 1)
        c.strokeStyle = rgba(palette.ink, active ? 0.96 : 0.72)
        c.lineWidth = 1.25
        c.beginPath()
        c.arc(sx, sy, active ? 5.2 : 4.2, 0, Math.PI * 2)
        c.fill()
        c.stroke()
        c.fillStyle = rgba(col, 0.9)
        c.beginPath()
        c.arc(sx, sy, 1.5, 0, Math.PI * 2)
        c.fill()
      }
    }
    c.restore()
  }

  const drawEdge = (
    c: CanvasRenderingContext2D,
    edge: ChainGraphEdge,
    a: Point2D,
    b: Point2D,
    isHit: boolean,
    anyFocus: boolean,
  ) => {
    const col = toneColor(palette, edge.tone)
    const alpha = anyFocus ? (isHit ? 0.78 : 0.1) : 0.28
    c.save()
    if (edge.relation === "contradicts" || edge.relation === "stance_disputes") {
      c.setLineDash([4, 4])
    } else if (edge.relation === "related") {
      c.setLineDash([2, 3])
    }
    c.strokeStyle = rgba(isHit ? col : palette.inkMuted, alpha)
    c.lineWidth = isHit ? 1.45 : 0.9
    c.beginPath()
    c.moveTo(a.x, a.y)
    c.lineTo(b.x, b.y)
    c.stroke()
    c.restore()
  }

  return {
    updateData(next: unknown) {
      payload = next as ChainPayload
      selectedNodeId = payload.selected_id
      layout = computeChainLayout(payload, width, height)
      rebuildStreaks()
      emitLock()
    },

    setMode(_mode: string) {
      // Single canonical layered causal mode
    },

    setFocus(id: string | null) {
      railFocusId = id
      emitLock()
    },

    fit() {
      panX = 0
      panY = 0
      zoom = 1
    },

    resize(w: number, h: number) {
      width = Math.max(240, w)
      height = Math.max(200, h)
      dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      layout = computeChainLayout(payload, width, height)
    },

    render(_timeMs: number, dtSec: number, paused: boolean) {
      if (!ctx) return
      const reduced = prefersReducedMotion()
      if (!paused && !reduced) {
        simTime += dtSec
        for (const s of streaks) {
          s.t = (s.t + s.speed * dtSec) % 1
        }
      }

      ctx.save()
      ctx.scale(dpr, dpr)
      ctx.fillStyle = rgba(palette.bg, 1)
      ctx.fillRect(0, 0, width, height)

      drawRadarBackdrop(ctx)

      const focusId = activeFocusId()
      const lineage = focusId ? collectLineage(focusId) : null

      // 1. Causal vectors
      for (const edge of payload.edges) {
        const pa = layout.positions.get(edge.from)
        const pb = layout.positions.get(edge.to)
        if (!pa || !pb) continue
        const sa = worldToScreen(pa)
        const sb = worldToScreen(pb)
        drawEdge(ctx, edge, sa, sb, Boolean(lineage?.edges.has(edge.id)), Boolean(lineage))
      }

      // 2. Directional luminous comet streaks moving cause -> effect (zero gradient allocations/frame)
      ctx.lineWidth = lineage ? 2 : 1.5
      for (const s of streaks) {
        const edge = payload.edges[s.edgeIdx]
        if (!edge) continue
        if (lineage && !lineage.edges.has(edge.id)) continue
        const pa = layout.positions.get(edge.from)
        const pb = layout.positions.get(edge.to)
        if (!pa || !pb) continue
        const sa = worldToScreen(pa)
        const sb = worldToScreen(pb)
        const headT = s.t
        const tailT = Math.max(0, headT - s.length)
        const midT = (tailT + headT) * 0.5
        const x0 = lerp(sa.x, sb.x, tailT)
        const y0 = lerp(sa.y, sb.y, tailT)
        const xm = lerp(sa.x, sb.x, midT)
        const ym = lerp(sa.y, sb.y, midT)
        const x1 = lerp(sa.x, sb.x, headT)
        const y1 = lerp(sa.y, sb.y, headT)
        const col = toneColor(palette, edge.tone)

        ctx.strokeStyle = rgba(col, lineage ? 0.36 : 0.26)
        ctx.beginPath()
        ctx.moveTo(x0, y0)
        ctx.lineTo(xm, ym)
        ctx.stroke()

        ctx.strokeStyle = rgba(col, lineage ? 0.94 : 0.78)
        ctx.beginPath()
        ctx.moveTo(xm, ym)
        ctx.lineTo(x1, y1)
        ctx.stroke()

        ctx.fillStyle = rgba(palette.ink, 0.92)
        ctx.beginPath()
        ctx.arc(x1, y1, 1.4, 0, Math.PI * 2)
        ctx.fill()
      }

      // 3. Geometric node glyphs & concise mono labels
      for (const pos of layout.positions.values()) {
        const {node} = pos
        const sp = worldToScreen(pos)
        const isLocked = node.id === focusId
        const isLineage = !lineage || lineage.nodes.has(node.id)

        ctx.save()
        ctx.globalAlpha = isLineage ? 1 : 0.28
        drawNodeGlyph(ctx, node, sp.x, sp.y, isLocked)

        const showLabel =
          !isLocked &&
          (node.kind === "claim" ||
            node.kind === "supports" ||
            node.kind === "disputes" ||
            payload.nodes.length <= 16 ||
            zoom >= 1.15)

        if (showLabel) {
          ctx.font = `400 9.5px ${palette.monoFont}`
          ctx.fillStyle = rgba(palette.inkMuted, 0.9)
          ctx.textBaseline = "bottom"
          if (node.kind === "supports" || node.kind === "disputes") {
            ctx.textAlign = "left"
            ctx.fillStyle = rgba(toneColor(palette, node.tone), 0.96)
            ctx.fillText(`${node.badge} ${node.label}`, sp.x + 12, sp.y + 4)
          } else {
            ctx.textAlign = "center"
            ctx.fillText(node.label, clamp(sp.x, 42, width - 42), sp.y - 10)
          }
        }
        ctx.restore()

        // Sharp optical target lock + inverted tag badge + label + X/Y telemetry on focused/selected node
        if (isLocked) {
          const col = toneColor(palette, node.tone)
          drawCornerBrackets(ctx, sp.x - 16, sp.y - 13, 32, 26, 6, rgba(col, 0.96), 1.4)
          const badgeFont = `600 8.5px ${palette.monoFont}`
          const badgeY = clamp(sp.y - 33, 28, height - 60)
          const preferLeft = sp.x > width - 160
          ctx.save()
          ctx.font = `500 9.5px ${palette.monoFont}`
          const titleW = Math.ceil(ctx.measureText(node.label).width)
          const estBadgeW = node.code.length * 6 + 12
          const badgeX = preferLeft
            ? clamp(sp.x + 16 - estBadgeW - titleW - 6, 10, width - estBadgeW - 10)
            : clamp(sp.x - 16, 10, width - estBadgeW - titleW - 14)
          const bw = drawTagBadge(
            ctx,
            badgeX,
            badgeY,
            node.code,
            rgba(col, 0.96),
            rgba(palette.bg, 1),
            badgeFont,
          )
          ctx.fillStyle = rgba(palette.ink, 0.98)
          ctx.textAlign = "left"
          ctx.textBaseline = "middle"
          ctx.fillText(node.label, badgeX + bw + 6, badgeY + 7.5)

          ctx.font = `400 8px ${palette.monoFont}`
          ctx.fillStyle = rgba(palette.inkMuted, 0.9)
          ctx.textAlign = "left"
          ctx.textBaseline = "top"
          const rx = String(Math.round(sp.x)).padStart(4, "0")
          const ry = String(Math.round(sp.y)).padStart(4, "0")
          const coordX = clamp(sp.x - 16, 10, width - 86)
          ctx.fillText(`X+${rx} Y+${ry}`, coordX, sp.y + 16)
          ctx.restore()
        }
      }

      // 4. Compact telemetry readout strip bottom-right inside viewport (clear of top HOP headers)
      ctx.save()
      ctx.font = `400 8.5px ${palette.monoFont}`
      ctx.fillStyle = rgba(palette.inkDim, 0.9)
      ctx.textAlign = "right"
      ctx.textBaseline = "bottom"
      ctx.fillText(`ZOOM ${zoom.toFixed(2)}  PHASE ${simTime.toFixed(1)}S`, width - 14, height - 10)
      ctx.restore()

      ctx.restore()
    },

    destroy() {
      canvas.removeEventListener("pointerdown", onPointerDown)
      canvas.removeEventListener("pointermove", onPointerMove)
      canvas.removeEventListener("pointerup", onPointerUp)
      canvas.removeEventListener("pointerleave", onPointerLeave)
      canvas.removeEventListener("wheel", onWheel)
    },
  }
}
