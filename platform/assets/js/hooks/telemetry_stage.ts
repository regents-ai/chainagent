import {animate} from "animejs"
import type {Hook} from "../hook_composition"
import {EASE_OUT, still} from "./motion/shared"
import {
  createChainGraphRenderer,
  type EdgeSelectDetail,
  type HopClickDetail,
  type LinkDraftDetail,
} from "../telemetry/chain_graph"
import {createLakeScannerRenderer} from "../telemetry/lake_scanner"
import {
  clamp,
  prefersReducedMotion,
  readPalette,
  type ChainPayload,
  type LakePayload,
  type LockInfo,
  type PipelinePayload,
  type StageRenderer,
} from "../telemetry/palette"
import {createPipelineRenderer} from "../telemetry/pipeline"

// Web Speech API surface (matching LookupVoice)
type Heard = {results: ArrayLike<ArrayLike<{transcript: string}>>}

type Ear = {
  lang: string
  interimResults: boolean
  continuous: boolean
  onresult: ((event: Heard) => void) | null
  onerror: ((event: {error: string}) => void) | null
  onend: (() => void) | null
  start(): void
  stop(): void
  abort(): void
}

type EarClass = new () => Ear

const earClass = (): EarClass | undefined => {
  const speech = window as unknown as {SpeechRecognition?: EarClass; webkitSpeechRecognition?: EarClass}
  return speech.SpeechRecognition ?? speech.webkitSpeechRecognition
}

const REFUSED_MIC = new Set(["not-allowed", "service-not-allowed"])
const DEFAULT_EDIT_HINT =
  "Arrows pan · +/- zoom · Click hop to add · Hold node & drag to link · Click line to delete"

type TelemetryHook = Hook & {
  el: HTMLElement
  pushEventTo?: (selectorOrTarget: string | HTMLElement, event: string, payload?: object) => void
  rawPayload?: string
  renderer?: StageRenderer & {pauseIsland?: () => void; resumeIsland?: () => void}
  cleanup?: () => void
  refreshFromDom?: () => void
}

function renderLockCard(
  container: HTMLElement | null,
  lock: LockInfo | null,
  onNavigate: (href: string, patch?: boolean) => void,
  onArchive?: (rawId: string) => void,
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

  if (lock.archivable && lock.rawId && onArchive) {
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "tele-stage__lock-btn"
    btn.dataset.teleAction = "archive-locked"
    btn.textContent = "Archive"
    btn.addEventListener("click", event => {
      event.preventDefault()
      event.stopPropagation()
      onArchive(lock.rawId!)
    })
    card.appendChild(btn)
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

function isEditableElement(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false
  const tag = target.tagName
  return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || target.isContentEditable
}

function formatRelationName(relation: string): string {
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

export const TelemetryStage: Hook = {
  mounted(this: TelemetryHook) {
    const root = this.el
    const canvas = root.querySelector<HTMLCanvasElement>(".tele-stage__canvas")
    const viewport = root.querySelector<HTMLElement>(".tele-stage__viewport")
    const readout = root.querySelector<HTMLElement>("[data-tele-readout]")
    const popoverLayer = root.querySelector<HTMLElement>("[data-tele-popovers]")
    const heading = root.querySelector<HTMLElement>("[data-tele-heading]")
    const raw = root.dataset.telemetry
    if (!viewport || !raw) return

    let payload: PipelinePayload | ChainPayload | LakePayload
    try {
      payload = JSON.parse(raw) as PipelinePayload | ChainPayload | LakePayload
    } catch {
      return
    }
    if (payload.kind !== "chain" && !canvas) return
    this.rawPayload = raw

    const palette = readPalette(root)
    let activeMode =
      root.dataset.mode ?? (payload.kind === "lake" ? "lidar" : payload.kind === "chain" ? "layered" : "bezier")
    let editMode = false
    let railTab: "nodes" | "library" = "nodes"
    let libFilter: "all" | "archived" | "stock" = "all"
    let libQuery = ""
    let selectedHop =
      payload.kind === "chain" ? Math.min(Math.max(payload.hops, 1) + 1, 6) : 1
    let paused = false
    let collapsed = root.dataset.collapsed === "true"
    let visible = true
    let rafId: number | null = null
    let lastTime = 0
    let activeFinding: string | null = null
    let voiceCurrent: {ear: Ear; stop: () => void} | null = null

    const pushToLive = (event: string, eventPayload: Record<string, unknown>) => {
      if (typeof this.pushEventTo === "function") {
        this.pushEventTo(root, event, eventPayload)
      }
    }

    const setEditStatus = (message: string, tone: "normal" | "error" | "listening" = "normal") => {
      const el = root.querySelector<HTMLElement>("[data-tele-edit-status]")
      if (!el) return
      el.textContent = message
      el.dataset.tone = tone
    }

    const updateZoomReadout = (zoom: number) => {
      const zoomEl = root.querySelector<HTMLElement>("[data-tele-zoom]")
      if (zoomEl) zoomEl.textContent = `${Math.round(zoom * 100)}%`
    }

    const syncHopSelect = () => {
      if (payload.kind !== "chain") return
      const select = root.querySelector<HTMLSelectElement>("[data-tele-agent-hop]")
      if (!select) return
      const maxHop = Math.min(Math.max(payload.hops, 1) + 1, 6)
      selectedHop = clamp(selectedHop, 1, maxHop)
      select.replaceChildren()
      for (let h = 1; h <= maxHop; h++) {
        const opt = document.createElement("option")
        opt.value = String(h)
        opt.textContent = h > payload.hops ? `HOP ${h} (new)` : `HOP ${h}`
        if (h === selectedHop) opt.selected = true
        select.appendChild(opt)
      }
    }

    const applyLibraryFilter = () => {
      const items = root.querySelectorAll<HTMLElement>("[data-lib-source]")
      const q = libQuery.trim().toLowerCase()
      let shown = 0
      items.forEach(item => {
        const src = item.dataset.libSource ?? ""
        const text = item.dataset.libText ?? ""
        const matchesSource = libFilter === "all" || src === libFilter
        const matchesText = q === "" || text.includes(q)
        const visibleItem = matchesSource && matchesText
        item.hidden = !visibleItem
        if (visibleItem) shown++
      })
      const emptyEl = root.querySelector<HTMLElement>("[data-lib-empty]")
      if (emptyEl) emptyEl.hidden = shown > 0
      root.querySelectorAll<HTMLElement>('[data-tele-action="lib-filter"]').forEach(btn => {
        btn.setAttribute("aria-pressed", String(btn.dataset.teleValue === libFilter))
      })
    }

    const syncControlsDom = () => {
      const canEdit = payload.kind === "chain" && Boolean(payload.editable)
      if (!canEdit) {
        editMode = false
        railTab = "nodes"
      }
      root.dataset.mode = activeMode
      root.dataset.editMode = editMode ? "edit" : "view"
      root.dataset.railTab = railTab
      root.dataset.paused = String(paused)
      root.dataset.collapsed = String(collapsed)
      root.querySelectorAll<HTMLElement>('[data-tele-action="mode"]').forEach(b => {
        b.setAttribute("aria-pressed", String(b.dataset.teleValue === activeMode))
      })
      root.querySelectorAll<HTMLElement>('[data-tele-action="edit-mode"]').forEach(b => {
        b.setAttribute("aria-pressed", String(b.dataset.teleValue === (editMode ? "edit" : "view")))
      })
      root.querySelectorAll<HTMLElement>('[data-tele-action="rail-tab"]').forEach(b => {
        b.setAttribute("aria-pressed", String(b.dataset.teleValue === railTab))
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
      syncHopSelect()
      applyLibraryFilter()
    }

    const closePopovers = (clearCanvasDrafts = true) => {
      if (popoverLayer) popoverLayer.replaceChildren()
      if (clearCanvasDrafts) renderer?.clearDrafts?.()
    }

    const positionPopover = (popover: HTMLElement, screenX: number, screenY: number) => {
      const vpW = viewport.clientWidth || 640
      const vpH = viewport.clientHeight || 360
      const popW = Math.min(popover.offsetWidth || 288, vpW - 20)
      const popH = Math.min(popover.offsetHeight || 240, vpH - 20)
      const left = clamp(screenX - popW * 0.5, 10, Math.max(10, vpW - popW - 10))
      const preferAbove = screenY > vpH * 0.52
      const top = preferAbove
        ? clamp(screenY - popH - 14, 10, Math.max(10, vpH - popH - 12))
        : clamp(screenY + 14, 10, Math.max(10, vpH - popH - 12))
      popover.style.left = `${Math.round(left)}px`
      popover.style.top = `${Math.round(top)}px`
      if (!still(root)) {
        animate(popover, {
          opacity: [0, 1],
          scale: [0.95, 1],
          duration: 160,
          ease: EASE_OUT,
          onComplete: () => {
            popover.style.removeProperty("opacity")
            popover.style.removeProperty("transform")
          },
        })
      }
    }

    const openHopComposer = (detail: HopClickDetail) => {
      if (!popoverLayer || !editMode) return
      closePopovers(false)
      selectedHop = detail.hop
      syncHopSelect()

      const pop = document.createElement("form")
      pop.className = "tele-stage__popover"
      pop.dataset.telePopover = "hop"
      pop.setAttribute("aria-label", `Create node at hop ${detail.hop}`)

      const head = document.createElement("div")
      head.className = "tele-stage__popover-head"
      const titleSpan = document.createElement("span")
      titleSpan.textContent = `NEW NODE · HOP ${detail.hop}`
      const closeBtn = document.createElement("button")
      closeBtn.type = "button"
      closeBtn.className = "tele-stage__popover-close"
      closeBtn.setAttribute("aria-label", "Close node composer")
      closeBtn.textContent = "×"
      closeBtn.addEventListener("click", () => closePopovers(true))
      head.append(titleSpan, closeBtn)
      pop.appendChild(head)

      const titleInput = document.createElement("input")
      titleInput.type = "text"
      titleInput.name = "title"
      titleInput.required = true
      titleInput.maxLength = 240
      titleInput.className = "tele-stage__input"
      titleInput.placeholder = "What happens at this step?"
      titleInput.setAttribute("aria-label", "Node title")
      pop.appendChild(titleInput)

      const commentInput = document.createElement("input")
      commentInput.type = "text"
      commentInput.name = "comment"
      commentInput.maxLength = 600
      commentInput.className = "tele-stage__input"
      commentInput.placeholder = "Note or mechanism (optional)"
      commentInput.setAttribute("aria-label", "Node note")
      pop.appendChild(commentInput)

      const row = document.createElement("div")
      row.className = "tele-stage__popover-row"

      const dateInput = document.createElement("input")
      dateInput.type = "date"
      dateInput.name = "event_on"
      dateInput.value = detail.date
      dateInput.className = "tele-stage__input tele-stage__input--compact"
      dateInput.setAttribute("aria-label", "Node date")

      const impSelect = document.createElement("select")
      impSelect.name = "importance"
      impSelect.className = "tele-stage__select"
      impSelect.setAttribute("aria-label", "Node importance")
      for (const level of [
        {value: "5", label: "Imp 5 · High"},
        {value: "4", label: "Imp 4"},
        {value: "3", label: "Imp 3 · Normal"},
        {value: "2", label: "Imp 2"},
        {value: "1", label: "Imp 1 · Low"},
      ]) {
        const opt = document.createElement("option")
        opt.value = level.value
        opt.textContent = level.label
        if (level.value === "3") opt.selected = true
        impSelect.appendChild(opt)
      }
      row.append(dateInput, impSelect)
      pop.appendChild(row)

      const actions = document.createElement("div")
      actions.className = "tele-stage__popover-actions"

      const cancelBtn = document.createElement("button")
      cancelBtn.type = "button"
      cancelBtn.className = "tele-stage__btn"
      cancelBtn.textContent = "Cancel"
      cancelBtn.addEventListener("click", () => closePopovers(true))

      const submitBtn = document.createElement("button")
      submitBtn.type = "submit"
      submitBtn.className = "tele-stage__btn tele-stage__btn--primary"
      submitBtn.textContent = "Add node"

      actions.append(cancelBtn, submitBtn)
      pop.appendChild(actions)

      pop.addEventListener("submit", event => {
        event.preventDefault()
        const title = titleInput.value.trim()
        if (!title) {
          titleInput.focus()
          return
        }
        pushToLive("recon_create_node", {
          title,
          comment: commentInput.value.trim(),
          event_on: dateInput.value.trim(),
          importance: impSelect.value,
          hop: detail.hop,
        })
        setEditStatus(`Added node on HOP ${detail.hop}.`)
        closePopovers(true)
      })

      popoverLayer.appendChild(pop)
      positionPopover(pop, detail.screenX, detail.screenY)
      titleInput.focus()
    }

    const openLinkPicker = (detail: LinkDraftDetail) => {
      if (!popoverLayer || !editMode) return
      closePopovers(false)

      const pop = document.createElement("div")
      pop.className = "tele-stage__popover"
      pop.dataset.telePopover = "link"
      pop.setAttribute("role", "dialog")
      pop.setAttribute("aria-label", "Choose link type")

      const head = document.createElement("div")
      head.className = "tele-stage__popover-head"
      const headingText = document.createElement("span")
      headingText.textContent = `CHOOSE LINE TYPE · ${detail.from.code} → ${detail.to.code}`
      const closeBtn = document.createElement("button")
      closeBtn.type = "button"
      closeBtn.className = "tele-stage__popover-close"
      closeBtn.setAttribute("aria-label", "Cancel link")
      closeBtn.textContent = "×"
      closeBtn.addEventListener("click", () => closePopovers(true))
      head.append(headingText, closeBtn)
      pop.appendChild(head)

      const summary = document.createElement("p")
      summary.className = "tele-stage__popover-sub"
      summary.textContent = `${detail.from.title} → ${detail.to.title}`
      pop.appendChild(summary)

      const bothDated =
        detail.from.date !== "undated" &&
        detail.to.date !== "undated" &&
        detail.from.date > detail.to.date

      const isSeriesLink = detail.from.kind === "series" && detail.to.kind === "point"
      const options = isSeriesLink
        ? [{value: "bears_on", label: "Bears on", tone: "signal", hint: "Series bears on point"}]
        : [
            {
              value: "led_to",
              label: "Led to",
              tone: "fact",
              hint: bothDated ? "Cause is dated after effect" : "Cause → Effect",
            },
            {value: "supports", label: "Supports", tone: "support", hint: "Backs up node"},
            {value: "contradicts", label: "Contradicts", tone: "dispute", hint: "Challenges node"},
            {value: "related", label: "Related", tone: "neutral", hint: "Connected context"},
          ]

      const grid = document.createElement("div")
      grid.className = "tele-stage__relation-grid"

      for (const opt of options) {
        const btn = document.createElement("button")
        btn.type = "button"
        btn.className = "tele-stage__relation-btn"
        btn.dataset.relation = opt.value
        btn.dataset.tone = opt.tone

        const dot = document.createElement("span")
        dot.className = "tele-stage__dot"
        dot.dataset.tone = opt.tone
        dot.setAttribute("aria-hidden", "true")

        const labelWrap = document.createElement("span")
        labelWrap.className = "tele-stage__relation-copy"
        const main = document.createElement("strong")
        main.textContent = opt.label
        const sub = document.createElement("small")
        sub.textContent = opt.hint
        labelWrap.append(main, sub)

        btn.append(dot, labelWrap)
        btn.addEventListener("click", () => {
          pushToLive("recon_create_link", {
            from_node_id: detail.from.raw_id,
            to_node_id: detail.to.raw_id,
            relation: opt.value,
          })
          setEditStatus(`Linked ${detail.from.code} → ${detail.to.code} (${opt.label}).`)
          closePopovers(true)
        })
        grid.appendChild(btn)
      }
      pop.appendChild(grid)

      const actions = document.createElement("div")
      actions.className = "tele-stage__popover-actions"
      const cancelBtn = document.createElement("button")
      cancelBtn.type = "button"
      cancelBtn.className = "tele-stage__btn"
      cancelBtn.textContent = "Cancel"
      cancelBtn.addEventListener("click", () => closePopovers(true))
      actions.appendChild(cancelBtn)
      pop.appendChild(actions)

      popoverLayer.appendChild(pop)
      positionPopover(pop, detail.screenX, detail.screenY)
      const firstBtn = grid.querySelector<HTMLButtonElement>("button")
      firstBtn?.focus()
    }

    const openEdgeDeletePopover = (detail: EdgeSelectDetail) => {
      if (!popoverLayer || !editMode || !detail.edge.raw_id) return
      closePopovers(false)

      const pop = document.createElement("div")
      pop.className = "tele-stage__popover tele-stage__popover--compact"
      pop.dataset.telePopover = "edge"
      pop.setAttribute("role", "dialog")
      pop.setAttribute("aria-label", "Edit or delete line")

      const head = document.createElement("div")
      head.className = "tele-stage__popover-head"
      const label = document.createElement("span")
      label.textContent = `LINE · ${formatRelationName(detail.edge.relation).toUpperCase()}`
      const closeBtn = document.createElement("button")
      closeBtn.type = "button"
      closeBtn.className = "tele-stage__popover-close"
      closeBtn.setAttribute("aria-label", "Close line options")
      closeBtn.textContent = "×"
      closeBtn.addEventListener("click", () => closePopovers(true))
      head.append(label, closeBtn)
      pop.appendChild(head)

      const summary = document.createElement("p")
      summary.className = "tele-stage__popover-sub"
      const fromText = detail.from ? `${detail.from.code} ${detail.from.label}` : detail.edge.from
      const toText = detail.to ? `${detail.to.code} ${detail.to.label}` : detail.edge.to
      summary.textContent = `${fromText} → ${toText}`
      pop.appendChild(summary)

      const actions = document.createElement("div")
      actions.className = "tele-stage__popover-actions"

      const cancelBtn = document.createElement("button")
      cancelBtn.type = "button"
      cancelBtn.className = "tele-stage__btn"
      cancelBtn.textContent = "Cancel"
      cancelBtn.addEventListener("click", () => closePopovers(true))

      const delBtn = document.createElement("button")
      delBtn.type = "button"
      delBtn.className = "tele-stage__btn tele-stage__btn--danger"
      delBtn.dataset.teleAction = "delete-edge"
      delBtn.textContent = "Delete line"
      delBtn.addEventListener("click", () => {
        pushToLive("recon_delete_link", {link_id: detail.edge.raw_id})
        setEditStatus("Line deleted.")
        closePopovers(true)
      })

      actions.append(cancelBtn, delBtn)
      pop.appendChild(actions)

      popoverLayer.appendChild(pop)
      positionPopover(pop, detail.screenX, detail.screenY)
      delBtn.focus()
    }

    const submitAgentPrompt = (rawText?: string) => {
      const input = root.querySelector<HTMLInputElement>("[data-tele-agent-input]")
      const prompt = (rawText ?? input?.value ?? "").trim()
      if (!prompt) {
        input?.focus()
        return
      }
      const hopSelect = root.querySelector<HTMLSelectElement>("[data-tele-agent-hop]")
      const hop = Number(hopSelect?.value ?? selectedHop) || 1
      const eventOn =
        payload.kind === "chain" ? (payload.hop_dates?.[String(hop)] ?? "") : ""
      pushToLive("recon_agent_node", {prompt, hop, event_on: eventOn})
      if (input) input.value = ""
      setEditStatus(`Agent created node on HOP ${hop}.`)
    }

    const stopVoice = () => {
      if (voiceCurrent) {
        voiceCurrent.stop()
        voiceCurrent = null
      }
      const voiceBtn = root.querySelector<HTMLButtonElement>('[data-tele-action="voice-node"]')
      voiceBtn?.setAttribute("aria-pressed", "false")
    }

    const toggleVoice = () => {
      if (voiceCurrent) {
        stopVoice()
        setEditStatus(DEFAULT_EDIT_HINT)
        return
      }
      const Listening = earClass()
      const input = root.querySelector<HTMLInputElement>("[data-tele-agent-input]")
      const voiceBtn = root.querySelector<HTMLButtonElement>('[data-tele-action="voice-node"]')
      if (!Listening) {
        setEditStatus("Voice capture needs a speech-enabled browser. Type your prompt instead.", "error")
        input?.focus()
        return
      }

      const ear = new Listening()
      let heard = ""
      let stopped = false
      ear.lang = document.documentElement.lang || navigator.language || "en-US"
      ear.interimResults = true
      ear.continuous = false

      ear.onresult = event => {
        heard = Array.from(event.results, result => result[0]?.transcript ?? "").join("").trim()
        if (input) {
          input.value = heard
          input.dispatchEvent(new Event("input", {bubbles: true}))
        }
        setEditStatus(heard ? `Heard: "${heard}"` : "Listening...", "listening")
      }
      ear.onerror = event => {
        stopped = true
        if (REFUSED_MIC.has(event.error)) {
          setEditStatus("Microphone blocked.", "error")
        } else {
          setEditStatus("Could not hear audio. Try again or type your prompt.", "error")
        }
      }
      ear.onend = () => {
        if (voiceCurrent?.ear === ear) voiceCurrent = null
        voiceBtn?.setAttribute("aria-pressed", "false")
        if (!stopped && heard !== "") {
          submitAgentPrompt(heard)
        }
      }

      voiceCurrent = {
        ear,
        stop: () => {
          stopped = true
          ear.stop()
        },
      }
      voiceBtn?.setAttribute("aria-pressed", "true")
      setEditStatus("Listening… speak the node to create.", "listening")
      ear.start()
    }

    const onNavigate = (href: string, patch?: boolean) => triggerLink(root, href, patch)

    const onArchiveNode = (rawId: string) => {
      pushToLive("recon_archive_node", {node_id: rawId})
      setEditStatus("Node archived to Library.")
      closePopovers(true)
    }

    const syncRailActive = (attr: string, activeId: string | null) => {
      root.querySelectorAll<HTMLElement>(`[${attr}]`).forEach(el => {
        const val = el.getAttribute(attr)
        el.dataset.active = String(activeId !== null && val === activeId)
      })
    }

    const onLock = (lock: LockInfo | null) => {
      renderLockCard(readout, lock, onNavigate, editMode ? onArchiveNode : undefined)
    }

    let renderer: StageRenderer & {pauseIsland?: () => void; resumeIsland?: () => void}
    let drawStaticFrame = () => {}

    if (payload.kind === "chain") {
      renderer = createChainGraphRenderer(root, viewport, payload, {
        onLock,
        onFocusNode: id => syncRailActive("data-tele-node", id),
        onNavigate,
        onArchiveNode,
        onDragState: dragging => {
          root.dataset.dragging = String(dragging)
        },
        onLinkDragState: linking => {
          root.dataset.linking = String(linking)
        },
        onHopClick: detail => openHopComposer(detail),
        onLinkDraft: detail => openLinkPicker(detail),
        onEdgeSelect: detail => openEdgeDeletePopover(detail),
        onCanvasDismiss: () => closePopovers(true),
        onViewportChange: state => {
          updateZoomReadout(state.zoom)
          root.dataset.panX = String(Math.round(state.panX))
          root.dataset.panY = String(Math.round(state.panY))
          root.dataset.zoom = state.zoom.toFixed(2)
        },
        onRequestFrame: () => drawStaticFrame(),
      })
    } else if (payload.kind === "lake") {
      renderer = createLakeScannerRenderer(canvas!, payload, palette, {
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
      renderer = createPipelineRenderer(canvas!, payload, palette, {
        onLock,
        onFocusFinding: id => {
          activeFinding = id
          syncRailActive("data-tele-finding", id)
        },
        onNavigate,
      })
    }
    this.renderer = renderer

    drawStaticFrame = () => {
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
      const interactive = root.dataset.dragging === "true" || root.dataset.linking === "true"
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
      if (payload.kind === "chain") return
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

    const onKeyDown = (event: KeyboardEvent) => {
      if (payload.kind !== "chain" || !editMode) return

      if (event.key === "Escape") {
        if (popoverLayer && popoverLayer.childElementCount > 0) {
          event.preventDefault()
          closePopovers(true)
        }
        return
      }

      if (isEditableElement(event.target)) return

      const step = event.shiftKey ? 96 : 48
      switch (event.key) {
        case "ArrowLeft":
          event.preventDefault()
          renderer.panBy?.(step, 0)
          drawStaticFrame()
          break
        case "ArrowRight":
          event.preventDefault()
          renderer.panBy?.(-step, 0)
          drawStaticFrame()
          break
        case "ArrowUp":
          event.preventDefault()
          renderer.panBy?.(0, step)
          drawStaticFrame()
          break
        case "ArrowDown":
          event.preventDefault()
          renderer.panBy?.(0, -step)
          drawStaticFrame()
          break
        case "+":
        case "=":
          event.preventDefault()
          renderer.zoomBy?.(1.18)
          drawStaticFrame()
          break
        case "-":
        case "_":
          event.preventDefault()
          renderer.zoomBy?.(1 / 1.18)
          drawStaticFrame()
          break
        case "0":
          event.preventDefault()
          renderer.fit()
          drawStaticFrame()
          break
      }
    }

    const onInput = (event: Event) => {
      if (!(event.target instanceof HTMLInputElement || event.target instanceof HTMLSelectElement)) return
      if (event.target.matches("[data-tele-lib-search]")) {
        libQuery = event.target.value
        applyLibraryFilter()
      } else if (event.target.matches("[data-tele-agent-hop]")) {
        selectedHop = Number(event.target.value) || 1
      }
    }

    const onAgentInputKeyDown = (event: KeyboardEvent) => {
      if (!(event.target instanceof HTMLInputElement)) return
      if (event.target.matches("[data-tele-agent-input]") && event.key === "Enter") {
        event.preventDefault()
        submitAgentPrompt()
      }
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
        } else if (action === "edit-mode") {
          const nextEditing = btn.dataset.teleValue === "edit"
          if (payload.kind === "chain" && payload.editable) {
            editMode = nextEditing
            if (!editMode) {
              stopVoice()
              closePopovers(true)
            } else {
              setEditStatus(DEFAULT_EDIT_HINT)
            }
            renderer.setEditMode?.(editMode)
            syncControlsDom()
            drawStaticFrame()
            scheduleFrame()
            if (editMode) viewport.focus({preventScroll: true})
          }
        } else if (action === "zoom-in") {
          renderer.zoomBy?.(1.18)
          drawStaticFrame()
        } else if (action === "zoom-out") {
          renderer.zoomBy?.(1 / 1.18)
          drawStaticFrame()
        } else if (action === "voice-node") {
          toggleVoice()
        } else if (action === "agent-submit") {
          submitAgentPrompt()
        } else if (action === "rail-tab") {
          const nextTab = btn.dataset.teleValue === "library" ? "library" : "nodes"
          railTab = nextTab
          syncControlsDom()
        } else if (action === "lib-filter") {
          const nextFilter = btn.dataset.teleValue
          libFilter =
            nextFilter === "archived" || nextFilter === "stock" ? nextFilter : "all"
          applyLibraryFilter()
        } else if (action === "lib-restore") {
          const source = btn.dataset.libSource ?? "stock"
          const id = btn.dataset.libId ?? ""
          const eventOn =
            payload.kind === "chain" ? (payload.hop_dates?.[String(selectedHop)] ?? "") : ""
          pushToLive("recon_restore_library_node", {source, id, event_on: eventOn})
          setEditStatus(`Added from Library onto HOP ${selectedHop}.`)
        } else if (action === "lib-delete") {
          const id = btn.dataset.libId ?? ""
          if (id) {
            pushToLive("recon_remove_library_node", {library_node_id: id})
          }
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
    root.addEventListener("input", onInput)
    root.addEventListener("change", onInput)
    root.addEventListener("keydown", onKeyDown)
    root.addEventListener("keydown", onAgentInputKeyDown)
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

    syncControlsDom()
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
      stopVoice()
      stopLoop()
      resizeObserver?.disconnect()
      intersectionObserver?.disconnect()
      document.removeEventListener("visibilitychange", onVisibility)
      root.removeEventListener("click", onClick)
      root.removeEventListener("input", onInput)
      root.removeEventListener("change", onInput)
      root.removeEventListener("keydown", onKeyDown)
      root.removeEventListener("keydown", onAgentInputKeyDown)
      root.removeEventListener("pointerover", onPointerOver)
      root.removeEventListener("pointerout", onPointerOut)
      renderer.destroy()
    }
  },

  updated(this: TelemetryHook) {
    this.refreshFromDom?.()
  },

  disconnected(this: TelemetryHook) {
    this.renderer?.pauseIsland?.()
  },

  reconnected(this: TelemetryHook) {
    this.renderer?.resumeIsland?.()
  },

  destroyed(this: TelemetryHook) {
    this.cleanup?.()
  },
}
