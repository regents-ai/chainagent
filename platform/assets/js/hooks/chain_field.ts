import {createScope, utils, type Scope} from "animejs"

import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {ChainFieldRenderer} from "../chain_field/chain_field_renderer"
import {createDirector, type Director} from "../chain_field/director"
import {outputSign, type Ink, type Inks, type Scene, type SceneNode} from "../chain_field/model"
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

const sceneOf = (root: HTMLElement): Scene => JSON.parse(root.dataset.scene!)
const selectedOf = (root: HTMLElement) => Number(root.dataset.selectedChain)

// The page's inks, as the theme currently paints them.
const inksOf = (root: HTMLElement): Inks => Object.fromEntries(
  Array.from(root.querySelectorAll<HTMLElement>("[data-chain-inks] [data-ink]"), probe => {
    const [r, g, b] = utils.parseColor(getComputedStyle(probe).color)
    return [probe.dataset.ink as Ink, [r / 255, g / 255, b / 255]]
  }),
) as Inks

const clamp = (value: number, min: number, max: number) => Math.max(min, Math.min(value, max))

export const ChainField = {
  mounted(this: FieldHook) {
    const root = this.el
    const calm = window.matchMedia("(prefers-reduced-motion: reduce)")
    let nudge = () => {}
    let view = () => {}
    let director!: Director
    const scope = createScope({root}).add(() => {
      director = createDirector(sceneOf(root), selectedOf(root), () => calm.matches, () => nudge())
    })
    scope.add("focus", director.focus).add("burst", director.burst).add("retarget", director.retarget).add("release", director.release)
    this.scope = scope
    const {look} = director.scene
    const yawOf = (yaw: number) => clamp(yaw, look.yaw - 1.15, look.yaw + 1.15)
    const pitchOf = (pitch: number) => clamp(pitch, -0.45, 0.9)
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
        return createChainFieldRenderer(canvas, size, lost, director, inksOf(root), showingTheme() === "light", calm.matches, () => view())
      },
      interact: island => {
        nudge = island.nudge
        const canvas = island.canvas()
        const tag = root.querySelector<HTMLElement>("[data-chain-tag]")!
        const axis = root.querySelector<HTMLElement>("[data-chain-axis]")!
        const listeners = new AbortController()
        const {signal} = listeners
        const rowFor = (id: string) => workbench.querySelector<HTMLElement>(`#home-wb-node-${CSS.escape(id)}`)
        const chipFor = (id: string) => workbench.querySelector<HTMLButtonElement>(`[data-chain-id="${CSS.escape(id)}"]`)
        const eventRow = (target: EventTarget | null) =>
          target instanceof Element ? target.closest<HTMLElement>("[data-node-id], [data-chain-id]") : null
        const chainNodes = () => director.scene.nodes.filter(node => node.kind === "chain")
        const lastOf = (lane: number) => chainNodes().filter(node => node.lane === lane).at(-1)
        let hovered: SceneNode | undefined
        let chainSummary = false
        let dragged = false
        let drag: {
          id: number; x: number; y: number; yaw: number; pitch: number; moved: boolean
          last: number; yawVelocity: number; pitchVelocity: number
        } | undefined
        const placeTag = (node: SceneNode) => {
          const anchor = island.renderer()?.nodeAnchor(node.id)
          if (!anchor) return
          const rect = root.getBoundingClientRect()
          const x = clamp(anchor.u * rect.width - tag.offsetWidth / 2, 6, rect.width - tag.offsetWidth - 6)
          const y = clamp(anchor.v * rect.height - tag.offsetHeight - 5, 6, rect.height - tag.offsetHeight - 6)
          tag.style.translate = `${x}px ${y}px`
        }
        view = () => {
          const end = island.renderer()?.axisAnchor()
          if (end) {
            // The label rides the end of the time axis, and keeps to the frame when a drag carries that end past it.
            const {width, height} = root.getBoundingClientRect()
            Object.assign(axis.style, {
              left: `${clamp(end.u * width, axis.offsetWidth + 6, width - 6)}px`,
              top: `${clamp(end.v * height, axis.offsetHeight + 12, height - 6)}px`,
            })
          }
          if (hovered && !tag.hidden) placeTag(hovered)
        }
        const hideTag = () => {
          if (hovered) {
            rowFor(hovered.id)?.removeAttribute("data-hovered")
            workbench.querySelector("[data-hovered-chain]")?.removeAttribute("data-hovered-chain")
            scope.methods.focus!(undefined, undefined)
          }
          hovered = undefined
          tag.hidden = true
          canvas.style.cursor = ""
        }
        const showTag = (node: SceneNode, summary = false) => {
          const chain = director.scene.chains.find(chain => chain.lane === node.lane)
          if (hovered?.id !== node.id) hideTag()
          if (hovered?.id !== node.id || chainSummary !== summary) {
            scope.methods.focus!(summary ? undefined : node.id, summary ? node.lane : undefined)
          }
          chainSummary = summary
          const chip = chipFor(chain?.id ?? "core")
          workbench.querySelector("[data-hovered-chain]")?.removeAttribute("data-hovered-chain")
          if (summary || !rowFor(node.id)) chip?.setAttribute("data-hovered-chain", "true")
          hovered = node
          const row = rowFor(node.id)
          if (row && !summary) row.dataset.hovered = "true"
          else row?.removeAttribute("data-hovered")
          if (!island.renderer()) return
          const label = node.tag!.charAt(0).toUpperCase() + node.tag!.slice(1)
          const status = node.subtracted ? "− Disagreed" : outputSign(node) < 0 ? "− Active" : "+ Active"
          tag.textContent = summary && chip ? chip.ariaLabel
            : [node.lane ? chain?.title : undefined, status, label, node.title].filter(Boolean).join(" · ")
          if (node.terminal) tag.textContent += root.dataset.terminalEffect === "1" ? " · Terminal +" : " · Terminal −"
          tag.hidden = false
          placeTag(node)
        }
        const enterRow = (event: Event) => {
          const row = eventRow(event.target)
          const chain = director.scene.chains.find(chain => chain.id === row?.dataset.chainId)
          const node = chain ? lastOf(chain.lane) : chainNodes().find(node => node.id === row?.dataset.nodeId)
          if (node) showTag(node, Boolean(chain))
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
          return island.renderer()?.nodeAt((event.clientX - rect.left) / rect.width, (event.clientY - rect.top) / rect.height)?.spec
        }
        const stopDrag = () => {
          if (drag && canvas.hasPointerCapture(drag.id)) canvas.releasePointerCapture(drag.id)
          drag = undefined
          hideTag()
        }

        island.onReady(() => {
          view()
          if (hovered) showTag(hovered, chainSummary)
        })

        const unwatchTheme = watchTheme(theme => {
          island.renderer()?.setInks(inksOf(root), theme === "light")
          island.nudge()
        })
        calm.addEventListener("change", () => {
          island.renderer()?.setCalm(calm.matches)
          island.nudge()
        }, {signal})
        canvas.addEventListener("pointerdown", event => {
          if (!event.isPrimary || event.button !== 0 || !island.renderer()) return
          hideTag()
          dragged = false
          director.hold()
          const {yaw, pitch} = director.camera
          drag = {id: event.pointerId, x: event.clientX, y: event.clientY, yaw, pitch, moved: false, last: event.timeStamp, yawVelocity: 0, pitchVelocity: 0}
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
            drag.yawVelocity = (yaw - director.camera.yaw) / elapsed
            drag.pitchVelocity = (pitch - director.camera.pitch) / elapsed
            drag.last = event.timeStamp
            Object.assign(director.camera, {yaw, pitch})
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
          if (ended.moved && event.timeStamp - ended.last < 80) {
            scope.methods.release!(
              yawOf(director.camera.yaw + clamp(ended.yawVelocity * 140, -0.28, 0.28)),
              pitchOf(director.camera.pitch + clamp(ended.pitchVelocity * 140, -0.16, 0.16)),
            )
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

        let drawn = {scene: root.dataset.scene, selected: root.dataset.selectedChain, effect: root.dataset.terminalEffect}
        this.sync = () => {
          const now = {scene: root.dataset.scene, selected: root.dataset.selectedChain, effect: root.dataset.terminalEffect}
          if (now.scene === drawn.scene && now.selected === drawn.selected && now.effect === drawn.effect) return
          const before = director.scene
          const next = sceneOf(root)
          scope.methods.retarget!(next, selectedOf(root))
          const was = new Map(before.nodes.map(node => [node.id, node]))
          let terminal = now.effect !== drawn.effect || next.chains.some(chain =>
            chain.impact !== before.chains.find(previous => previous.id === chain.id)?.impact)
          for (const node of next.nodes) {
            if (node.kind !== "chain" || was.get(node.id)?.subtracted === node.subtracted) continue
            if (node.terminal) terminal = true
            else scope.methods.burst!(node.id)
          }
          const end = next.nodes.find(node => node.terminal)
          if (end && terminal) scope.methods.burst!(end.id)
          drawn = now
          const nextHover = next.nodes.find(node => node.id === hovered?.id)
          if (nextHover) showTag(nextHover, chainSummary)
          else hideTag()
          island.nudge()
        }
        return () => {
          listeners.abort()
          unwatchTheme()
          stopDrag()
          nudge = () => {}
          view = () => {}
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
