/**
 * `UImodel.mp4`-styled Cause & Effect Chain stage (`CHAIN.RECON`) powered by:
 * - Layered pill-card nodes arranged in vertical time-slice columns (`HOP 0..N`)
 * - Graceful horizontal-tangent cubic S-curve connectors
 * - `vgpu` 0.6 WebGPU island (`createCanvasIsland` + `pageDevice` + WGSL) for
 *   anti-aliased splines, vertical time-slice guides, and travelling signal pulses
 * - Anime.js v5 (`createScope`, `animate`, `spring`, `stagger`) for staggered card
 *   entrances, spring camera pan/zoom, lineage focus dimming, and spline sweeps
 * - Full View / Edit interaction model (non-draggable Edit canvas, arrow-key pan,
 *   +/- zoom, hop-line click to create, long-press node drag to link, click line to delete)
 */
import {animate, createScope, spring, stagger, type JSAnimation, type Scope} from "animejs"

import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import {BASE, EASE_OUT, FAST, still} from "../hooks/motion/shared"
import {watchTheme} from "../theme"
import {colourReader, type Rgb} from "../token_colour"
import type {
  ChainVgpuRenderer,
  ReconVgpuScene,
  ReconVgpuSegment,
} from "./chain_vgpu"
import {
  clamp,
  type ChainGraphEdge,
  type ChainGraphNode,
  type ChainPayload,
  type LockInfo,
  type Point2D,
  type StageRenderer,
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

export type HopClickDetail = {
  hop: number
  date: string
  screenX: number
  screenY: number
}

export type LinkDraftDetail = {
  from: ChainGraphNode
  to: ChainGraphNode
  screenX: number
  screenY: number
}

export type EdgeSelectDetail = {
  edge: ChainGraphEdge
  from: ChainGraphNode | null
  to: ChainGraphNode | null
  screenX: number
  screenY: number
}

const LONG_PRESS_MS = 260
const LONG_PRESS_SLOP = 12
const MAX_HOPS = 6
const SLICE_WIDTH = 228
const SLICE_GAP = 64
const WORLD_PAD_X = 44
const WORLD_PAD_Y = 34
const SVG_NS = "http://www.w3.org/2000/svg"
const CURVE_SUBDIVISIONS = 6
const RECON_SEGMENT_SLOTS = 128

export function computeChainLayout(
  payload: ChainPayload,
  width: number,
  height: number,
  editMode = false,
): ChainLayout {
  const positions = new Map<string, ChainNodePos>()
  const baseHopCount = Math.max(payload.hops, 1)
  const hopCount = editMode ? Math.min(baseHopCount + 1, MAX_HOPS) : baseHopCount
  const padLeft = WORLD_PAD_X
  const padTop = WORLD_PAD_Y + 34
  const usableH = Math.max(180, height - padTop - 44)

  const hopXs: number[] = []
  for (let h = 0; h <= hopCount; h++) {
    hopXs.push(padLeft + h * (SLICE_WIDTH + SLICE_GAP) + SLICE_WIDTH * 0.5)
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
    const baseX = hopXs[h] ?? Math.min(width * 0.5, padLeft)
    const step = usableH / Math.max(1, list.length + 1)
    for (let i = 0; i < list.length; i++) {
      const node = list[i]!
      positions.set(node.id, {node, x: baseX, y: padTop + step * (i + 1)})
    }
  }

  return {positions, hopXs, hopCount}
}

export function pointToSegmentDistance(p: Point2D, a: Point2D, b: Point2D): {dist: number; t: number} {
  const abx = b.x - a.x
  const aby = b.y - a.y
  const len2 = abx * abx + aby * aby
  if (len2 < 0.0001) {
    return {dist: Math.hypot(p.x - a.x, p.y - a.y), t: 0}
  }
  const t = clamp(((p.x - a.x) * abx + (p.y - a.y) * aby) / len2, 0, 1)
  return {dist: Math.hypot(p.x - (a.x + t * abx), p.y - (a.y + t * aby)), t}
}

export function cubicBezierPoint(a: Point2D, b: Point2D, t: number): Point2D {
  const span = Math.abs(b.x - a.x)
  const dx = Math.max(18, span * 0.48)
  const dir = b.x >= a.x ? 1 : -1
  const c1x = a.x + dx * dir
  const c1y = a.y
  const c2x = b.x - dx * dir
  const c2y = b.y
  const u = 1 - t
  const uu = u * u
  const tt = t * t
  return {
    x: uu * u * a.x + 3 * uu * t * c1x + 3 * u * tt * c2x + tt * t * b.x,
    y: uu * u * a.y + 3 * uu * t * c1y + 3 * u * tt * c2y + tt * t * b.y,
  }
}

export function cubicBezierPathD(a: Point2D, b: Point2D): string {
  const span = Math.abs(b.x - a.x)
  const dx = Math.max(18, span * 0.48)
  const dir = b.x >= a.x ? 1 : -1
  const c1x = a.x + dx * dir
  const c2x = b.x - dx * dir
  return `M ${a.x.toFixed(1)} ${a.y.toFixed(1)} C ${c1x.toFixed(1)} ${a.y.toFixed(1)}, ${c2x.toFixed(1)} ${b.y.toFixed(1)}, ${b.x.toFixed(1)} ${b.y.toFixed(1)}`
}

type ChainCallbacks = {
  onLock: (lock: LockInfo | null) => void
  onFocusNode: (nodeId: string | null) => void
  onNavigate?: (href: string, patch?: boolean) => void
  onArchiveNode?: (rawId: string) => void
  onDragState?: (dragging: boolean) => void
  onLinkDragState?: (linking: boolean) => void
  onHopClick?: (detail: HopClickDetail) => void
  onLinkDraft?: (detail: LinkDraftDetail) => void
  onEdgeSelect?: (detail: EdgeSelectDetail) => void
  onCanvasDismiss?: () => void
  onViewportChange?: (state: {panX: number; panY: number; zoom: number}) => void
  onRequestFrame?: () => void
}

type MeasuredPorts = {
  inPt: Point2D
  outPt: Point2D
  cx: number
  cy: number
  w: number
  h: number
}

type PressCandidate = {
  node: ChainGraphNode
  cardEl: HTMLElement
  pointerId: number
  startX: number
  startY: number
  curX: number
  curY: number
  timerId: number
}

type LinkDrag = {
  from: ChainGraphNode
  pointerId: number
  worldX: number
  worldY: number
  target: ChainGraphNode | null
}

function formatShortDate(iso: string | undefined): string {
  if (!iso || iso === "undated") return ""
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso)
  if (!m) return iso
  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  const monthIdx = Number(m[2]) - 1
  const label = months[monthIdx] ?? m[2]
  return `${label} ${m[3]}`
}

function relationLabel(relation: string): string {
  switch (relation) {
    case "led_to":
      return "Led to"
    case "supports":
      return "Supports"
    case "contradicts":
      return "Contradicts"
    case "related":
      return "Related"
    case "bears_on":
      return "Bears on"
    default:
      return relation
  }
}

function edgeToneIndex(edge: ChainGraphEdge, highlighted: boolean, isDeleteTarget: boolean): number {
  if (isDeleteTarget) return 3
  if (!highlighted) return 0
  switch (edge.relation) {
    case "supports":
    case "stance_supports":
      return 2
    case "contradicts":
    case "stance_disputes":
      return 3
    case "related":
      return 4
    default:
      return 1
  }
}

export function createChainGraphRenderer(
  root: HTMLElement,
  viewport: HTMLElement,
  initialPayload: ChainPayload,
  callbacks: ChainCallbacks,
): StageRenderer & {pauseIsland: () => void; resumeIsland: () => void} {
  const worldEl = viewport.querySelector<HTMLElement>("[data-recon-world]")!
  const slicesEl = viewport.querySelector<HTMLElement>("[data-recon-slices]")!
  const curvesSvg = viewport.querySelector<SVGSVGElement>("[data-recon-curves]")!

  let payload = initialPayload
  let editMode = false
  let vpWidth = viewport.clientWidth || 800
  let vpHeight = viewport.clientHeight || 420
  let contentWidth = 800
  let contentHeight = 400

  const camera = {panX: 0, panY: 0, zoom: 1}
  const animState = {drawn: 1, pulse: 0}
  let cameraAnim: JSAnimation | null = null
  let drawAnim: JSAnimation | null = null
  let pulseAnim: JSAnimation | null = null

  let dragging = false
  let movedDuringDrag = false
  let dragStartX = 0
  let dragStartY = 0
  let panStartX = 0
  let panStartY = 0

  let hoverNodeId: string | null = null
  let hoverEdgeId: string | null = null
  let hoverHop: number | null = null
  let railFocusId: string | null = null
  let selectedNodeId: string | null = payload.selected_id
  let selectedEdgeId: string | null = null
  let pressCandidate: PressCandidate | null = null
  let linkDrag: LinkDrag | null = null
  let pendingLink: {from: ChainGraphNode; to: ChainGraphNode} | null = null
  let suppressNextClick = false

  let knownNodeIds = new Set<string>(payload.nodes.map(n => n.id))
  const cardElements = new Map<string, HTMLElement>()
  const sliceElements = new Map<number, HTMLElement>()
  const nodePorts = new Map<string, MeasuredPorts>()
  const sliceCenterXs = new Map<number, number>()

  // Shared vGPU theme colour reader (re-reads cleanly on Light/Dark switch)
  const readColour = colourReader()
  let cachedColours: ReconVgpuScene["colours"] | undefined
  let nudgeGpu = () => {}

  const readToken = (name: string, fallback: string): Rgb => {
    const raw = getComputedStyle(root).getPropertyValue(name).trim()
    return readColour(raw || fallback)
  }

  const getColours = (): ReconVgpuScene["colours"] => {
    cachedColours ??= {
      ground: readToken("--recon-ground", "#f8f8f7"),
      slice: readToken("--recon-ink-dim", "#9da3ad"),
      curve: readToken("--recon-curve", "#d4d7dd"),
      fact: readToken("--recon-fact", "#0e7490"),
      support: readToken("--recon-support", "#16a34a"),
      dispute: readToken("--recon-dispute", "#dc2626"),
      chain: readToken("--recon-chain", "#7c3aed"),
    }
    return cachedColours
  }

  const notifyViewport = () => {
    callbacks.onViewportChange?.({
      panX: camera.panX,
      panY: camera.panY,
      zoom: camera.zoom,
    })
  }

  const applyCamera = () => {
    worldEl.style.transform = `translate3d(${camera.panX.toFixed(1)}px, ${camera.panY.toFixed(1)}px, 0) scale(${camera.zoom.toFixed(4)})`
    notifyViewport()
    nudgeGpu()
  }

  const worldToViewport = (pt: Point2D): Point2D => ({
    x: pt.x * camera.zoom + camera.panX,
    y: pt.y * camera.zoom + camera.panY,
  })

  const viewportToWorld = (sx: number, sy: number): Point2D => ({
    x: (sx - camera.panX) / camera.zoom,
    y: (sy - camera.panY) / camera.zoom,
  })

  const activeFocusId = (): string | null => hoverNodeId ?? railFocusId ?? selectedNodeId

  const collectLineage = (targetId: string): {nodes: Set<string>; edges: Set<string>} => {
    const nodes = new Set<string>([targetId])
    const edges = new Set<string>()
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
      id: node.id,
      rawId: node.raw_id,
      kind: node.kind,
      code: node.code,
      title: node.title,
      meta: `HOP ${node.hop} · ${node.meta}`,
      tone: node.tone,
      href: node.href,
      patch: node.patch,
      archivable: editMode && node.raw_id !== null,
    })
  }

  // ---- Anime.js v5 Scope (one per island, reverted in destroy) ----
  const scope: Scope = createScope({
    root,
    mediaQueries: {reduced: "(prefers-reduced-motion: reduce)"},
  }).add(self => {
    self!.add("moveCamera", (panX: number, panY: number, zoom: number, instant = false) => {
      cameraAnim?.cancel()
      const reduced = self!.matches.reduced || still(root)
      if (instant || reduced) {
        camera.panX = panX
        camera.panY = panY
        camera.zoom = zoom
        applyCamera()
        return
      }
      cameraAnim = animate(camera, {
        panX,
        panY,
        zoom,
        duration: 210,
        ease: EASE_OUT,
        onUpdate: () => applyCamera(),
      })
    })

    self!.add("sweepArrival", (addedIds: string[]) => {
      const reduced = self!.matches.reduced || still(root)
      drawAnim?.cancel()
      pulseAnim?.cancel()

      if (addedIds.length > 0) {
        const targets = addedIds
          .map(id => cardElements.get(id))
          .filter((el): el is HTMLElement => el !== undefined)
        if (targets.length > 0 && !reduced) {
          animate(targets, {
            opacity: {from: 0},
            y: {from: 10},
            scale: {from: 0.96},
            delay: stagger(32),
            duration: 280,
            ease: spring({bounce: 0.14, duration: 280}),
          })
        }
      }

      if (reduced) {
        animState.drawn = 1
        animState.pulse = 0
        nudgeGpu()
        return
      }

      animState.drawn = 0.05
      drawAnim = animate(animState, {
        drawn: 1,
        duration: 360,
        ease: EASE_OUT,
        onUpdate: () => nudgeGpu(),
      })
      animState.pulse = 0
      pulseAnim = animate(animState, {
        pulse: 1,
        duration: 760,
        delay: 80,
        ease: EASE_OUT,
        onUpdate: () => nudgeGpu(),
        onComplete: () => {
          animState.pulse = 0
          nudgeGpu()
        },
      })
    })

    self!.add("triggerPulse", () => {
      const reduced = self!.matches.reduced || still(root)
      if (reduced) return
      pulseAnim?.cancel()
      animState.pulse = 0
      pulseAnim = animate(animState, {
        pulse: 1,
        duration: 680,
        ease: EASE_OUT,
        onUpdate: () => nudgeGpu(),
        onComplete: () => {
          animState.pulse = 0
          nudgeGpu()
        },
      })
    })
  })

  // ---- Build vGPU 0.6 Scene Snapshot for WebGPU Shader ----
  const buildVgpuScene = (): ReconVgpuScene => {
    const focusId = activeFocusId()
    const lineage = focusId ? collectLineage(focusId) : null
    const slices: number[] = []
    for (const [, wx] of [...sliceCenterXs.entries()].sort((a, b) => a[0] - b[0])) {
      slices.push(worldToViewport({x: wx, y: 0}).x)
    }

    const hoverSliceWorldX = hoverHop !== null ? sliceCenterXs.get(hoverHop) : undefined
    const hoverSliceX =
      editMode && hoverSliceWorldX !== undefined ? worldToViewport({x: hoverSliceWorldX, y: 0}).x : -1

    const segments: ReconVgpuSegment[] = []
    const pushCurve = (
      aWorld: Point2D,
      bWorld: Point2D,
      tone: number,
      emphasis: number,
      drawn: number,
    ) => {
      const a = worldToViewport(aWorld)
      const b = worldToViewport(bWorld)
      let prev = a
      for (let step = 1; step <= CURVE_SUBDIVISIONS; step++) {
        if (segments.length >= RECON_SEGMENT_SLOTS) return
        const t0 = (step - 1) / CURVE_SUBDIVISIONS
        const t1 = step / CURVE_SUBDIVISIONS
        const pt = cubicBezierPoint(a, b, t1)
        segments.push({
          a: [prev.x, prev.y],
          b: [pt.x, pt.y],
          t0,
          t1,
          drawn,
          tone,
          emphasis,
        })
        prev = pt
      }
    }

    for (const edge of payload.edges) {
      const pa = nodePorts.get(edge.from)
      const pb = nodePorts.get(edge.to)
      if (!pa || !pb) continue
      const isDeleteTarget =
        editMode && Boolean(edge.editable) && (edge.id === hoverEdgeId || edge.id === selectedEdgeId)
      const inLineage = Boolean(lineage?.edges.has(edge.id))
      const emphasis = isDeleteTarget ? 2 : lineage ? (inLineage ? 2 : 0) : 1
      const tone = edgeToneIndex(edge, isDeleteTarget || inLineage, isDeleteTarget)
      pushCurve(pa.outPt, pb.inPt, tone, emphasis, animState.drawn)
    }

    if (editMode && linkDrag) {
      const pa = nodePorts.get(linkDrag.from.id)
      const pb = linkDrag.target ? nodePorts.get(linkDrag.target.id) : null
      if (pa) {
        const endPt = pb ? pb.inPt : {x: linkDrag.worldX, y: linkDrag.worldY}
        pushCurve(pa.outPt, endPt, linkDrag.target ? 2 : 1, 2, 1)
      }
    } else if (editMode && pendingLink) {
      const pa = nodePorts.get(pendingLink.from.id)
      const pb = nodePorts.get(pendingLink.to.id)
      if (pa && pb) pushCurve(pa.outPt, pb.inPt, 1, 2, 1)
    }

    return {
      width: vpWidth,
      height: vpHeight,
      pulse: animState.pulse,
      editMode: editMode ? 1 : 0,
      hoverSliceX,
      slices,
      segments,
      colours: getColours(),
    }
  }

  // ---- Mount Real vGPU 0.6 Island (`skills/vgpu-island/SKILL.md`) ----
  const vgpuIsland: CanvasIslandController = createCanvasIsland<ChainVgpuRenderer>(
    root,
    {},
    {
      canvasSelector: "[data-recon-vgpu]",
      readyFlag: "reconGpuReady",
      motionSensitive: true,
      continuous: false,
      maxDevicePixelRatio: 2,
      browserLoad: async (view, size, onDeviceLost) => {
        const {createChainVgpuRenderer} = await import("./chain_vgpu")
        return createChainVgpuRenderer(view, size, onDeviceLost)
      },
      interact: ({renderer, nudge, onReady}) => {
        nudgeGpu = nudge
        onReady(() => {
          renderer()?.show(buildVgpuScene)
          nudge()
        })
        const unwatch = watchTheme(() => {
          cachedColours = undefined
          nudge()
        })
        return () => {
          unwatch()
          nudgeGpu = () => {}
        }
      },
    },
  )

  const cancelPressCandidate = () => {
    if (pressCandidate) {
      window.clearTimeout(pressCandidate.timerId)
      pressCandidate.cardEl.removeAttribute("data-arming")
      pressCandidate = null
    }
  }

  const clearEditInteractions = () => {
    cancelPressCandidate()
    if (linkDrag) {
      if (viewport.hasPointerCapture(linkDrag.pointerId)) {
        try {
          viewport.releasePointerCapture(linkDrag.pointerId)
        } catch {
          // Ignore
        }
      }
      linkDrag = null
      callbacks.onLinkDragState?.(false)
    }
    pendingLink = null
    selectedEdgeId = null
    hoverEdgeId = null
    hoverHop = null
    syncVisualStates()
  }

  // ---- Measure DOM Card Ports in World Coordinates ----
  const measureGeometry = () => {
    nodePorts.clear()
    sliceCenterXs.clear()
    const baseW = Math.max(slicesEl.scrollWidth, vpWidth)
    const baseH = Math.max(slicesEl.scrollHeight, vpHeight)
    contentWidth = baseW
    contentHeight = baseH
    worldEl.style.width = `${baseW}px`
    worldEl.style.height = `${baseH}px`
    curvesSvg.setAttribute("viewBox", `0 0 ${baseW} ${baseH}`)
    curvesSvg.setAttribute("width", String(baseW))
    curvesSvg.setAttribute("height", String(baseH))

    const worldRect = worldEl.getBoundingClientRect()
    const scale = camera.zoom || 1

    for (const [hop, sliceEl] of sliceElements.entries()) {
      const sr = sliceEl.getBoundingClientRect()
      const sx = (sr.left - worldRect.left + sr.width * 0.5) / scale
      sliceCenterXs.set(hop, sx)
    }

    for (const [id, cardEl] of cardElements.entries()) {
      const r = cardEl.getBoundingClientRect()
      const x = (r.left - worldRect.left) / scale
      const y = (r.top - worldRect.top) / scale
      const w = r.width / scale
      const h = r.height / scale
      nodePorts.set(id, {
        inPt: {x, y: y + h * 0.5},
        outPt: {x: x + w, y: y + h * 0.5},
        cx: x + w * 0.5,
        cy: y + h * 0.5,
        w,
        h,
      })
    }
  }

  const edgeGroups = new Map<string, SVGGElement>()
  let draftLayerEl: SVGGElement | null = null

  // ---- Build Crisp SVG Cubic S-Curves & Interactive Hit Targets (stable DOM across hover) ----
  const rebuildCurvesDom = () => {
    curvesSvg.replaceChildren()
    edgeGroups.clear()

    for (const edge of payload.edges) {
      const pa = nodePorts.get(edge.from)
      const pb = nodePorts.get(edge.to)
      if (!pa || !pb) continue

      const d = cubicBezierPathD(pa.outPt, pb.inPt)
      const group = document.createElementNS(SVG_NS, "g")
      group.classList.add("recon-curve-group")
      group.dataset.edgeId = edge.id
      group.dataset.relation = edge.relation
      group.dataset.baseTone = edge.tone
      group.dataset.tone = edge.tone
      group.dataset.state = "idle"

      const visiblePath = document.createElementNS(SVG_NS, "path")
      visiblePath.setAttribute("d", d)
      visiblePath.classList.add("recon-curve")
      group.appendChild(visiblePath)

      if (editMode && edge.editable && edge.raw_id) {
        const hitPath = document.createElementNS(SVG_NS, "path")
        hitPath.setAttribute("d", d)
        hitPath.classList.add("recon-curve__hit")
        hitPath.dataset.reconEdge = edge.id
        hitPath.addEventListener("pointerenter", () => {
          if (linkDrag) return
          hoverEdgeId = edge.id
          syncVisualStates()
        })
        hitPath.addEventListener("pointerleave", () => {
          if (hoverEdgeId === edge.id) {
            hoverEdgeId = null
            syncVisualStates()
          }
        })
        hitPath.addEventListener("click", event => {
          event.stopPropagation()
          selectedEdgeId = edge.id
          pendingLink = null
          const rect = viewport.getBoundingClientRect()
          const fromNode = payload.nodes.find(n => n.id === edge.from) ?? null
          const toNode = payload.nodes.find(n => n.id === edge.to) ?? null
          callbacks.onEdgeSelect?.({
            edge,
            from: fromNode,
            to: toNode,
            screenX: event.clientX - rect.left,
            screenY: event.clientY - rect.top,
          })
          syncVisualStates()
        })
        group.appendChild(hitPath)
      }

      if (edge.relation !== "anchor") {
        const mid = cubicBezierPoint(pa.outPt, pb.inPt, 0.5)
        const text = relationLabel(edge.relation)
        const pillW = Math.max(48, text.length * 6.3 + 18)
        const pillH = 18

        const pill = document.createElementNS(SVG_NS, "g")
        pill.classList.add("recon-curve__pill")

        const rect = document.createElementNS(SVG_NS, "rect")
        rect.setAttribute("x", String(mid.x - pillW * 0.5))
        rect.setAttribute("y", String(mid.y - pillH * 0.5))
        rect.setAttribute("width", String(pillW))
        rect.setAttribute("height", String(pillH))
        rect.setAttribute("rx", "9")
        rect.classList.add("recon-curve__pill-bg")
        pill.appendChild(rect)

        const label = document.createElementNS(SVG_NS, "text")
        label.setAttribute("x", String(mid.x))
        label.setAttribute("y", String(mid.y + 3.5))
        label.setAttribute("text-anchor", "middle")
        label.classList.add("recon-curve__pill-text")
        label.textContent = text
        pill.appendChild(label)

        group.appendChild(pill)
      }

      curvesSvg.appendChild(group)
      edgeGroups.set(edge.id, group)
    }

    draftLayerEl = document.createElementNS(SVG_NS, "g")
    draftLayerEl.classList.add("recon-curve-drafts")
    curvesSvg.appendChild(draftLayerEl)
  }

  const updateCurvesState = () => {
    const focusId = activeFocusId()
    const lineage = focusId ? collectLineage(focusId) : null

    for (const edge of payload.edges) {
      const group = edgeGroups.get(edge.id)
      if (!group) continue
      const isDeleteTarget =
        editMode && Boolean(edge.editable) && (edge.id === hoverEdgeId || edge.id === selectedEdgeId)
      const inLineage = Boolean(lineage?.edges.has(edge.id))
      group.dataset.tone = isDeleteTarget ? "dispute" : edge.tone
      group.dataset.state = isDeleteTarget
        ? "delete"
        : lineage
          ? inLineage
            ? "active"
            : "dim"
          : "idle"
      const pillText = group.querySelector<SVGTextElement>(".recon-curve__pill-text")
      if (pillText) {
        pillText.textContent = isDeleteTarget
          ? `${relationLabel(edge.relation)} ×`
          : relationLabel(edge.relation)
      }
    }

    if (draftLayerEl) {
      draftLayerEl.replaceChildren()
      const draftSource = linkDrag ? linkDrag.from : pendingLink ? pendingLink.from : null
      if (editMode && draftSource) {
        const pa = nodePorts.get(draftSource.id)
        const targetNode = linkDrag ? linkDrag.target : pendingLink?.to ?? null
        const pb = targetNode ? nodePorts.get(targetNode.id) : null
        if (pa) {
          const endPt = pb ? pb.inPt : {x: linkDrag!.worldX, y: linkDrag!.worldY}
          const draftPath = document.createElementNS(SVG_NS, "path")
          draftPath.setAttribute("d", cubicBezierPathD(pa.outPt, endPt))
          draftPath.classList.add("recon-curve", "recon-curve--draft")
          if (targetNode) draftPath.dataset.snapped = "true"
          draftLayerEl.appendChild(draftPath)
        }
      }
    }

    nudgeGpu()
  }

  const syncVisualStates = () => {
    const focusId = activeFocusId()
    const lineage = focusId ? collectLineage(focusId) : null

    for (const [id, cardEl] of cardElements.entries()) {
      const isFocused = id === focusId
      const isTarget = Boolean(linkDrag?.target && linkDrag.target.id === id)
      const isSource = Boolean(linkDrag && linkDrag.from.id === id)
      const inLineage = !lineage || lineage.nodes.has(id)
      cardEl.dataset.active = String(isFocused)
      cardEl.dataset.linkTarget = String(isTarget)
      cardEl.dataset.linkSource = String(isSource)
      cardEl.dataset.lineage = lineage ? (inLineage ? "active" : "dim") : "idle"
    }

    for (const [hop, sliceEl] of sliceElements.entries()) {
      sliceEl.dataset.hoverHop = String(editMode && hoverHop === hop)
    }

    updateCurvesState()
  }

  const armLinkDrag = (candidate: PressCandidate) => {
    if (pressCandidate !== candidate) return
    pressCandidate = null
    candidate.cardEl.removeAttribute("data-arming")
    const rect = viewport.getBoundingClientRect()
    const worldPt = viewportToWorld(candidate.curX - rect.left, candidate.curY - rect.top)
    linkDrag = {
      from: candidate.node,
      pointerId: candidate.pointerId,
      worldX: worldPt.x,
      worldY: worldPt.y,
      target: null,
    }
    try {
      viewport.setPointerCapture(candidate.pointerId)
    } catch {
      // Ignore if pointer already lifted
    }
    callbacks.onLinkDragState?.(true)
    syncVisualStates()
  }

  // ---- Build `UImodel.mp4` Time-Slice Columns & Pill Node Cards ----
  const buildSlicesDom = () => {
    slicesEl.replaceChildren()
    cardElements.clear()
    sliceElements.clear()

    const baseHopCount = Math.max(payload.hops, 1)
    const hopCount = editMode ? Math.min(baseHopCount + 1, MAX_HOPS) : baseHopCount

    const outDegree = new Map<string, number>()
    for (const e of payload.edges) {
      outDegree.set(e.from, (outDegree.get(e.from) ?? 0) + 1)
    }

    const byHop = new Map<number, ChainGraphNode[]>()
    for (const node of payload.nodes) {
      const h = clamp(node.hop, 0, hopCount)
      const list = byHop.get(h) ?? []
      list.push(node)
      byHop.set(h, list)
    }

    for (let h = 0; h <= hopCount; h++) {
      const sliceEl = document.createElement("div")
      sliceEl.className = "recon-slice"
      sliceEl.dataset.reconHop = String(h)
      if (h === 0) sliceEl.dataset.rootSlice = "true"
      if (h > payload.hops) sliceEl.dataset.newSlice = "true"

      const sliceDate = payload.hop_dates?.[String(h)] ?? ""
      const shortDate = formatShortDate(sliceDate)

      // Top Time-Slice Pill Header
      const headBtn = document.createElement(h >= 1 ? "button" : "div")
      headBtn.className = "recon-slice__head"
      if (headBtn instanceof HTMLButtonElement) {
        headBtn.type = "button"
        headBtn.dataset.reconHopTrigger = String(h)
        headBtn.setAttribute("aria-label", `Create node at hop ${h}`)
      }
      const hopTag = document.createElement("span")
      hopTag.className = "recon-slice__label"
      hopTag.textContent = h === 0 ? "CLAIM" : editMode ? `+ HOP ${h}` : `HOP ${h}`
      headBtn.appendChild(hopTag)
      if (shortDate && h >= 1) {
        const dateSpan = document.createElement("span")
        dateSpan.className = "recon-slice__date"
        dateSpan.textContent = `· ${shortDate}`
        headBtn.appendChild(dateSpan)
      }
      sliceEl.appendChild(headBtn)

      // Vertical clickable time-slice track line (in Edit mode, clicking creates a new node here)
      const track = document.createElement("div")
      track.className = "recon-slice__track"
      if (h >= 1) {
        const lineHit = document.createElement("div")
        lineHit.className = "recon-slice__line-hit"
        lineHit.dataset.reconHopLine = String(h)
        track.appendChild(lineHit)

        const triggerHop = (clientX: number, clientY: number) => {
          if (!editMode || linkDrag) return
          const rect = viewport.getBoundingClientRect()
          callbacks.onHopClick?.({
            hop: h,
            date: sliceDate,
            screenX: clientX - rect.left,
            screenY: clientY - rect.top,
          })
        }

        const setHoverHop = (on: boolean) => {
          if (on) {
            if (!editMode || linkDrag) return
            hoverHop = h
            syncVisualStates()
          } else if (hoverHop === h) {
            hoverHop = null
            syncVisualStates()
          }
        }

        headBtn.addEventListener("pointerenter", () => setHoverHop(true))
        headBtn.addEventListener("pointerleave", () => setHoverHop(false))
        lineHit.addEventListener("pointerenter", () => setHoverHop(true))
        lineHit.addEventListener("pointerleave", () => setHoverHop(false))

        headBtn.addEventListener("click", (event: Event) => {
          if (!editMode) return
          event.stopPropagation()
          const me = event as MouseEvent
          triggerHop(me.clientX, me.clientY)
        })

        lineHit.addEventListener("click", event => {
          if (!editMode || linkDrag) return
          event.stopPropagation()
          triggerHop(event.clientX, event.clientY)
        })
      }

      const nodes = byHop.get(h) ?? []
      const stack = document.createElement("div")
      stack.className = "recon-slice__stack"

      if (nodes.length === 0 && editMode && h >= 1) {
        const hint = document.createElement("div")
        hint.className = "recon-slice__empty-hint"
        hint.textContent = "+ Click slice to add node"
        stack.appendChild(hint)
      }

      for (const node of nodes) {
        const card = document.createElement("div")
        card.className = "recon-card"
        card.setAttribute("role", "button")
        card.setAttribute("tabindex", "0")
        card.dataset.reconCard = node.id
        card.dataset.kind = node.kind
        card.dataset.tone = node.tone
        card.dataset.editableNode = String(node.raw_id !== null)
        card.setAttribute("aria-label", `${node.badge} ${node.title}`)

        if (h > 0) {
          const inPort = document.createElement("span")
          inPort.className = "recon-port recon-port--in"
          inPort.setAttribute("aria-hidden", "true")
          card.appendChild(inPort)
        }

        const outPort = document.createElement("span")
        outPort.className = "recon-port recon-port--out"
        outPort.setAttribute("aria-hidden", "true")
        card.appendChild(outPort)

        const dot = document.createElement("span")
        dot.className = "recon-card__dot"
        dot.dataset.tone = node.tone
        dot.setAttribute("aria-hidden", "true")

        const method = document.createElement("span")
        method.className = "recon-card__method"
        method.dataset.tone = node.tone
        method.textContent = node.badge

        const titleEl = document.createElement("span")
        titleEl.className = "recon-card__title"
        titleEl.textContent = node.title
        titleEl.title = node.title

        card.append(dot, method, titleEl)

        // Trailing status pill or outgoing count (matching UImodel.mp4 `Verified` / `• 18`)
        const deg = outDegree.get(node.id) ?? 0
        if (node.kind === "claim") {
          const chip = document.createElement("span")
          chip.className = "recon-card__chip recon-card__chip--verified"
          const nodeCount = Math.max(payload.nodes.length - 1, 0)
          chip.textContent = `${nodeCount.toLocaleString("en-US")} ${nodeCount === 1 ? "node" : "nodes"}`
          card.appendChild(chip)
        } else if (node.kind === "supports" || node.kind === "disputes") {
          const chip = document.createElement("span")
          chip.className = `recon-card__chip recon-card__chip--${node.tone}`
          chip.textContent = node.kind === "supports" ? "Supports" : "Disputes"
          card.appendChild(chip)
        } else if (deg > 0) {
          const count = document.createElement("span")
          count.className = "recon-card__deg"
          count.textContent = `• ${deg}`
          card.appendChild(count)
        }

        const finePointer =
          typeof window !== "undefined" &&
          typeof window.matchMedia === "function" &&
          window.matchMedia("(hover: hover) and (pointer: fine)").matches

        if (editMode && node.raw_id !== null && finePointer) {
          const archBtn = document.createElement("button")
          archBtn.type = "button"
          archBtn.className = "recon-card__archive"
          archBtn.textContent = "Archive"
          archBtn.setAttribute("aria-label", `Archive ${node.title} to Node Library`)
          archBtn.addEventListener("pointerdown", event => event.stopPropagation())
          archBtn.addEventListener("click", event => {
            event.stopPropagation()
            callbacks.onArchiveNode?.(node.raw_id!)
          })
          card.appendChild(archBtn)
        }

        // Hover lineage spotlight
        card.addEventListener("pointerenter", () => {
          if (linkDrag) return
          hoverNodeId = node.id
          callbacks.onFocusNode(node.id)
          emitLock()
          syncVisualStates()
          scope.methods.triggerPulse()
        })

        card.addEventListener("pointerleave", () => {
          if (hoverNodeId === node.id) {
            hoverNodeId = null
            callbacks.onFocusNode(selectedNodeId)
            emitLock()
            syncVisualStates()
          }
        })

        // Long-click to drag link in Edit mode; quick click selects/inspects
        card.addEventListener("pointerdown", event => {
          if (event.button !== 0) return
          if ((event.target as Element | null)?.closest(".recon-card__archive")) return
          if (!editMode) return

          event.stopPropagation()
          viewport.focus({preventScroll: true})
          if (node.raw_id === null) return

          cancelPressCandidate()
          selectedEdgeId = null
          pendingLink = null
          card.dataset.arming = "true"
          const candidate: PressCandidate = {
            node,
            cardEl: card,
            pointerId: event.pointerId,
            startX: event.clientX,
            startY: event.clientY,
            curX: event.clientX,
            curY: event.clientY,
            timerId: window.setTimeout(() => armLinkDrag(candidate), LONG_PRESS_MS),
          }
          pressCandidate = candidate
        })

        card.addEventListener("click", event => {
          if ((event.target as Element | null)?.closest(".recon-card__archive")) return
          if (suppressNextClick) {
            suppressNextClick = false
            return
          }
          if (movedDuringDrag || linkDrag) return
          event.stopPropagation()
          selectedNodeId = node.id
          selectedEdgeId = null
          pendingLink = null
          callbacks.onCanvasDismiss?.()
          callbacks.onFocusNode(node.id)
          emitLock()
          syncVisualStates()
          if (!editMode && node.href && callbacks.onNavigate) {
            callbacks.onNavigate(node.href, Boolean(node.patch))
          }
        })

        card.addEventListener("keydown", event => {
          if (event.key === "Enter" || event.key === " ") {
            event.preventDefault()
            card.click()
          }
        })

        stack.appendChild(card)
        cardElements.set(node.id, card)
      }

      track.appendChild(stack)
      sliceEl.appendChild(track)
      slicesEl.appendChild(sliceEl)
      sliceElements.set(h, sliceEl)
    }
  }

  const fitCamera = (instant = false) => {
    measureGeometry()
    const padX = 16
    const padY = 14
    const availW = Math.max(160, vpWidth - padX * 2)
    const availH = Math.max(140, vpHeight - padY * 2)
    const scaleX = availW / Math.max(contentWidth, 1)
    const scaleY = availH / Math.max(contentHeight, 1)
    const minFit = vpWidth < 520 ? 0.34 : 0.56
    const targetZoom = clamp(Math.min(scaleX, scaleY, 1.0), minFit, 1.04)
    const targetPanX = (vpWidth - contentWidth * targetZoom) * 0.5
    const targetPanY = (vpHeight - contentHeight * targetZoom) * 0.5
    scope.methods.moveCamera(targetPanX, targetPanY, targetZoom, instant)
  }

  // ---- Viewport Pointer & Wheel Handlers ----
  const findTargetCardAt = (clientX: number, clientY: number, excludeId: string): ChainGraphNode | null => {
    for (const [id, cardEl] of cardElements.entries()) {
      if (id === excludeId) continue
      const r = cardEl.getBoundingClientRect()
      if (clientX >= r.left - 8 && clientX <= r.right + 8 && clientY >= r.top - 8 && clientY <= r.bottom + 8) {
        const node = payload.nodes.find(n => n.id === id)
        if (node && node.raw_id !== null) return node
      }
    }
    return null
  }

  const onPointerDown = (event: PointerEvent) => {
    if (event.button !== 0) return
    const target = event.target as Element | null
    if (target?.closest("[data-tele-popovers]") || target?.closest("[data-tele-readout]")) return

    if (editMode) {
      viewport.focus({preventScroll: true})
      return
    }

    cameraAnim?.cancel()
    dragging = true
    movedDuringDrag = false
    dragStartX = event.clientX
    dragStartY = event.clientY
    panStartX = camera.panX
    panStartY = camera.panY
    viewport.setPointerCapture(event.pointerId)
    callbacks.onDragState?.(true)
  }

  const onPointerMove = (event: PointerEvent) => {
    if (editMode) {
      if (pressCandidate) {
        pressCandidate.curX = event.clientX
        pressCandidate.curY = event.clientY
        if (Math.hypot(event.clientX - pressCandidate.startX, event.clientY - pressCandidate.startY) > LONG_PRESS_SLOP) {
          cancelPressCandidate()
        }
        return
      }
      if (linkDrag) {
        const rect = viewport.getBoundingClientRect()
        const worldPt = viewportToWorld(event.clientX - rect.left, event.clientY - rect.top)
        linkDrag.worldX = worldPt.x
        linkDrag.worldY = worldPt.y
        linkDrag.target = findTargetCardAt(event.clientX, event.clientY, linkDrag.from.id)
        syncVisualStates()
      }
      return
    }

    if (dragging) {
      const dx = event.clientX - dragStartX
      const dy = event.clientY - dragStartY
      if (Math.abs(dx) > 3 || Math.abs(dy) > 3) movedDuringDrag = true
      camera.panX = panStartX + dx
      camera.panY = panStartY + dy
      applyCamera()
    }
  }

  const onPointerUp = (event: PointerEvent) => {
    if (editMode) {
      if (linkDrag) {
        const finished = linkDrag
        if (viewport.hasPointerCapture(finished.pointerId)) {
          try {
            viewport.releasePointerCapture(finished.pointerId)
          } catch {
            // Ignore
          }
        }
        const finalTarget =
          finished.target ?? findTargetCardAt(event.clientX, event.clientY, finished.from.id)
        linkDrag = null
        callbacks.onLinkDragState?.(false)
        suppressNextClick = true
        window.setTimeout(() => {
          suppressNextClick = false
        }, 120)

        if (finalTarget) {
          pendingLink = {from: finished.from, to: finalTarget}
          const pa = nodePorts.get(finished.from.id)
          const pb = nodePorts.get(finalTarget.id)
          const sa = pa ? worldToViewport(pa.outPt) : {x: vpWidth * 0.5, y: vpHeight * 0.5}
          const sb = pb ? worldToViewport(pb.inPt) : {x: vpWidth * 0.5, y: vpHeight * 0.5}
          callbacks.onLinkDraft?.({
            from: finished.from,
            to: finalTarget,
            screenX: (sa.x + sb.x) * 0.5,
            screenY: (sa.y + sb.y) * 0.5,
          })
        } else {
          pendingLink = null
        }
        syncVisualStates()
        return
      }

      if (pressCandidate) {
        cancelPressCandidate()
      }
      return
    }

    if (dragging) {
      dragging = false
      if (viewport.hasPointerCapture(event.pointerId)) {
        viewport.releasePointerCapture(event.pointerId)
      }
      callbacks.onDragState?.(false)
    }
  }

  const onPointerCancel = () => {
    clearEditInteractions()
    if (dragging) {
      dragging = false
      callbacks.onDragState?.(false)
    }
  }

  const onViewportClick = (event: MouseEvent) => {
    if (!editMode) return
    if (suppressNextClick) {
      suppressNextClick = false
      return
    }
    const target = event.target as Element | null
    if (
      target?.closest("[data-recon-card]") ||
      target?.closest("[data-recon-edge]") ||
      target?.closest("[data-recon-hop]") ||
      target?.closest("[data-tele-popovers]") ||
      target?.closest("[data-tele-readout]")
    ) {
      return
    }
    selectedEdgeId = null
    pendingLink = null
    callbacks.onCanvasDismiss?.()
    syncVisualStates()
  }

  const onWheel = (event: WheelEvent) => {
    if (editMode) return
    event.preventDefault()
    cameraAnim?.cancel()
    const rect = viewport.getBoundingClientRect()
    const mx = event.clientX - rect.left
    const my = event.clientY - rect.top
    const before = viewportToWorld(mx, my)
    const factor = event.deltaY < 0 ? 1.12 : 0.89
    camera.zoom = clamp(camera.zoom * factor, 0.45, 2.2)
    camera.panX = mx - before.x * camera.zoom
    camera.panY = my - before.y * camera.zoom
    applyCamera()
  }

  viewport.addEventListener("pointerdown", onPointerDown)
  viewport.addEventListener("pointermove", onPointerMove)
  viewport.addEventListener("pointerup", onPointerUp)
  viewport.addEventListener("pointercancel", onPointerCancel)
  viewport.addEventListener("click", onViewportClick)
  viewport.addEventListener("wheel", onWheel, {passive: false})

  // Initial mount build
  buildSlicesDom()
  measureGeometry()
  rebuildCurvesDom()
  syncVisualStates()
  fitCamera(true)
  vgpuIsland.mount()

  return {
    updateData(next: unknown) {
      payload = next as ChainPayload
      selectedNodeId = payload.selected_id
      if (selectedEdgeId && !payload.edges.some(e => e.id === selectedEdgeId)) {
        selectedEdgeId = null
      }
      pendingLink = null

      const nextIds = new Set(payload.nodes.map(n => n.id))
      const addedIds = payload.nodes.filter(n => !knownNodeIds.has(n.id)).map(n => n.id)
      knownNodeIds = nextIds

      buildSlicesDom()
      measureGeometry()
      rebuildCurvesDom()
      syncVisualStates()
      if (!editMode) {
        fitCamera(false)
      } else {
        applyCamera()
      }
      scope.methods.sweepArrival(addedIds)
      emitLock()
    },

    setMode(_mode: string) {
      // Single canonical UImodel layered causal view
    },

    setEditMode(editing: boolean) {
      if (editMode === editing) return
      editMode = editing
      if (dragging) {
        dragging = false
        callbacks.onDragState?.(false)
      }
      clearEditInteractions()
      buildSlicesDom()
      measureGeometry()
      rebuildCurvesDom()
      syncVisualStates()
      fitCamera(false)
      emitLock()
    },

    zoomBy(factor: number) {
      const cx = vpWidth * 0.5
      const cy = vpHeight * 0.5
      const before = viewportToWorld(cx, cy)
      const nextZoom = clamp(camera.zoom * factor, 0.45, 2.2)
      const nextPanX = cx - before.x * nextZoom
      const nextPanY = cy - before.y * nextZoom
      scope.methods.moveCamera(nextPanX, nextPanY, nextZoom)
    },

    panBy(dx: number, dy: number) {
      const nextPanX = clamp(camera.panX + dx, -contentWidth * camera.zoom, vpWidth)
      const nextPanY = clamp(camera.panY + dy, -contentHeight * camera.zoom, vpHeight)
      scope.methods.moveCamera(nextPanX, nextPanY, camera.zoom)
    },

    clearDrafts() {
      pendingLink = null
      selectedEdgeId = null
      syncVisualStates()
    },

    getViewportState() {
      return {panX: camera.panX, panY: camera.panY, zoom: camera.zoom}
    },

    setFocus(id: string | null) {
      railFocusId = id
      emitLock()
      syncVisualStates()
    },

    fit() {
      fitCamera(false)
    },

    resize(w: number, h: number) {
      vpWidth = Math.max(240, w)
      vpHeight = Math.max(220, h)
      measureGeometry()
      rebuildCurvesDom()
      syncVisualStates()
      if (camera.panX === 0 && camera.panY === 0) {
        fitCamera(true)
      } else {
        applyCamera()
      }
    },

    render() {
      // Demand-driven via Anime.js v5 + vGPU island (zero idle CPU/GPU frames).
    },

    pauseIsland() {
      vgpuIsland.pause()
    },

    resumeIsland() {
      vgpuIsland.resume()
    },

    destroy() {
      clearEditInteractions()
      cameraAnim?.cancel()
      drawAnim?.cancel()
      pulseAnim?.cancel()
      vgpuIsland.destroy()
      scope.revert()
      viewport.removeEventListener("pointerdown", onPointerDown)
      viewport.removeEventListener("pointermove", onPointerMove)
      viewport.removeEventListener("pointerup", onPointerUp)
      viewport.removeEventListener("pointercancel", onPointerCancel)
      viewport.removeEventListener("click", onViewportClick)
      viewport.removeEventListener("wheel", onWheel)
    },
  }
}

export {BASE, FAST}
