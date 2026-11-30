import {animate, createScope, utils, type Scope} from "animejs"

import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {ChainFieldRenderer} from "../chain_field/chain_field_renderer"
import {framing, outputSign, type FieldCamera, type FieldState} from "../chain_field/model"
import {showingTheme, watchTheme} from "../theme"

type FieldHook = {
  el: HTMLElement
  pushEvent(name: string, payload: {id: string}, onReply: () => void): void
  connected?: boolean
  island?: CanvasIslandController
  scope?: Scope
  sync?: (reconnected?: boolean) => void
}

const stateOf = (root: HTMLElement): FieldState => ({
  nodes: JSON.parse(root.dataset.nodes!),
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
        // Multiple clicks can reach the server before it sends their patches.
        const pressed = new Map<string, {subtracted: boolean}>()
        let dragged = false
        let drag: {
          id: number; x: number; y: number; yaw: number; pitch: number; moved: boolean
          last: number; yawVelocity: number; pitchVelocity: number
        } | undefined
        const hideTag = () => {
          tag.hidden = true
          canvas.style.cursor = ""
        }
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
          const label = node.tag.charAt(0).toUpperCase() + node.tag.slice(1)
          tag.textContent = `${node.subtracted ? "− Subtracted" : "+ Active"} · ${label} · ${node.title}`
          tag.hidden = false
          const rect = root.getBoundingClientRect()
          const x = clamp(event.clientX - rect.left + 12, 6, rect.width - tag.offsetWidth - 6)
          const y = clamp(event.clientY - rect.top - tag.offsetHeight - 10, 6, rect.height - tag.offsetHeight - 6)
          tag.style.translate = `${x}px ${y}px`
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
          const edit = {subtracted: !(pressed.get(node.id)?.subtracted ?? node.subtracted)}
          pressed.set(node.id, edit)
          island.renderer()?.burst(node.id, outputSign({...node, ...edit}))
          island.nudge()
          this.pushEvent("toggle_node", {id: node.id}, () => {
            if (pressed.get(node.id) === edit) pressed.delete(node.id)
          })
        }, {signal})
        canvas.addEventListener("pointercancel", stopDrag, {signal})
        canvas.addEventListener("lostpointercapture", event => {
          if (drag?.id === event.pointerId) stopDrag()
        }, {signal})
        canvas.addEventListener("pointerleave", hideTag, {signal})

        this.sync = (reconnected = false) => {
          if (reconnected) pressed.clear()
          const next = stateOf(root)
          const field = island.renderer()
          field?.setState(next)
          const changedPerspective = state.perspective !== next.perspective
          if (changedPerspective) {
            stopDrag()
            pressed.clear()
            scope.methods.frame!(framing(next.perspective), 640)
          }
          for (const node of next.nodes) {
            const before = state.nodes.find(previous => previous.id === node.id)
            if (before?.subtracted === node.subtracted) continue
            if (!pressed.has(node.id)) field?.burst(node.id, outputSign(node))
          }
          state = next
          hideTag()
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
    this.sync?.(true)
    this.island?.resume()
  },
  destroyed(this: FieldHook) {
    this.island?.destroy()
    this.scope?.revert()
  },
}
