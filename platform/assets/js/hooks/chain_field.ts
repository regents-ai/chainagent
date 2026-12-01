import {animate, createScope, utils, type Scope} from "animejs"

import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {ChainFieldRenderer} from "../chain_field/chain_field_renderer"
import {framing, outputSign, type FieldCamera, type FieldNode, type FieldState} from "../chain_field/model"
import {showingTheme, watchTheme} from "../theme"

type FieldHook = {
  el: HTMLElement
  pushEvent(event: string, payload: {id: string}): unknown
  handleEvent(event: string, callback: (payload: {id: string}) => void): unknown
  tabKeys?: AbortController
  connected?: boolean
  island?: CanvasIslandController
  scope?: Scope
  sync?: () => void
}

const stateOf = (root: HTMLElement): FieldState => ({
  selectedChain: Number(root.dataset.selectedChain),
  nodes: JSON.parse(root.dataset.nodes!),
  feedingChains: JSON.parse(root.dataset.feedingChains!),
  terminalEffect: root.dataset.terminalEffect === "1" ? 1 : -1,
  perspective: root.dataset.perspective!,
  publicCount: Number(root.dataset.chainCount),
})

const clamp = (value: number, min: number, max: number) => Math.max(min, Math.min(value, max))
const yawOf = (yaw: number) => clamp(yaw, -0.9, 0.95)
const pitchOf = (pitch: number) => clamp(pitch, 0.14, 0.88)

export const ChainField = {
  mounted(this: FieldHook) {
    const root = this.el
    const calm = window.matchMedia("(prefers-reduced-motion: reduce)")
    const scope = createScope({root})
    this.scope = scope
    let state = stateOf(root)
    const camera = framing(state.perspective)
    this.connected = true

    const workbench = root.closest(".home-hero")!.querySelector<HTMLElement>("#home-workbench")!
    this.handleEvent("home:evidence-added", ({id}) => {
      const row = document.getElementById(`home-wb-node-${id}`)
      const list = row?.closest<HTMLOListElement>(".home-wb__list")
      if (!list) return
      workbench.querySelector<HTMLInputElement>("#home-wb-input")!.value = ""
      if (list.scrollHeight > list.clientHeight) list.scrollTop = list.scrollHeight
    })
    this.tabKeys = new AbortController()
    workbench.addEventListener("keydown", event => {
      if (!(event.target instanceof HTMLButtonElement) || event.target.getAttribute("role") !== "tab") return
      const tabs = Array.from(workbench.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
      const index = tabs.indexOf(event.target)
      const next = {Home: 0, End: tabs.length - 1, ArrowLeft: (index + tabs.length - 1) % tabs.length,
        ArrowRight: (index + 1) % tabs.length}[event.key]
      if (next === undefined) return
      event.preventDefault()
      tabs[next]!.focus()
      tabs[next]!.click()
    }, {signal: this.tabKeys.signal})

    this.island = createCanvasIsland<ChainFieldRenderer>(root, {}, {
      canvasSelector: "[data-chain-canvas]",
      readyFlag: "chainReady",
      motionSensitive: false,
      continuous: true,
      async browserLoad(canvas, size, lost) {
        const {createChainFieldRenderer} = await import("../chain_field/chain_field_renderer")
        return createChainFieldRenderer(canvas, size, lost, camera, state, showingTheme(), calm.matches)
      },
      interact: island => {
        const canvas = island.canvas()
        const tag = root.querySelector<HTMLElement>("[data-chain-tag]")!
        const listeners = new AbortController()
        const {signal} = listeners
        const rowFor = (id: string) => workbench.querySelector<HTMLElement>(`#home-wb-node-${CSS.escape(id)}`)
        const chipFor = (id: string) => workbench.querySelector<HTMLButtonElement>(`[data-chain-id="${CSS.escape(id)}"]`)
        const eventRow = (target: EventTarget | null) =>
          target instanceof Element ? target.closest<HTMLElement>("[data-node-id], [data-chain-id]") : null
        let hovered: FieldNode | undefined
        let chainSummary = false
        let dragged = false
        let drag: {
          id: number; x: number; y: number; yaw: number; pitch: number; moved: boolean
          last: number; yawVelocity: number; pitchVelocity: number
        } | undefined
        const hideTag = () => {
          if (hovered) {
            rowFor(hovered.id)?.removeAttribute("data-hovered")
            workbench.querySelector("[data-hovered-chain]")?.removeAttribute("data-hovered-chain")
            island.renderer()?.setHoveredChain(undefined)
            island.renderer()?.setHovered(undefined)
            island.nudge()
          }
          hovered = undefined
          tag.hidden = true
          canvas.style.cursor = ""
        }
        const showTag = (node: FieldNode, summary = false) => {
          const chain = state.feedingChains.find(chain => chain.lane === node.lane)
          if (hovered?.id !== node.id || chainSummary !== summary) island.nudge()
          chainSummary = summary
          if (hovered?.id !== node.id) hideTag()
          island.renderer()?.setHovered(summary ? undefined : node.id)
          island.renderer()?.setHoveredChain(summary ? node.lane : undefined)
          const chip = chipFor(chain?.id ?? "core")
          workbench.querySelector("[data-hovered-chain]")?.removeAttribute("data-hovered-chain")
          if (summary || !rowFor(node.id)) chip?.setAttribute("data-hovered-chain", "true")
          hovered = node
          const row = rowFor(node.id)
          if (row && !summary) row.dataset.hovered = "true"
          else row?.removeAttribute("data-hovered")
          const anchor = island.renderer()?.nodeAnchor(node.id)
          if (!anchor) return
          const rect = root.getBoundingClientRect()
          const label = node.tag.charAt(0).toUpperCase() + node.tag.slice(1)
          const status = node.subtracted ? "− Disagreed" : outputSign(node) < 0 ? "− Active" : "+ Active"
          tag.textContent = summary && chip ? chip.ariaLabel
            : [chain?.title, status, label, node.title].filter(Boolean).join(" · ")
          if (node.lane === 0 && node.id === state.nodes[state.nodes.length - 1]?.id) {
            tag.textContent += state.terminalEffect > 0 ? " · Terminal +" : " · Terminal −"
          }
          tag.hidden = false
          const x = clamp(anchor.u * rect.width - tag.offsetWidth / 2, 6, rect.width - tag.offsetWidth - 6)
          const y = clamp(anchor.v * rect.height - tag.offsetHeight - 5, 6, rect.height - tag.offsetHeight - 6)
          tag.style.translate = `${x}px ${y}px`
        }
        const enterRow = (event: Event) => {
          const row = eventRow(event.target)
          const chain = state.feedingChains.find(chain => chain.id === row?.dataset.chainId)
          if (chain) return showTag(chain.nodes[chain.nodes.length - 1]!, true)
          if (row?.dataset.chainId === "core") return showTag(state.nodes[state.nodes.length - 1]!, true)
          const node = [...state.nodes, ...state.feedingChains.flatMap(chain => chain.nodes)].find(node => node.id === row?.dataset.nodeId)
          if (node) showTag(node)
        }
        const leaveRow = (event: PointerEvent | FocusEvent) => {
          if (eventRow(event.target) !== eventRow(event.relatedTarget)) hideTag()
        }
        workbench.addEventListener("pointerover", enterRow, {signal})
        workbench.addEventListener("pointerout", leaveRow, {signal})
        workbench.addEventListener("focusin", enterRow, {signal})
        workbench.addEventListener("focusout", leaveRow, {signal})
        workbench.addEventListener("click", event => {
          if (!(event.target instanceof Element) || !event.target.closest(".home-wb__row-btn")) return
          const row = eventRow(event.target)!
          const previous = workbench.querySelector<HTMLElement>('[data-just-toggled="true"]')
          if (previous) previous.dataset.justToggled = "false"
          row.dataset.justToggled = "true"
        }, {signal})
        const nodeAt = (event: MouseEvent) => {
          const rect = canvas.getBoundingClientRect()
          return island.renderer()?.nodeAt((event.clientX - rect.left) / rect.width, (event.clientY - rect.top) / rect.height)
        }
        scope.add("frame", (destination: Partial<FieldCamera>, duration: number) => {
          hideTag()
          utils.remove(camera)
          if (calm.matches) Object.assign(camera, destination)
          else animate(camera, {...destination, duration, ease: "outCubic", onUpdate: island.nudge})
          island.nudge()
        })
        const stopDrag = () => {
          if (drag && canvas.hasPointerCapture(drag.id)) canvas.releasePointerCapture(drag.id)
          drag = undefined
          hideTag()
        }

        island.onReady(() => {
          const renderer = island.renderer()!
          renderer.setState(state)
          renderer.setTheme(showingTheme())
          renderer.setCalm(calm.matches)
          if (hovered) {
            renderer.setHovered(hovered.id)
            showTag(hovered, chainSummary)
          }
        })

        const unwatchTheme = watchTheme(theme => {
          island.renderer()?.setTheme(theme)
          island.nudge()
        })
        calm.addEventListener("change", () => {
          if (calm.matches) scope.methods.frame!(framing(state.perspective), 0)
          island.renderer()?.setCalm(calm.matches)
          island.nudge()
        }, {signal})
        canvas.addEventListener("pointerdown", event => {
          if (!event.isPrimary || event.button !== 0 || !island.renderer()) return
          hideTag()
          dragged = false
          utils.remove(camera)
          drag = {
            id: event.pointerId, x: event.clientX, y: event.clientY, yaw: camera.yaw, pitch: camera.pitch,
            moved: false, last: event.timeStamp, yawVelocity: 0, pitchVelocity: 0,
          }
          canvas.setPointerCapture(event.pointerId)
        }, {signal})
        canvas.addEventListener("pointermove", event => {
          if (drag) {
            if (event.pointerId !== drag.id) return
            const dx = event.clientX - drag.x
            const dy = event.clientY - drag.y
            if (!drag.moved && Math.hypot(dx, dy) < 5) return
            drag.moved = true
            canvas.style.cursor = "grabbing"
            const yaw = yawOf(drag.yaw - 2.8 * dx / canvas.clientWidth)
            const pitch = pitchOf(drag.pitch + 1.4 * dy / canvas.clientHeight)
            const elapsed = Math.max(8, event.timeStamp - drag.last)
            drag.yawVelocity = (yaw - camera.yaw) / elapsed
            drag.pitchVelocity = (pitch - camera.pitch) / elapsed
            drag.last = event.timeStamp
            Object.assign(camera, {yaw, pitch})
            island.nudge()
            return
          }
          if (event.pointerType === "touch") return
          const node = nodeAt(event)
          if (!node) return hideTag()
          showTag(node)
          canvas.style.cursor = "pointer"
        }, {signal})
        canvas.addEventListener("pointerup", event => {
          if (!drag || event.pointerId !== drag.id) return
          const ended = drag
          dragged = ended.moved
          stopDrag()
          if (ended.moved && !calm.matches && event.timeStamp - ended.last < 80) {
            scope.methods.frame!({
              yaw: yawOf(camera.yaw + clamp(ended.yawVelocity * 140, -0.28, 0.28)),
              pitch: pitchOf(camera.pitch + clamp(ended.pitchVelocity * 140, -0.16, 0.16)),
            }, 460)
          }
        }, {signal})
        canvas.addEventListener("click", event => {
          if (dragged || !this.connected) return
          const node = nodeAt(event)
          if (!node) return
          const button = rowFor(node.id)?.querySelector<HTMLButtonElement>(".home-wb__row-btn")
          if (button) button.click()
          else this.pushEvent("toggle_node", {id: node.id})
        }, {signal})
        canvas.addEventListener("pointercancel", stopDrag, {signal})
        canvas.addEventListener("lostpointercapture", event => {
          if (drag?.id === event.pointerId) stopDrag()
        }, {signal})
        canvas.addEventListener("pointerleave", hideTag, {signal})

        this.sync = () => {
          const next = stateOf(root)
          const field = island.renderer()
          field?.setState(next)
          const changedPerspective = state.perspective !== next.perspective
          if (changedPerspective) {
            stopDrag()
            scope.methods.frame!(framing(next.perspective), 640)
          }
          const terminal = next.nodes[next.nodes.length - 1]
          const feederChanged = next.feedingChains.some(chain =>
            chain.impact !== state.feedingChains.find(previous => previous.id === chain.id)?.impact)
          let burstTerminal = feederChanged || state.terminalEffect !== next.terminalEffect
          for (const node of next.nodes) {
            const before = state.nodes.find(previous => previous.id === node.id)
            if (before?.subtracted === node.subtracted) continue
            if (node.id === terminal?.id) burstTerminal = true
            else field?.burst(node.id, outputSign(node))
          }
          if (terminal && burstTerminal) field?.burst(terminal.id, next.terminalEffect)
          state = next
          const nextHover = [...next.nodes, ...next.feedingChains.flatMap(chain => chain.nodes)].find(node => node.id === hovered?.id)
          if (nextHover) showTag(nextHover, chainSummary)
          else hideTag()
          island.nudge()
        }
        return () => {
          listeners.abort()
          unwatchTheme()
          stopDrag()
          this.sync = undefined
        }
      },
    })
    this.island.mount()
  },
  updated(this: FieldHook) { this.sync?.() },
  disconnected(this: FieldHook) {
    this.connected = false
    this.island?.pause()
  },
  reconnected(this: FieldHook) {
    this.connected = true
    this.sync?.()
    this.island?.resume()
  },
  destroyed(this: FieldHook) {
    this.tabKeys?.abort()
    this.island?.destroy()
    this.scope?.revert()
  },
}
