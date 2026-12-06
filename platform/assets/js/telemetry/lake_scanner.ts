import {
  clamp,
  drawTagBadge,
  lerp,
  prefersReducedMotion,
  projectIso3D,
  rgba,
  toneColor,
  type LakePayload,
  type LakeTower,
  type LockInfo,
  type Point2D,
  type StageRenderer,
  type TelemetryPalette,
} from "./palette"
import {createPipelineRenderer, type PipelineMode} from "./pipeline"

export type ProjectedTower = {
  tower: LakeTower
  depth: number
  topCorners: Array<{x: number; y: number; depth: number}>
  baseCorners: Array<{x: number; y: number; depth: number}>
  bounds: {minX: number; maxX: number; minY: number; maxY: number}
  anchor: Point2D
}

export function projectLakeTower(
  tower: LakeTower,
  yaw: number,
  pitch: number,
  scale: number,
  cx: number,
  cy: number,
): ProjectedTower {
  const hw = tower.width * 0.5
  const hd = tower.depth * 0.5
  const h = tower.height * 0.92
  const rawBase: Array<[number, number]> = [
    [tower.x - hw, tower.z - hd],
    [tower.x + hw, tower.z - hd],
    [tower.x + hw, tower.z + hd],
    [tower.x - hw, tower.z + hd],
  ]

  const baseCorners = rawBase.map(([x, z]) => projectIso3D(x, 0, z, yaw, pitch, scale, cx, cy))
  const topCorners = rawBase.map(([x, z]) => projectIso3D(x, h, z, yaw, pitch, scale, cx, cy))

  const all = [...baseCorners, ...topCorners]
  let minX = Infinity
  let maxX = -Infinity
  let minY = Infinity
  let maxY = -Infinity
  for (const pt of all) {
    if (pt.x < minX) minX = pt.x
    if (pt.x > maxX) maxX = pt.x
    if (pt.y < minY) minY = pt.y
    if (pt.y > maxY) maxY = pt.y
  }
  const center = projectIso3D(tower.x, h * 0.5, tower.z, yaw, pitch, scale, cx, cy)
  // Pick highest screen corner for elbow callout anchor
  let topAnchor = topCorners[0]!
  for (const pt of topCorners) {
    if (pt.y < topAnchor.y) topAnchor = pt
  }
  return {
    tower,
    depth: center.depth,
    topCorners,
    baseCorners,
    bounds: {minX, maxX, minY, maxY},
    anchor: {x: topAnchor.x, y: topAnchor.y},
  }
}

type LakeCallbacks = {
  onLock: (lock: LockInfo | null) => void
  onNavigate?: (href: string, patch?: boolean) => void
  onDragState?: (dragging: boolean) => void
  onHeadingChange?: (heading: string) => void
}

export function createLakeScannerRenderer(
  canvas: HTMLCanvasElement,
  initialPayload: LakePayload,
  palette: TelemetryPalette,
  callbacks: LakeCallbacks,
): StageRenderer {
  const ctx = canvas.getContext("2d")
  let payload = initialPayload
  let activeMode: "lidar" | PipelineMode = "lidar"
  let pipelineSub: StageRenderer | null = null

  let width = 800
  let height = 460
  let dpr = 1

  const DEFAULT_YAW = 0.54
  const DEFAULT_PITCH = 0.52
  let yaw = DEFAULT_YAW
  let pitch = DEFAULT_PITCH
  let dragging = false
  let movedDuringDrag = false
  let dragStartX = 0
  let dragStartY = 0
  let yawStart = DEFAULT_YAW
  let pitchStart = DEFAULT_PITCH

  let hoverTowerId: string | null = null
  let lockedTowerId: string | null = null
  let simTime = 0
  let lastProjected: ProjectedTower[] = []

  const getScale = () =>
    width < 520 ? Math.min(width * 0.30, height * 0.44) : Math.min(width * 0.35, height * 0.50)
  const getCenter = () => ({cx: width * 0.5, cy: width < 520 ? height * 0.67 : height * 0.63})

  const emitLock = () => {
    if (activeMode !== "lidar") return
    const id = lockedTowerId ?? hoverTowerId
    if (!id) {
      callbacks.onLock(null)
      return
    }
    const tower = payload.towers.find(t => t.id === id)
    if (!tower) {
      callbacks.onLock(null)
      return
    }
    callbacks.onLock({
      code: tower.code,
      title: `${tower.title} · ${tower.top_title}`,
      meta: `${tower.items} sources · ${tower.signal} signal · ${tower.fact} fact · ${tower.citations} citations`,
      tone: tower.tone,
      href: tower.href,
    })
  }

  const hitTestTower = (mx: number, my: number): LakeTower | null => {
    // Check front-most towers first (highest depth sorted last -> iterate in reverse)
    for (let i = lastProjected.length - 1; i >= 0; i--) {
      const p = lastProjected[i]!
      if (
        mx >= p.bounds.minX - 6 &&
        mx <= p.bounds.maxX + 6 &&
        my >= p.bounds.minY - 6 &&
        my <= p.bounds.maxY + 6
      ) {
        return p.tower
      }
    }
    return null
  }

  const onPointerDown = (event: PointerEvent) => {
    if (activeMode !== "lidar" || event.button !== 0) return
    dragging = true
    movedDuringDrag = false
    dragStartX = event.clientX
    dragStartY = event.clientY
    yawStart = yaw
    pitchStart = pitch
    canvas.setPointerCapture(event.pointerId)
    callbacks.onDragState?.(true)
  }

  const onPointerMove = (event: PointerEvent) => {
    if (activeMode !== "lidar") return
    if (dragging) {
      const dx = event.clientX - dragStartX
      const dy = event.clientY - dragStartY
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringDrag = true
      yaw = yawStart + dx * 0.007
      pitch = clamp(pitchStart + dy * 0.004, 0.28, 0.92)
      return
    }
    const rect = canvas.getBoundingClientRect()
    const hit = hitTestTower(event.clientX - rect.left, event.clientY - rect.top)
    const nextId = hit ? hit.id : null
    if (nextId !== hoverTowerId) {
      hoverTowerId = nextId
      canvas.style.cursor = nextId ? "pointer" : "grab"
      emitLock()
    }
  }

  const onPointerUp = (event: PointerEvent) => {
    if (activeMode !== "lidar") return
    if (dragging) {
      dragging = false
      if (canvas.hasPointerCapture(event.pointerId)) {
        canvas.releasePointerCapture(event.pointerId)
      }
      callbacks.onDragState?.(false)
    }
    if (movedDuringDrag) return
    const rect = canvas.getBoundingClientRect()
    const hit = hitTestTower(event.clientX - rect.left, event.clientY - rect.top)
    if (hit) {
      if (lockedTowerId === hit.id && hit.href && callbacks.onNavigate) {
        callbacks.onNavigate(hit.href, false)
        return
      }
      lockedTowerId = lockedTowerId === hit.id ? null : hit.id
      emitLock()
    } else {
      lockedTowerId = null
      emitLock()
    }
  }

  const onPointerLeave = () => {
    if (activeMode !== "lidar" || dragging) return
    if (hoverTowerId !== null) {
      hoverTowerId = null
      emitLock()
    }
  }

  canvas.addEventListener("pointerdown", onPointerDown)
  canvas.addEventListener("pointermove", onPointerMove)
  canvas.addEventListener("pointerup", onPointerUp)
  canvas.addEventListener("pointerleave", onPointerLeave)

  const sampleHeight = (gx: number, gz: number): number => {
    const size = payload.terrain.size
    if (size < 2 || payload.terrain.heights.length === 0) return 0.1
    const ix = clamp(Math.round(((gx + 1) * 0.5) * (size - 1)), 0, size - 1)
    const iz = clamp(Math.round(((gz + 1) * 0.5) * (size - 1)), 0, size - 1)
    return payload.terrain.heights[iz * size + ix] ?? 0.08
  }

  const drawGroundGrid = (c: CanvasRenderingContext2D, scale: number, cx: number, cy: number) => {
    c.save()
    // Outer scanning radar perimeter ellipse
    c.strokeStyle = rgba(palette.inkDim, 0.42)
    c.lineWidth = 1
    c.beginPath()
    for (let i = 0; i <= 72; i++) {
      const a = (i / 72) * Math.PI * 2
      const pt = projectIso3D(Math.cos(a) * 1.18, 0, Math.sin(a) * 1.18, yaw, pitch, scale, cx, cy)
      if (i === 0) c.moveTo(pt.x, pt.y)
      else c.lineTo(pt.x, pt.y)
    }
    c.stroke()

    // Inner bright focus ring on ground plane
    c.strokeStyle = rgba(palette.inkMuted, 0.36)
    c.beginPath()
    for (let i = 0; i <= 64; i++) {
      const a = (i / 64) * Math.PI * 2
      const r = 0.54
      const pt = projectIso3D(Math.cos(a) * r, 0.02, Math.sin(a) * r, yaw, pitch, scale, cx, cy)
      if (i === 0) c.moveTo(pt.x, pt.y)
      else c.lineTo(pt.x, pt.y)
    }
    c.stroke()

    // Isometric '+' crosshair markers across ground grid
    c.strokeStyle = rgba(palette.inkDim, 0.55)
    c.lineWidth = 0.9
    const steps = 6
    c.beginPath()
    for (let ix = -steps; ix <= steps; ix += 2) {
      for (let iz = -steps; iz <= steps; iz += 2) {
        const gx = ix / steps
        const gz = iz / steps
        const pt = projectIso3D(gx, 0, gz, yaw, pitch, scale, cx, cy)
        c.moveTo(pt.x - 3.5, pt.y)
        c.lineTo(pt.x + 3.5, pt.y)
        c.moveTo(pt.x, pt.y - 3.5)
        c.lineTo(pt.x, pt.y + 3.5)
      }
    }
    c.stroke()
    c.restore()
  }

  const drawPointCloudTerrain = (c: CanvasRenderingContext2D, scale: number, cx: number, cy: number) => {
    const density = width < 560 ? 26 : 42
    const pulsePhase = simTime * 1.15
    c.save()
    for (let iz = 0; iz < density; iz++) {
      for (let ix = 0; ix < density; ix++) {
        const gx = (ix / (density - 1)) * 1.94 - 0.97
        const gz = (iz / (density - 1)) * 1.94 - 0.97
        const radial = Math.sqrt(gx * gx + gz * gz)
        if (radial > 1.12) continue

        const baseH = sampleHeight(gx, gz)
        const ringBand = Math.exp(-Math.pow((radial - 0.54) * 7.5, 2))
        const ripple = 0.04 * Math.sin(radial * 12 - pulsePhase)
        const h = clamp(baseH + ringBand * 0.28 + ripple, 0.01, 1.0)
        const elev = h * 0.25
        const pt = projectIso3D(gx, elev, gz, yaw, pitch, scale, cx, cy)
        const lum = clamp(h * 1.25 + ringBand * 0.35 - radial * 0.2, 0.1, 0.98)
        const bright = h > 0.42 || ringBand > 0.35
        const size = bright ? 1.65 : 1.1
        c.fillStyle = rgba(bright ? palette.particle : palette.inkMuted, lum * 0.88)
        c.fillRect(pt.x, pt.y, size, size)
      }
    }
    c.restore()
  }

  const drawSweepPlane = (
    c: CanvasRenderingContext2D,
    planeY: number,
    scale: number,
    cx: number,
    cy: number,
  ) => {
    const extent = 0.96
    const corners = [
      projectIso3D(-extent, planeY, -extent, yaw, pitch, scale, cx, cy),
      projectIso3D(extent, planeY, -extent, yaw, pitch, scale, cx, cy),
      projectIso3D(extent, planeY, extent, yaw, pitch, scale, cx, cy),
      projectIso3D(-extent, planeY, extent, yaw, pitch, scale, cx, cy),
    ]
    c.save()
    c.beginPath()
    c.moveTo(corners[0]!.x, corners[0]!.y)
    c.lineTo(corners[1]!.x, corners[1]!.y)
    c.lineTo(corners[2]!.x, corners[2]!.y)
    c.lineTo(corners[3]!.x, corners[3]!.y)
    c.closePath()
    c.fillStyle = rgba(palette.signal, 0.055)
    c.fill()
    c.strokeStyle = rgba(palette.signal, 0.68)
    c.lineWidth = 1.1
    c.stroke()

    // Elevation label anchored cleanly to right-most plane corner
    let rightMost = corners[0]!
    for (const pt of corners) {
      if (pt.x > rightMost.x) rightMost = pt
    }
    const pct = Math.round((planeY / 0.92) * 100)
    c.font = `500 8.5px ${palette.monoFont}`
    c.fillStyle = rgba(palette.signal, 0.92)
    c.textAlign = "left"
    c.textBaseline = "middle"
    const labelX = clamp(rightMost.x + 8, 12, width - 92)
    c.fillText(`SIG +${String(pct).padStart(3, "0")}%`, labelX, rightMost.y)
    c.restore()
  }

  const drawTower = (
    c: CanvasRenderingContext2D,
    proj: ProjectedTower,
    planeY: number,
    scale: number,
    cx: number,
    cy: number,
    isFeatured: boolean,
    isLocked: boolean,
  ) => {
    const {tower, baseCorners: b, topCorners: t} = proj
    const towerH = tower.height * 0.92
    const active = isLocked || isFeatured
    const accent = isLocked ? toneColor(palette, tower.tone) : isFeatured ? palette.signal : palette.ink

    c.save()
    // 1. Translucent shaded vertical faces (4 walls)
    const faces: Array<[number, number]> = [[0, 1], [1, 2], [2, 3], [3, 0]]
    for (const [i, j] of faces) {
      c.beginPath()
      c.moveTo(b[i]!.x, b[i]!.y)
      c.lineTo(b[j]!.x, b[j]!.y)
      c.lineTo(t[j]!.x, t[j]!.y)
      c.lineTo(t[i]!.x, t[i]!.y)
      c.closePath()
      c.fillStyle = rgba(active ? accent : palette.ink, isLocked ? 0.08 : 0.035)
      c.fill()
    }

    // 2. LiDAR horizontal point-cloud scan rings inside the tower volume
    const rings = Math.max(6, Math.round(tower.height * 22))
    const hw = tower.width * 0.5
    const hd = tower.depth * 0.5
    for (let r = 0; r <= rings; r++) {
      const y = (r / rings) * towerH
      const ringAlpha = 0.16 + (r / rings) * 0.34
      c.fillStyle = rgba(active ? accent : palette.particle, ringAlpha)
      for (let s = 0; s <= 6; s++) {
        const u = s / 6
        const px1 = projectIso3D(lerp(tower.x - hw, tower.x + hw, u), y, tower.z + hd, yaw, pitch, scale, cx, cy)
        const px2 = projectIso3D(tower.x + hw, y, lerp(tower.z - hd, tower.z + hd, u), yaw, pitch, scale, cx, cy)
        c.fillRect(px1.x, px1.y, 1.25, 1.25)
        c.fillRect(px2.x, px2.y, 1.25, 1.25)
      }
    }

    // 3. Crisp wireframe prism edges
    c.strokeStyle = rgba(active ? accent : palette.inkMuted, isLocked ? 0.92 : isFeatured ? 0.65 : 0.34)
    c.lineWidth = isLocked ? 1.35 : 0.85
    c.beginPath()
    for (let i = 0; i < 4; i++) {
      const next = (i + 1) % 4
      c.moveTo(b[i]!.x, b[i]!.y)
      c.lineTo(b[next]!.x, b[next]!.y)
      c.moveTo(t[i]!.x, t[i]!.y)
      c.lineTo(t[next]!.x, t[next]!.y)
      c.moveTo(b[i]!.x, b[i]!.y)
      c.lineTo(t[i]!.x, t[i]!.y)
    }
    c.stroke()

    // 4. Crisp 3D white corner brackets at top & base corners (signature Still #1 look)
    const bracketColor = rgba(isLocked ? accent : palette.ink, isLocked ? 1 : 0.85)
    c.strokeStyle = bracketColor
    c.lineWidth = 1.4
    const drawCornerTick = (p0: Point2D, p1: Point2D, frac: number) => {
      c.beginPath()
      c.moveTo(p0.x, p0.y)
      c.lineTo(lerp(p0.x, p1.x, frac), lerp(p0.y, p1.y, frac))
      c.stroke()
    }
    for (let i = 0; i < 4; i++) {
      const prev = (i + 3) % 4
      const next = (i + 1) % 4
      drawCornerTick(t[i]!, t[next]!, 0.24)
      drawCornerTick(t[i]!, t[prev]!, 0.24)
      drawCornerTick(t[i]!, b[i]!, 0.16)
      drawCornerTick(b[i]!, b[next]!, 0.24)
      drawCornerTick(b[i]!, b[prev]!, 0.24)
    }

    // 5. Glowing amber intersection ring where the sweeping H-PLANE slices this tower!
    if (planeY > 0.01 && planeY < towerH) {
      const sliceCorners = [
        projectIso3D(tower.x - hw, planeY, tower.z - hd, yaw, pitch, scale, cx, cy),
        projectIso3D(tower.x + hw, planeY, tower.z - hd, yaw, pitch, scale, cx, cy),
        projectIso3D(tower.x + hw, planeY, tower.z + hd, yaw, pitch, scale, cx, cy),
        projectIso3D(tower.x - hw, planeY, tower.z + hd, yaw, pitch, scale, cx, cy),
      ]
      c.beginPath()
      c.moveTo(sliceCorners[0]!.x, sliceCorners[0]!.y)
      c.lineTo(sliceCorners[1]!.x, sliceCorners[1]!.y)
      c.lineTo(sliceCorners[2]!.x, sliceCorners[2]!.y)
      c.lineTo(sliceCorners[3]!.x, sliceCorners[3]!.y)
      c.closePath()
      c.fillStyle = rgba(palette.signal, 0.14)
      c.fill()
      c.strokeStyle = rgba(palette.signal, 0.96)
      c.lineWidth = 1.6
      c.stroke()
    }
    c.restore()
  }

  const drawCallouts = (c: CanvasRenderingContext2D, projected: ProjectedTower[]) => {
    const compact = width < 560
    const maxCallouts = compact ? 2 : 4
    const focusedId = lockedTowerId ?? hoverTowerId
    const chosen: ProjectedTower[] = []

    if (focusedId) {
      const f = projected.find(p => p.tower.id === focusedId)
      if (f) chosen.push(f)
    }
    // Add top towers by height
    const byHeight = [...projected].sort((a, b) => b.tower.height - a.tower.height)
    for (const p of byHeight) {
      if (chosen.length >= maxCallouts) break
      if (!chosen.some(item => item.tower.id === p.tower.id)) chosen.push(p)
    }

    const usedY: number[] = []
    for (const p of chosen) {
      const {tower, anchor} = p
      const isFocus = tower.id === focusedId
      const rightSide = anchor.x >= width * 0.46
      const elbowX = clamp(anchor.x + (rightSide ? 24 : -24), 16, width - 16)
      let shelfY = clamp(anchor.y - 24, 24, height - 92)
      // Gentle anti-collision vertical nudge
      for (const oy of usedY) {
        if (Math.abs(shelfY - oy) < 34) {
          shelfY = clamp(shelfY - 34, 22, height - 92)
        }
      }
      usedY.push(shelfY)

      const shelfEndX = clamp(elbowX + (rightSide ? 22 : -22), 18, width - 18)
      const col = isFocus ? toneColor(palette, tower.tone) : palette.ink

      c.save()
      c.strokeStyle = rgba(col, isFocus ? 0.92 : 0.65)
      c.lineWidth = 1
      c.beginPath()
      c.moveTo(anchor.x, anchor.y)
      c.lineTo(elbowX, shelfY + 7)
      c.lineTo(shelfEndX, shelfY + 7)
      c.stroke()

      const badgeText = tower.code
      const metaLine = tower.elevation_label
      const nameLine = `:${tower.name}`
      const blockW = 148
      const startX = rightSide
        ? clamp(shelfEndX + 4, 12, width - blockW - 10)
        : clamp(shelfEndX - blockW - 4, 10, width - blockW - 12)

      const bw = drawTagBadge(
        c,
        startX,
        shelfY,
        badgeText,
        rgba(isFocus ? col : palette.ink, 0.95),
        rgba(palette.bg, 1),
        `600 8.5px ${palette.monoFont}`,
      )

      c.font = `500 9px ${palette.monoFont}`
      c.fillStyle = rgba(palette.ink, 0.92)
      c.textAlign = "left"
      c.textBaseline = "middle"
      c.fillText(nameLine, startX + bw + 5, shelfY + 7.5)

      c.font = `400 8px ${palette.monoFont}`
      c.fillStyle = rgba(palette.inkMuted, 0.88)
      c.textBaseline = "top"
      c.fillText(metaLine, startX, shelfY + 18)
      c.restore()
    }
  }

  const drawHudOverlays = (c: CanvasRenderingContext2D, planeY: number) => {
    const compact = width < 540
    c.save()
    // Top-left technical readout inside canvas (compacted on narrow phones to prevent overlap)
    c.font = `400 8.5px ${palette.monoFont}`
    c.fillStyle = rgba(palette.inkDim, 0.92)
    c.textAlign = "left"
    c.textBaseline = "top"
    const leftHud =
      width < 420
        ? `PTS ${payload.summary.points}  N ${String(payload.summary.objects).padStart(2, "0")}`
        : `PTS ${payload.summary.points}  CLUSTERS ${String(payload.summary.objects).padStart(2, "0")}  MODE H-PLANE`
    c.fillText(leftHud, 14, 12)

    // Top-right sweep readout
    const sweepPct = Math.round((planeY / 0.92) * 100)
    c.textAlign = "right"
    c.fillStyle = rgba(palette.signal, 0.9)
    const rightHud =
      width < 420
        ? `THRESH +${String(sweepPct).padStart(3, "0")}%`
        : `SWEEP 0.18HZ  THRESH +${String(sweepPct).padStart(3, "0")}%`
    c.fillText(rightHud, width - 14, 12)

    // Bottom-left mini lock log (hidden on narrow phone screens or when a lock card is active)
    if (!compact && !lockedTowerId && !hoverTowerId) {
      const logLines = payload.logs.slice(0, 3)
      c.textAlign = "left"
      c.textBaseline = "bottom"
      c.font = `400 8px ${palette.monoFont}`
      logLines.forEach((entry, idx) => {
        const y = height - 12 - (logLines.length - 1 - idx) * 12
        c.fillStyle = rgba(palette.inkMuted, 0.65 + idx * 0.1)
        c.fillText(`[${entry.stamp}] ${entry.line}`, 14, y)
      })
    }

    // Bottom-right SIGNAL.HIST horizontal bar histogram (echoing ELEV.HIST in Still #1)
    if (!compact) {
      const histW = 122
      const histH = 74
      const hx = width - histW - 14
      const hy = height - histH - 12
      c.fillStyle = rgba(palette.surface, 0.78)
      c.fillRect(hx, hy, histW, histH)
      c.strokeStyle = rgba(palette.border, 0.85)
      c.lineWidth = 1
      c.strokeRect(hx + 0.5, hy + 0.5, histW - 1, histH - 1)

      c.font = `500 8px ${palette.monoFont}`
      c.fillStyle = rgba(palette.inkMuted, 0.9)
      c.textAlign = "left"
      c.textBaseline = "top"
      c.fillText("SIGNAL.HIST", hx + 6, hy + 5)

      c.textAlign = "right"
      c.fillStyle = rgba(palette.ink, 0.92)
      c.fillText(`P95 +${String(payload.histogram.p95).padStart(3, "0")}`, hx + histW - 6, hy + 5)

      const bins = payload.histogram.bins
      const innerY = hy + 18
      const innerH = histH - 24
      const rowH = innerH / Math.max(1, bins.length)
      const planeBin = Math.floor(clamp(planeY / 0.92, 0, 0.99) * bins.length)

      bins.forEach((v, i) => {
        const idxFromTop = bins.length - 1 - i
        const by = innerY + idxFromTop * rowH
        const bw = Math.max(2, v * (histW - 16))
        c.fillStyle = i === planeBin ? rgba(palette.signal, 0.95) : rgba(palette.inkMuted, 0.52)
        c.fillRect(hx + 6, by, bw, Math.max(1.5, rowH - 1.5))
      })
    }
    c.restore()
  }

  return {
    updateData(next: unknown) {
      payload = next as LakePayload
      if (pipelineSub) {
        pipelineSub.updateData(payload.pipeline)
      }
      emitLock()
    },

    setMode(nextMode: string) {
      if (nextMode === "bezier" || nextMode === "radial") {
        activeMode = nextMode
        callbacks.onHeadingChange?.("PACKET.FLOW // lake.pipeline")
        if (!pipelineSub) {
          pipelineSub = createPipelineRenderer(
            canvas,
            payload.pipeline,
            palette,
            {
              onLock: callbacks.onLock,
              onFocusFinding: () => {},
              onNavigate: callbacks.onNavigate,
            },
            nextMode,
          )
          pipelineSub.resize(width, height)
        } else {
          pipelineSub.setMode(nextMode)
        }
      } else {
        activeMode = "lidar"
        callbacks.onHeadingChange?.(payload.title)
        if (pipelineSub) {
          pipelineSub.destroy()
          pipelineSub = null
        }
        canvas.style.cursor = "grab"
        emitLock()
      }
    },

    setFocus(id: string | null) {
      if (activeMode !== "lidar") {
        pipelineSub?.setFocus(id)
        return
      }
      lockedTowerId = id
      emitLock()
    },

    fit() {
      if (activeMode !== "lidar") {
        pipelineSub?.fit()
        return
      }
      yaw = DEFAULT_YAW
      pitch = DEFAULT_PITCH
      lockedTowerId = null
      emitLock()
    },

    resize(w: number, h: number) {
      width = Math.max(240, w)
      height = Math.max(220, h)
      dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      pipelineSub?.resize(width, height)
    },

    render(timeMs: number, dtSec: number, paused: boolean) {
      if (activeMode !== "lidar" && pipelineSub) {
        pipelineSub.render(timeMs, dtSec, paused)
        return
      }
      if (!ctx) return
      const reduced = prefersReducedMotion()
      if (!paused && !reduced) {
        simTime += dtSec
        if (!dragging) {
          // Ultra-gentle spatial drift so the 3D prisms feel alive without inducing dizziness
          yaw += dtSec * 0.045
        }
      }

      const scale = getScale()
      const {cx, cy} = getCenter()
      const planeY = reduced ? 0.28 : 0.08 + (Math.sin(simTime * 0.95) * 0.5 + 0.5) * 0.68

      ctx.save()
      ctx.scale(dpr, dpr)
      ctx.fillStyle = rgba(palette.bg, 1)
      ctx.fillRect(0, 0, width, height)

      drawGroundGrid(ctx, scale, cx, cy)
      drawPointCloudTerrain(ctx, scale, cx, cy)

      // Project & depth-sort towers back-to-front
      const projected = payload.towers
        .map(t => projectLakeTower(t, yaw, pitch, scale, cx, cy))
        .sort((a, b) => a.depth - b.depth)
      lastProjected = projected

      // Draw translucent sweep plane beneath front towers for crisp depth layering
      drawSweepPlane(ctx, planeY, scale, cx, cy)

      const featuredId = payload.towers[0]?.id ?? null
      const focusId = lockedTowerId ?? hoverTowerId
      for (const p of projected) {
        drawTower(
          ctx,
          p,
          planeY,
          scale,
          cx,
          cy,
          p.tower.id === featuredId && !focusId,
          p.tower.id === focusId,
        )
      }

      drawCallouts(ctx, projected)
      drawHudOverlays(ctx, planeY)
      ctx.restore()
    },

    destroy() {
      pipelineSub?.destroy()
      pipelineSub = null
      canvas.removeEventListener("pointerdown", onPointerDown)
      canvas.removeEventListener("pointermove", onPointerMove)
      canvas.removeEventListener("pointerup", onPointerUp)
      canvas.removeEventListener("pointerleave", onPointerLeave)
    },
  }
}
