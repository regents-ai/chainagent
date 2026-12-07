import type {Hook} from "../hook_composition"
import {createChainGraphRenderer} from "../telemetry/chain_graph"
import {createLakeScannerRenderer} from "../telemetry/lake_scanner"
import {
  prefersReducedMotion,
  readPalette,
  type ChainPayload,
  type LakePayload,
  type LockInfo,
  type PipelinePayload,
  type StageRenderer,
} from "../telemetry/palette"
import {createPipelineRenderer} from "../telemetry/pipeline"

type TelemetryHook = Hook & {
  el: HTMLElement
  rawPayload?: string
  renderer?: StageRenderer
  cleanup?: () => void
  refreshFromDom?: () => void
}

function renderLockCard(
  container: HTMLElement | null,
  lock: LockInfo | null,
  onNavigate: (href: string, patch?: boolean) => void,
): void {
  if (!container) return
  container.replaceChildren()
  if (!lock) return

  const card = document.createElement("div")
  card.className = "tele-stage__lock-card"
  card.dataset.tone = lock.tone

  const code = document.createElement("span")
  code.className = "tele-stage__lock-code"
  code.textContent = lock.code
  card.appendChild(code)

  const title = document.createElement("span")
  title.className = "tele-stage__lock-title"
  title.textContent = lock.title
  card.appendChild(title)

  if (lock.meta) {
    const meta = document.createElement("span")
    meta.className = "tele-stage__sub"
    meta.textContent = lock.meta
    card.appendChild(meta)
  }

  if (lock.href) {
    const link = document.createElement("a")
    link.className = "tele-stage__lock-link"
    link.href = lock.href
    link.textContent = lock.patch ? "Inspect →" : "Open →"
    if (lock.patch) {
      link.addEventListener("click", event => {
        event.preventDefault()
        onNavigate(lock.href!, true)
      })
    }
    card.appendChild(link)
  }

  container.appendChild(card)
}

function triggerLink(root: HTMLElement, href: string, patch?: boolean): void {
  if (patch) {
    const existing = [...root.querySelectorAll<HTMLAnchorElement>("a[href]")].find(
      a => a.getAttribute("href") === href,
    )
    if (existing) {
      existing.click()
      return
    }
    const anchor = document.createElement("a")
    anchor.href = href
    anchor.dataset.phxLink = "patch"
    anchor.dataset.phxLinkState = "push"
    anchor.hidden = true
    root.appendChild(anchor)
    anchor.click()
    anchor.remove()
    return
  }
  window.location.assign(href)
}

export const TelemetryStage: Hook = {
  mounted(this: TelemetryHook) {
    const root = this.el
    const canvas = root.querySelector<HTMLCanvasElement>(".tele-stage__canvas")
    const viewport = root.querySelector<HTMLElement>(".tele-stage__viewport")
    const readout = root.querySelector<HTMLElement>("[data-tele-readout]")
    const heading = root.querySelector<HTMLElement>("[data-tele-heading]")
    const raw = root.dataset.telemetry
    if (!canvas || !viewport || !raw) return

    let payload: PipelinePayload | ChainPayload | LakePayload
    try {
      payload = JSON.parse(raw) as PipelinePayload | ChainPayload | LakePayload
    } catch {
      return
    }
    this.rawPayload = raw

    const palette = readPalette(root)
    let activeMode = root.dataset.mode ?? (payload.kind === "lake" ? "lidar" : payload.kind === "chain" ? "layered" : "bezier")
    let paused = false
    let collapsed = root.dataset.collapsed === "true"
    let visible = true
    let rafId: number | null = null
    let lastTime = 0
    let activeFinding: string | null = null

    const syncControlsDom = () => {
      root.dataset.mode = activeMode
      root.dataset.paused = String(paused)
      root.dataset.collapsed = String(collapsed)
      root.querySelectorAll<HTMLElement>('[data-tele-action="mode"]').forEach(b => {
        b.setAttribute("aria-pressed", String(b.dataset.teleValue === activeMode))
      })
      const pauseBtn = root.querySelector<HTMLElement>('[data-tele-action="pause"]')
      if (pauseBtn) {
        pauseBtn.setAttribute("aria-pressed", String(paused))
        pauseBtn.textContent = paused ? "Paused" : "Live"
      }
      const collapseBtn = root.querySelector<HTMLElement>('[data-tele-action="collapse"]')
      if (collapseBtn) {
        collapseBtn.setAttribute("aria-pressed", String(collapsed))
        collapseBtn.textContent = collapsed ? "Show" : "Hide"
      }
      if (heading && payload.kind === "lake") {
        heading.textContent = activeMode === "lidar" ? payload.title : "PACKET.FLOW // lake.pipeline"
      }
    }

    const onNavigate = (href: string, patch?: boolean) => triggerLink(root, href, patch)

    const syncRailActive = (attr: string, activeId: string | null) => {
      root.querySelectorAll<HTMLElement>(`[${attr}]`).forEach(el => {
        const val = el.getAttribute(attr)
        el.dataset.active = String(activeId !== null && val === activeId)
      })
    }

    const onLock = (lock: LockInfo | null) => {
      renderLockCard(readout, lock, onNavigate)
    }

    let renderer: StageRenderer
    if (payload.kind === "chain") {
      renderer = createChainGraphRenderer(canvas, payload, palette, {
        onLock,
        onFocusNode: id => syncRailActive("data-tele-node", id),
        onNavigate,
        onDragState: dragging => {
          root.dataset.dragging = String(dragging)
        },
      })
    } else if (payload.kind === "lake") {
      renderer = createLakeScannerRenderer(canvas, payload, palette, {
        onLock,
        onNavigate,
        onDragState: dragging => {
          root.dataset.dragging = String(dragging)
        },
        onHeadingChange: text => {
          if (heading) heading.textContent = text
        },
      })
    } else {
      renderer = createPipelineRenderer(canvas, payload, palette, {
        onLock,
        onFocusFinding: id => {
          activeFinding = id
          syncRailActive("data-tele-finding", id)
        },
        onNavigate,
      })
    }
    this.renderer = renderer

    const drawStaticFrame = () => {
      renderer.render(performance.now(), 0, true)
    }

    const resizeNow = () => {
      if (collapsed) return
      const rect = viewport.getBoundingClientRect()
      if (rect.width > 0 && rect.height > 0) {
        renderer.resize(rect.width, rect.height)
        drawStaticFrame()
      }
    }

    const stopLoop = () => {
      if (rafId !== null) {
        cancelAnimationFrame(rafId)
        rafId = null
      }
    }

    const AMBIENT_FRAME_MS = 32
    let lastRender = 0

    const tick = (now: number) => {
      rafId = null
      if (!visible || collapsed || document.hidden) return
      const interactive = root.dataset.dragging === "true"
      if (!interactive && lastRender > 0 && now - lastRender < AMBIENT_FRAME_MS) {
        if (!prefersReducedMotion() && !paused) rafId = requestAnimationFrame(tick)
        return
      }
      const dt = lastTime > 0 ? Math.min((now - lastTime) / 1000, 0.08) : 0.016
      lastTime = now
      lastRender = now
      renderer.render(now, dt, paused)
      if (!prefersReducedMotion() && !paused) {
        rafId = requestAnimationFrame(tick)
      }
    }

    const scheduleFrame = () => {
      if (collapsed || !visible || document.hidden) return
      if (prefersReducedMotion() || paused) {
        drawStaticFrame()
        return
      }
      if (rafId === null) {
        lastTime = performance.now()
        lastRender = 0
        rafId = requestAnimationFrame(tick)
      }
    }

    const onVisibility = () => {
      if (document.hidden) stopLoop()
      else scheduleFrame()
    }

    const onClick = (event: MouseEvent) => {
      if (!(event.target instanceof Element)) return
      const btn = event.target.closest<HTMLElement>("[data-tele-action]")
      if (btn) {
        const action = btn.dataset.teleAction
        if (action === "mode") {
          activeMode = btn.dataset.teleValue ?? "bezier"
          syncControlsDom()
          renderer.setMode(activeMode)
          scheduleFrame()
          if (paused || prefersReducedMotion()) drawStaticFrame()
        } else if (action === "pause") {
          paused = !paused
          syncControlsDom()
          if (paused) {
            stopLoop()
            drawStaticFrame()
          } else {
            scheduleFrame()
          }
        } else if (action === "fit") {
          renderer.fit()
          drawStaticFrame()
          scheduleFrame()
        } else if (action === "collapse") {
          collapsed = !collapsed
          syncControlsDom()
          if (collapsed) {
            stopLoop()
          } else {
            resizeNow()
            scheduleFrame()
          }
        }
        return
      }

      const findingRow = event.target.closest<HTMLElement>("[data-tele-finding]")
      if (findingRow) {
        const id = findingRow.dataset.teleFinding ?? null
        activeFinding = activeFinding === id ? null : id
        syncRailActive("data-tele-finding", activeFinding)
        renderer.setFocus(activeFinding)
        drawStaticFrame()
      }
    }

    const onPointerOver = (event: PointerEvent) => {
      if (!(event.target instanceof Element)) return
      const findingRow = event.target.closest<HTMLElement>("[data-tele-finding]")
      if (findingRow && !activeFinding) {
        renderer.setFocus(findingRow.dataset.teleFinding ?? null)
        drawStaticFrame()
        return
      }
      const nodeRow = event.target.closest<HTMLElement>("[data-tele-node]")
      if (nodeRow) {
        renderer.setFocus(nodeRow.dataset.teleNode ?? null)
        drawStaticFrame()
      }
    }

    const onPointerOut = (event: PointerEvent) => {
      if (!(event.target instanceof Element)) return
      const rail = root.querySelector(".tele-stage__rail")
      if (!rail) return
      const related = event.relatedTarget instanceof Node ? event.relatedTarget : null
      if (related && rail.contains(related)) return
      renderer.setFocus(activeFinding)
      drawStaticFrame()
    }

    root.addEventListener("click", onClick)
    root.addEventListener("pointerover", onPointerOver)
    root.addEventListener("pointerout", onPointerOut)
    document.addEventListener("visibilitychange", onVisibility)

    const resizeObserver =
      typeof ResizeObserver !== "undefined" ? new ResizeObserver(() => resizeNow()) : null
    resizeObserver?.observe(viewport)

    const intersectionObserver =
      typeof IntersectionObserver !== "undefined"
        ? new IntersectionObserver(entries => {
            visible = entries.some(entry => entry.isIntersecting)
            if (visible) scheduleFrame()
            else stopLoop()
          })
        : null
    intersectionObserver?.observe(root)

    resizeNow()
    scheduleFrame()

    this.refreshFromDom = () => {
      syncControlsDom()
      if (activeFinding) syncRailActive("data-tele-finding", activeFinding)
      const nextRaw = root.dataset.telemetry
      if (!nextRaw || nextRaw === this.rawPayload) return
      try {
        const nextPayload = JSON.parse(nextRaw) as PipelinePayload | ChainPayload | LakePayload
        payload = nextPayload
        this.rawPayload = nextRaw
        renderer.updateData(nextPayload)
        syncControlsDom()
        if (activeFinding) syncRailActive("data-tele-finding", activeFinding)
        drawStaticFrame()
        scheduleFrame()
      } catch {
        // Ignore transient malformed attribute updates
      }
    }

    this.cleanup = () => {
      stopLoop()
      resizeObserver?.disconnect()
      intersectionObserver?.disconnect()
      document.removeEventListener("visibilitychange", onVisibility)
      root.removeEventListener("click", onClick)
      root.removeEventListener("pointerover", onPointerOver)
      root.removeEventListener("pointerout", onPointerOut)
      renderer.destroy()
    }
  },

  updated(this: TelemetryHook) {
    this.refreshFromDom?.()
  },

  destroyed(this: TelemetryHook) {
    this.cleanup?.()
  },
}
