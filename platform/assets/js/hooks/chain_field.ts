import {createScope, utils, type Scope} from "animejs"

import {createCanvasIsland, type CanvasIslandController} from "../canvas_island"
import type {ChainFieldRenderer} from "../chain_field/chain_field_renderer"
import {createDirector, type Director} from "../chain_field/director"
import type {FeedItem, Ink, Inks, Scene, SceneNode} from "../chain_field/model"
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
  cancelPress?: () => void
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

// What the readout says for a node: a Workbench node's chain, stance, type, title and
// date; an output's own summary.
function readout(node: SceneNode, scene: Scene) {
  if (node.kind === "output") return node.title
  const chain = node.lane ? scene.chains.find(chain => chain.lane === node.lane)?.title : undefined
  const label = node.tag.charAt(0).toUpperCase() + node.tag.slice(1)
  if (node.kind === "series") return [chain, node.stance, label, node.title, `Latest ${node.feed.at(-1)?.text}`].filter(Boolean).join(" · ")
  return [chain, node.stance, label, node.title, node.when].filter(Boolean).join(" · ")
}

export const ChainField = {
  mounted(this: FieldHook) {
    const root = this.el
    let nudge = () => {}
    let view = (_moved: boolean) => {}
    let paused = false
    let director!: Director
    const workbench = root.closest(".home-hero")!.querySelector<HTMLElement>("#home-workbench")!
    // Keyboard changes in the Workbench show at once, without easing.
    const instant = () => workbench.contains(document.activeElement) && document.activeElement?.matches(":focus-visible") === true
    const scope = createScope({root}).add(() => {
      director = createDirector(sceneOf(root), selectedOf(root), instant, () => nudge())
    })
    scope.add("focus", director.focus).add("burst", director.burst).add("retarget", director.retarget).add("release", director.release)
    this.scope = scope
    // The orbit keeps the eye on the planes' dated side and above the floor.
    const rest = director.scene.camera
    const yawOf = (yaw: number) => clamp(yaw, rest.yaw - 0.3, rest.yaw + 0.75)
    const pitchOf = (pitch: number) => clamp(pitch, 0.12, 0.85)
    this.connected = true

    this.handleEvent("home:evidence-added", ({id}) => {
      const row = document.getElementById(`home-wb-node-${id}`)
      const list = row?.closest<HTMLOListElement>(".home-wb__list")
      if (!list) return
      workbench.querySelector<HTMLInputElement>("#home-wb-input")!.value = ""
      if (list.scrollHeight > list.clientHeight) list.scrollTop = list.scrollHeight
    })
    this.tabKeys = new AbortController()
    // The input owns the visitor's proposed weight. The conclusion and the graph
    // keep showing the LiveView's last calculation until the change comes back.
    workbench.addEventListener("input", event => {
      const input = event.target
      if (!(input instanceof HTMLInputElement) || !input.matches(".home-wb__range")) return
      const output = input.form?.querySelector<HTMLOutputElement>("output")
      if (output) output.value = input.value
      input.style.setProperty("--fill", `${100 * (input.valueAsNumber - Number(input.min)) / (Number(input.max) - Number(input.min))}%`)
    }, {signal: this.tabKeys.signal})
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
      motionSensitive: true,
      continuous: true,
      async browserLoad(canvas, size, lost) {
        const {createChainFieldRenderer} = await import("../chain_field/chain_field_renderer")
        return createChainFieldRenderer(canvas, size, lost, director, inksOf(root), showingTheme() === "light", moved => view(moved))
      },
      interact: island => {
        nudge = island.nudge
        const canvas = island.canvas()
        const tag = root.querySelector<HTMLElement>("[data-chain-tag]")!
        const dates = Array.from(root.querySelectorAll<HTMLElement>("[data-plane-label]"))
        const listeners = new AbortController()
        const {signal} = listeners
        const figure = root.closest("figure")!
        const pauseButton = figure.querySelector<HTMLButtonElement>("[data-chain-pause]")!
        let pausedForFrameRate = false
        const updatePlayback = () => {
          const stopped = paused || pausedForFrameRate
          island.renderer()?.setPaused(stopped)
          const action = stopped ? "Resume" : "Pause"
          pauseButton.textContent = action
          pauseButton.setAttribute("aria-label", `${action} motion`)
          island.nudge()
        }
        pauseButton.addEventListener("click", () => {
          paused = !(paused || pausedForFrameRate)
          pausedForFrameRate = false
          updatePlayback()
        }, {signal})
        figure.querySelector("[data-chain-replay]")!.addEventListener("click", () => {
          paused = false
          pausedForFrameRate = false
          island.renderer()?.replay()
          updatePlayback()
        }, {signal})
        island.onStrain(strained => {
          pausedForFrameRate = strained
          updatePlayback()
        })
        const rowFor = (id: string) => workbench.querySelector<HTMLElement>(`#home-wb-node-${CSS.escape(id)}`)
        const tabFor = (chain: string) => workbench.querySelector<HTMLButtonElement>(`[role="tab"][data-chain-id="${CSS.escape(chain)}"]`)
        const eventRow = (target: EventTarget | null) =>
          target instanceof Element ? target.closest<HTMLElement>("[data-node-id], [data-chain-id]") : null
        const outputOf = (chain: string) => director.scene.nodes.find(node => node.id === `output-${chain}`)
        let hovered: SceneNode | undefined
        let drag: {
          id: number; x: number; y: number; yaw: number; pitch: number; moved: boolean
          last: number; yawVelocity: number; pitchVelocity: number
          nodeId?: string; lastHit: number
        } | undefined
        const placeTag = (node: SceneNode) => {
          const anchor = island.renderer()?.nodeAnchor(node.id)
          if (!anchor) return
          const rect = root.getBoundingClientRect()
          const x = clamp(anchor.u * rect.width - tag.offsetWidth / 2, 6, rect.width - tag.offsetWidth - 6)
          const y = clamp(anchor.v * rect.height - tag.offsetHeight - 5, 6, rect.height - tag.offsetHeight - 6)
          tag.style.translate = `${x}px ${y}px`
        }
        // Each date rides above its plane. Counting back from today, every date that
        // would touch its neighbour steps aside, always every other one or more, so the
        // dates that stay are evenly spaced and today's always shows.
        const placeDates = (renderer: ChainFieldRenderer, width: number) => {
          const anchors = renderer.planeAnchors()
          const spans = dates.map((label, i) => {
            const x = anchors[i]!.u * width
            return {label, x, half: label.offsetWidth / 2, y: anchors[i]!.v * root.clientHeight}
          })
          const last = spans.length - 1
          const fits = (stride: number) => spans.every((span, i) => {
            const next = spans[i + stride]
            return (last - i) % stride !== 0 || !next || span.x + span.half + 6 <= next.x - next.half
          })
          const stride = [1, 2, 3, 4].find(fits) ?? 5
          spans.forEach(({label, x, y}, i) => {
            label.style.visibility = (last - i) % stride === 0 ? "visible" : "hidden"
            label.style.left = "0"
            label.style.top = "0"
            label.style.translate = `calc(${x}px - 50%) calc(${y}px - 100% - .35rem)`
          })
        }
        // A chip rides its stream's packet, hanging just below it, in its item's ink.
        const showItem = (element: HTMLElement, {text, ink}: FeedItem) => {
          if (element.textContent !== text) element.textContent = text
          element.dataset.streamInk = ink
        }
        const placeChips = (renderer: ChainFieldRenderer, width: number, height: number) => {
          const riding = new Map(renderer.chips().map(chip => [chip.id, chip]))
          for (const element of root.querySelectorAll<HTMLElement>("[data-chain-chip]")) {
            const chip = riding.get(element.dataset.chainChip!)
            const stream = director.scene.nodes.find(node => node.id === element.dataset.chainChip)
            const item = stream?.kind === "series" && chip ? stream.feed[chip.item] : undefined
            if (!chip || !item) {
              element.style.opacity = "0"
              continue
            }
            showItem(element, item)
            element.style.left = "0"
            element.style.top = "0"
            element.style.translate = `calc(${chip.u * width}px - 50%) calc(${chip.v * height}px + .4rem)`
            element.style.opacity = String(chip.opacity)
          }
        }
        const streamSummary = figure.querySelector<HTMLElement>("[data-chain-stream]")
        const selectStream = (node?: SceneNode) => {
          const title = streamSummary?.querySelector<HTMLElement>("[data-stream-title]")
          const last = streamSummary?.querySelector<HTMLElement>("[data-stream-last]")
          if (!streamSummary || !title || !last) return
          const stream = node?.kind === "series" ? node : director.scene.nodes.find(each => each.id === streamSummary.dataset.defaultStream)
          if (stream?.kind !== "series") return
          streamSummary.dataset.streamInk = stream.powered ? stream.ink : "excluded"
          title.textContent = stream.title
          last.textContent = `Latest ${stream.feed.at(-1)?.text} · ${stream.stance}`
        }
        view = moved => {
          const renderer = island.renderer()
          if (!renderer) return
          const {width, height} = root.getBoundingClientRect()
          if (moved) placeDates(renderer, width)
          placeChips(renderer, width, height)
          if (moved && hovered && !tag.hidden) placeTag(hovered)
        }
        const unmark = () => {
          workbench.querySelector("[data-hovered]")?.removeAttribute("data-hovered")
          workbench.querySelector("[data-hovered-chain]")?.removeAttribute("data-hovered-chain")
        }
        const hideTag = () => {
          if (hovered) {
            selectStream()
            unmark()
            scope.methods.focus!(undefined, undefined)
          }
          hovered = undefined
          tag.hidden = true
          canvas.style.cursor = ""
        }
        // An output lights its whole chain; any other node lights itself.
        const showTag = (node: SceneNode) => {
          if (hovered?.id !== node.id) {
            hideTag()
            selectStream(node)
            scope.methods.focus!(node.kind === "output" ? undefined : node.id, node.kind === "output" ? node.lane : undefined)
          }
          hovered = node
          unmark()
          if (node.kind === "output") tabFor(node.chain)?.setAttribute("data-hovered-chain", "true")
          else if (rowFor(node.id)) rowFor(node.id)!.dataset.hovered = "true"
          else tabFor(node.chain)?.setAttribute("data-hovered-chain", "true")
          if (!island.renderer()) return
          tag.textContent = readout(node, director.scene)
          tag.hidden = false
          placeTag(node)
        }
        const enterRow = (event: Event) => {
          const row = eventRow(event.target)
          const node = row?.dataset.chainId ? outputOf(row.dataset.chainId)
            : director.scene.nodes.find(node => node.id === row?.dataset.nodeId)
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
          return island.renderer()?.nodeAt((event.clientX - rect.left) / rect.width, (event.clientY - rect.top) / rect.height)?.spec
        }
        const stopDrag = () => {
          const id = drag?.id
          drag = undefined
          if (id !== undefined && canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id)
          hideTag()
        }
        this.cancelPress = stopDrag

        island.onReady(() => {
          updatePlayback()
          view(true)
          if (hovered) showTag(hovered)
        })

        const unwatchTheme = watchTheme(theme => {
          island.renderer()?.setInks(inksOf(root), theme === "light")
          island.nudge()
        })
        canvas.addEventListener("pointerdown", event => {
          if (!event.isPrimary || event.button !== 0 || !island.renderer()) return
          const node = nodeAt(event)
          if (node) showTag(node)
          else hideTag()
          director.hold()
          const {yaw, pitch} = director.camera
          drag = {id: event.pointerId, x: event.clientX, y: event.clientY, yaw, pitch, moved: false,
            last: event.timeStamp, yawVelocity: 0, pitchVelocity: 0, nodeId: node?.id, lastHit: event.timeStamp}
          canvas.setPointerCapture(event.pointerId)
        }, {signal})
        canvas.addEventListener("pointermove", event => {
          if (drag) {
            if (event.pointerId !== drag.id) return
            const dx = event.clientX - drag.x
            const dy = event.clientY - drag.y
            if (!drag.moved && Math.hypot(dx, dy) < 5) {
              if (nodeAt(event)?.id === drag.nodeId) drag.lastHit = event.timeStamp
              return
            }
            drag.moved = true
            if (hovered) hideTag()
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
          stopDrag()
          if (ended.moved || Math.hypot(event.clientX - ended.x, event.clientY - ended.y) >= 5) {
            if (ended.moved && event.timeStamp - ended.last < 80) {
              scope.methods.release!(
                yawOf(director.camera.yaw + clamp(ended.yawVelocity * 140, -0.28, 0.28)),
                pitchOf(director.camera.pitch + clamp(ended.pitchVelocity * 140, -0.16, 0.16)),
              )
            }
            return
          }
          // The orbit can carry a small ring off the pointer between down and up.
          // Give that same ring 90ms of grace over empty space. A different ring,
          // a drag, a cancellation or removal can never activate the first one.
          if (!this.connected || !ended.nodeId) return
          const hit = nodeAt(event)
          if (hit ? hit.id !== ended.nodeId : event.timeStamp - ended.lastHit > 90) return
          const node = director.scene.nodes.find(node => node.id === ended.nodeId)
          if (!node) return
          if (node.kind === "output") return tabFor(node.chain)?.click()
          const button = rowFor(node.id)?.querySelector<HTMLButtonElement>(".home-wb__row-btn")
          if (button) button.click()
          else this.pushEvent("toggle_node", {id: node.id})
        }, {signal})
        canvas.addEventListener("pointercancel", stopDrag, {signal})
        canvas.addEventListener("lostpointercapture", event => {
          if (drag?.id === event.pointerId) stopDrag()
        }, {signal})
        canvas.addEventListener("pointerleave", hideTag, {signal})

        let drawn = {scene: root.dataset.scene, selected: root.dataset.selectedChain}
        this.sync = () => {
          const now = {scene: root.dataset.scene, selected: root.dataset.selectedChain}
          if (now.scene === drawn.scene && now.selected === drawn.selected) return view(true)
          const before = director.scene
          const next = sceneOf(root)
          scope.methods.retarget!(next, selectedOf(root))
          const was = new Map(before.nodes.map(node => [node.id, node]))
          // A node the visitor changed flashes; the conclusion flashes when its verdict or a chain's impact moved.
          for (const node of next.nodes) {
            const old = was.get(node.id)
            if (node.kind === "output" || !old || old.kind === "output") continue
            const changed = old.subtracted !== node.subtracted ||
              node.kind === "event" && old.kind === "event" && old.importance !== node.importance
            if (changed) scope.methods.burst!(node.id)
          }
          const conclusion = next.nodes.find(node => node.terminal)
          const moved = conclusion?.title !== was.get(conclusion?.id ?? "")?.title || next.chains.some(chain =>
            chain.impact !== before.chains.find(previous => previous.id === chain.id)?.impact)
          if (conclusion && moved) scope.methods.burst!(conclusion.id)
          drawn = now
          const nextHover = next.nodes.find(node => node.id === hovered?.id)
          if (nextHover) showTag(nextHover)
          else hideTag()
          selectStream(nextHover)
          view(true)
          island.nudge()
        }
        return () => {
          listeners.abort()
          unwatchTheme()
          stopDrag()
          // The still face places the dates and chips itself.
          for (const element of root.querySelectorAll<HTMLElement>("[data-plane-label], [data-chain-chip]")) {
            for (const property of ["left", "top", "translate", "visibility", "opacity"]) element.style.removeProperty(property)
          }
          for (const element of root.querySelectorAll<HTMLElement>("[data-chain-chip]")) {
            const stream = director.scene.nodes.find(node => node.id === element.dataset.chainChip)
            const latest = stream?.kind === "series" ? stream.feed.at(-1) : undefined
            if (latest) showItem(element, latest)
          }
          nudge = () => {}
          view = () => {}
          this.sync = undefined
          this.cancelPress = undefined
        }
      },
    })
    this.island.mount()
  },
  updated(this: FieldHook) { this.sync?.() },
  disconnected(this: FieldHook) {
    this.connected = false
    this.cancelPress?.()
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
