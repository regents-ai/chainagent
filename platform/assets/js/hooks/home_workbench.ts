/**
 * The homepage demo (#home-demo). The chain tabs follow the arrow keys, and an
 * importance slider fills its track up to the visitor's proposed value while the
 * change travels. When the server answers, the picture shows what changed: a view
 * switch plays each cube or card from its counterpart's place, a take sends the
 * Incoming sentence into its new node, a skip slides the next item in, and switches,
 * weights and removals move only what they touch. Figures roll to their new value.
 * While nothing changes, the simple view's river drifts and the detailed view walks
 * one node at a time through to the running Autotake.
 *
 * Every move starts from what the server drew and ends there, with no inline style
 * left behind, and anything still moving is put back before the next patch. A change
 * made from the keyboard, or with less motion asked for, is simply there.
 */
import {animate, createScope, createTimeline, createTimer, spring, splitText, stagger} from "animejs"
import type {AnimationParams, JSAnimation, Scope, TextSplitter, Timeline, Timer} from "animejs"
import {BASE, CLIPPED_CHAR, EASE_OUT, FAST, SLOW, lastInputByPointer, play, still} from "./motion/shared"
import {onScreen, river} from "./home_motion"

type Incoming = {id: string; rect: DOMRect; text: string; font: string; color: string}

type Snapshot = {
  view: string
  chain: string
  nodes: string[]
  sides: Map<string, string>
  weights: Map<string, string>
  boxes: Map<string, DOMRect>
  incoming: Incoming | null
  figures: string[]
  running: string
}

type WorkbenchHook = {
  el: HTMLElement
  listeners?: AbortController
  calm?: MutationObserver
  scope?: Scope
  before?: Snapshot
}

const FIGURES = ".chain-pic__level, .chain-pic__policy-head strong, .chain-pic__chart figcaption strong, .chain-pic__figure dd"
const all = <E extends Element = HTMLElement>(root: ParentNode, selector: string) => [...root.querySelectorAll<E>(selector)]
const visible = (el: Element) => el.getClientRects().length > 0
const centre = (r: DOMRect) => ({x: r.left + r.width / 2, y: r.top + r.height / 2})
const DRAW = {strokeDasharray: ["100 100", "100 100"], strokeDashoffset: [100, 0]}
const RUN = {strokeDashoffset: [7, -100], opacity: [0, 1, 1, 0], ease: "linear"}

// The node's piece in the view on show: its cube in the simple view, its card in the detailed one.
function pieces(picture: HTMLElement) {
  const map = new Map<string, HTMLElement>()
  if (picture.dataset.view === "detailed") {
    for (const card of all(picture, ".chain-pic__card[data-node]")) map.set(card.dataset.node!, card)
  } else {
    for (const button of all(picture, ".chain-pic__simple .chain-pic__cube[data-node]")) {
      map.set(button.dataset.node!, button.querySelector<HTMLElement>(".cube")!)
    }
  }
  return map
}

const layer = (picture: HTMLElement) =>
  picture.querySelector<HTMLElement>(picture.dataset.view === "detailed" ? ".chain-pic__detail" : ".chain-pic__simple")!

// A node's wire and the packet that runs along it, in the view and wire set on show.
const wiresOf = (picture: HTMLElement, id: string) =>
  all<SVGPathElement>(layer(picture), `.chain-pic__wires--in path[data-wire="${id}"]`).filter(visible)
const packetsOf = (picture: HTMLElement, id: string) =>
  all<SVGPathElement>(layer(picture), `.chain-pic__wires--in .chain-pic__packet[data-packet="${id}"]`).filter(visible)
const runningId = (picture: HTMLElement) =>
  layer(picture).querySelector<HTMLElement>("[data-running][data-autotake]")?.dataset.autotake ?? ""

function snapshot(demo: HTMLElement, picture: HTMLElement): Snapshot {
  const item = demo.querySelector<HTMLElement>("#home-incoming .home-incoming__item")
  const text = item?.querySelector<HTMLElement>(".home-incoming__text")
  const style = text && getComputedStyle(text)
  const lanes = all(picture, ".chain-pic__simple .chain-pic__lane")
  return {
    view: picture.dataset.view ?? "",
    chain: demo.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]')?.id ?? "",
    nodes: lanes.map(lane => lane.dataset.node!),
    sides: new Map(lanes.map(lane => [lane.dataset.node!, lane.dataset.side!])),
    weights: new Map(all<HTMLInputElement>(picture, ".chain-pic__card[data-node] .chain-pic__range")
      .map(input => [input.closest<HTMLElement>(".chain-pic__card")!.dataset.node!, input.value])),
    boxes: new Map([...pieces(picture)].map(([id, el]) => [id, el.getBoundingClientRect()])),
    incoming: item && text && style
      ? {id: item.id, rect: text.getBoundingClientRect(), text: text.textContent ?? "", font: style.font, color: style.color}
      : null,
    figures: all(picture, FIGURES).map(el => el.textContent ?? ""),
    running: runningId(picture),
  }
}

// A copy of the Incoming sentence, laid over the page where it stood. With a clip,
// it moves inside that box and is cut off at its edges.
function ghost(incoming: Incoming, clip?: DOMRect) {
  const frame = document.createElement("div")
  const words = document.createElement("p")
  const at = clip ?? incoming.rect
  Object.assign(frame.style, {
    position: "fixed", left: `${at.left}px`, top: `${at.top}px`, width: `${at.width}px`, height: `${at.height}px`,
    margin: "0", pointerEvents: "none", overflow: clip ? "clip" : "visible",
  })
  Object.assign(words.style, {
    margin: "0", marginLeft: `${incoming.rect.left - at.left}px`, width: `${incoming.rect.width}px`,
    font: incoming.font, color: incoming.color,
  })
  words.textContent = incoming.text
  frame.append(words)
  document.body.append(frame)
  return frame
}

export const HomeWorkbench = {
  mounted(this: WorkbenchHook) {
    const demo = this.el
    const picture = demo.querySelector<HTMLElement>("#home-demo-chain")!
    this.listeners = new AbortController()
    const {signal} = this.listeners

    // The input owns the visitor's proposed weight. The thesis and the picture keep
    // showing the LiveView's last calculation until the change comes back.
    demo.addEventListener("input", event => {
      const input = event.target
      if (!(input instanceof HTMLInputElement) || !input.matches(".chain-pic__range")) return
      const output = input.form?.querySelector<HTMLOutputElement>("output")
      if (output) output.value = input.value
      const share = (input.valueAsNumber - Number(input.min)) / (Number(input.max) - Number(input.min))
      input.style.setProperty("--fill", `${100 * share}%`)
    }, {signal})

    demo.addEventListener("keydown", event => {
      if (!(event.target instanceof HTMLButtonElement) || event.target.getAttribute("role") !== "tab") return
      const tabs = Array.from(demo.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
      const index = tabs.indexOf(event.target)
      const next = {
        Home: 0, End: tabs.length - 1,
        ArrowLeft: (index + tabs.length - 1) % tabs.length, ArrowRight: (index + 1) % tabs.length,
      }[event.key]
      if (next === undefined) return
      event.preventDefault()
      tabs[next]!.focus()
      tabs[next]!.click()
    }, {signal})

    // The control pressed last, so a fresh deal can tell itself from a removal.
    let pressed = ""
    demo.addEventListener("click", event => {
      pressed = (event.target as Element).closest<HTMLElement>("[id]")?.id ?? ""
    }, {capture: true, signal})

    const scope = createScope({root: demo, mediaQueries: {reduced: "(prefers-reduced-motion: reduce)"}})
    this.scope = scope.add(() => {
      const calm = still(demo)
      const moving = new Set<JSAnimation>()
      const splits = new Set<TextSplitter>()
      const ghosts = new Set<HTMLElement>()
      let loop: Timeline | null = null
      let gate: ReturnType<typeof onScreen> | null = null
      let quiet: Timer | null = null

      const run = (targets: Element | Element[], params: AnimationParams) => {
        if ([targets].flat().length === 0) return
        const animation = play(targets, params)
        moving.add(animation)
        animation.then(() => moving.delete(animation))
      }
      const fly = (frame: HTMLElement, params: AnimationParams) => {
        ghosts.add(frame)
        animate(frame.firstElementChild!, {...params, onComplete: () => { frame.remove(); ghosts.delete(frame) }})
      }
      const join = (split: TextSplitter) => {
        if (splits.delete(split)) split.revert()
      }
      const stopAmbient = () => {
        quiet?.revert()
        gate?.stop()
        loop?.revert()
        quiet = loop = gate = null
      }

      // Ambient motion starts once the picture has been still for a moment.
      const settle = () => {
        stopAmbient()
        if (calm) return
        quiet = createTimer({
          duration: 1200,
          onComplete: () => scope.execute(() => {
            loop = picture.dataset.view === "detailed" ? walk(picture) : river(picture)
            gate = onScreen(picture, loop)
          }),
        })
      }

      scope.add("settle", settle)

      scope.add("rest", () => {
        stopAmbient()
        for (const animation of moving) animation.revert()
        moving.clear()
        for (const split of [...splits]) join(split)
      })

      scope.add("moment", (before: Snapshot) => {
        const by = pressed
        pressed = ""
        if (calm || !lastInputByPointer()) return
        const now = pieces(picture)
        const ids = [...now.keys()]
        const added = ids.filter(id => !before.nodes.includes(id))
        const removed = before.nodes.filter(id => !ids.includes(id))
        const chain = demo.querySelector<HTMLElement>('[role="tab"][aria-selected="true"]')?.id ?? ""
        const item = demo.querySelector<HTMLElement>("#home-incoming .home-incoming__item")

        if (chain !== before.chain || by === "home-reset" || by === "home-deal") {
          // A new chain, or the demo dealt afresh: its pieces arrive one after another.
          run([...now.values()], {opacity: {from: 0}, y: {from: 8}, duration: SLOW, delay: stagger(30), ease: EASE_OUT})
          if (item) run(item, {opacity: {from: 0}, x: {from: 24}, duration: SLOW, ease: EASE_OUT})
        } else if (picture.dataset.view !== before.view) {
          // Each piece plays from its counterpart's place in the other view, and the
          // scenery around them fades in.
          const view = layer(picture)
          const own = view.dataset.layer === "detailed" ? ".chain-pic__cards" : ".chain-pic__lanes"
          run(all(view, `:scope > :not(.chain-pic__chain), .chain-pic__chain > :not(${own}), .chain-pic__name, .chain-pic__line, .chain-pic__drop`),
            {opacity: {from: 0}, duration: SLOW, ease: EASE_OUT})
          ids.forEach((id, i) => {
            const from = before.boxes.get(id)
            const el = now.get(id)!
            if (!from) return
            const to = el.getBoundingClientRect()
            run(el, {
              x: {from: centre(from).x - centre(to).x}, y: {from: centre(from).y - centre(to).y},
              scale: {from: Math.min(3, Math.max(0.15, from.width / to.width))}, opacity: {from: 0},
              duration: SLOW, delay: i * 30, ease: EASE_OUT,
            })
          })
        } else {
          const taken = added.length === 1 ? added[0]! : null
          if (taken) {
            // A take: the sentence travels to its new node, which settles in; its wire
            // draws and a packet runs on to the thesis.
            const el = now.get(taken)!
            const to = el.getBoundingClientRect()
            if (before.incoming) {
              const from = before.incoming.rect
              fly(ghost(before.incoming), {
                x: centre(to).x - centre(from).x, y: centre(to).y - centre(from).y,
                scale: Math.max(0.15, to.width / from.width), opacity: [1, 0], duration: 460, ease: EASE_OUT,
              })
            }
            run(el, {scale: {from: 0.4}, opacity: {from: 0}, delay: 300, ease: spring({bounce: 0.35, duration: 520})})
            run(wiresOf(picture, taken), {...DRAW, duration: SLOW, delay: 420, ease: EASE_OUT})
            run(packetsOf(picture, taken), {...RUN, duration: 520, delay: 640})
          }
          if (item && before.incoming && item.id !== before.incoming.id) {
            // The next item slides in; a skipped one slides away first, inside the card.
            if (!taken) {
              const area = demo.querySelector<HTMLElement>("#home-incoming")!.getBoundingClientRect()
              const words = before.incoming.rect
              fly(ghost(before.incoming, new DOMRect(area.left, words.top, area.width, words.height)),
                {x: -32, opacity: [1, 0], duration: BASE, ease: EASE_OUT})
            }
            run(item, {opacity: {from: 0}, x: {from: 24}, duration: SLOW, delay: taken ? 0 : FAST / 2, ease: EASE_OUT})
          }
          if (removed.length) {
            // Neighbours close the gap a removed node leaves.
            for (const [id, el] of now) {
              const from = before.boxes.get(id)
              const to = el.getBoundingClientRect()
              if (!from || (Math.abs(from.left - to.left) < 0.5 && Math.abs(from.top - to.top) < 0.5)) continue
              run(el, {x: {from: from.left - to.left}, y: {from: from.top - to.top}, duration: SLOW, ease: EASE_OUT})
            }
          }
          for (const id of ids) {
            const was = before.sides.get(id)
            const side = picture.querySelector<HTMLElement>(`.chain-pic__simple .chain-pic__lane[data-node="${id}"]`)?.dataset.side
            if (!was || !side || (was === "off") === (side === "off")) continue
            // A switch: the light springs on or off, and the wire lights or dims.
            const el = now.get(id)!
            if (side === "off") {
              run(el, {scale: {from: 1.12}, ease: spring({bounce: 0.2, duration: 380})})
              run(wiresOf(picture, id), {opacity: {from: 0}, duration: SLOW, ease: EASE_OUT})
            } else {
              run(el, {scale: {from: 0.8}, ease: spring({bounce: 0.45, duration: 480})})
              const glow = el.querySelector(".cube__glow")
              if (glow) run(glow, {opacity: [0, 1, 0], duration: 520})
              run(wiresOf(picture, id), {...DRAW, duration: SLOW, ease: EASE_OUT})
              run(packetsOf(picture, id), {...RUN, duration: 520, delay: 160})
            }
          }
          for (const [id, weight] of before.weights) {
            const input = picture.querySelector<HTMLInputElement>(`.chain-pic__card[data-node="${id}"] .chain-pic__range`)
            if (input && input.value !== weight) run(packetsOf(picture, id), {...RUN, duration: 520})
          }
        }

        // The Autotake the thesis now runs comes up through the old one.
        if (runningId(picture) !== before.running) {
          run(all(layer(picture), "[data-running][data-autotake]"), {opacity: {from: 0.3}, duration: SLOW * 1.5, ease: EASE_OUT})
        }

        // Figures roll to their new value, the digits that changed only.
        const figures = all(picture, FIGURES)
        if (figures.length !== before.figures.length) return
        figures.forEach((figure, index) => {
          const was = (before.figures[index] ?? "").replace(/\s/g, "")
          const text = (figure.textContent ?? "").replace(/\s/g, "")
          if (was === text || !visible(figure)) return
          const split = splitText(figure, {words: false, chars: CLIPPED_CHAR})
          const digits = split.chars.filter((_char, i) => was.at(i - text.length) !== text[i])
          const up = Number(text.replace(/[^\d.]/g, "")) > Number(was.replace(/[^\d.]/g, ""))
          splits.add(split)
          const roll = animate(digits, {
            y: [up ? "100%" : "-100%", "0%"], duration: SLOW, ease: EASE_OUT, delay: stagger(45, {from: "last"}),
            onComplete: () => join(split),
          })
          moving.add(roll)
        })
      })

      settle()

      return () => {
        stopAmbient()
        for (const frame of ghosts) frame.remove()
        ghosts.clear()
        for (const split of [...splits]) join(split)
      }
    })

    // The page's own less-motion switch counts as much as the system setting.
    this.calm = new MutationObserver(() => scope.refresh())
    this.calm.observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ["data-motion"]})
  },

  beforeUpdate(this: WorkbenchHook) {
    this.scope?.methods.rest?.()
    const picture = this.el.querySelector<HTMLElement>("#home-demo-chain")
    if (picture) this.before = snapshot(this.el, picture)
  },

  updated(this: WorkbenchHook) {
    const before = this.before
    this.before = undefined
    if (before) this.scope?.methods.moment?.(before)
    this.scope?.methods.settle?.()
  },

  destroyed(this: WorkbenchHook) {
    this.listeners?.abort()
    this.calm?.disconnect()
    this.scope?.revert()
  },
}

/**
 * The detailed view's walk: every 1.6 s the next switched-on node's card takes the
 * accent edge, a packet runs along its wire, its thesis row lights, a packet runs on
 * to the running Autotake and the newest bar of the chart pulses. One loop, paused.
 */
function walk(picture: HTMLElement): Timeline {
  const loop = createTimeline({loop: true, autoplay: false, defaults: {ease: "linear"}})
  const detail = picture.querySelector<HTMLElement>(".chain-pic__detail")!
  const running = runningId(picture)
  const take = all<SVGPathElement>(detail, `.chain-pic__takes .chain-pic__packet[data-packet="${running}"]`).filter(visible)
  const bar = detail.querySelector<HTMLElement>(".chain-pic__bars li:last-child")
  all(detail, ".chain-pic__card[data-node]:not([data-side='off'])").forEach((card, i) => {
    const at = i * 1600
    const id = card.dataset.node!
    const lit = card.querySelector(":scope > .chain-pic__lit")
    if (lit && !card.dataset.latest) loop.add(lit, {opacity: [0, 1, 1, 0], duration: 1500}, at)
    const packet = packetsOf(picture, id)
    if (packet.length) loop.add(packet, {...RUN, duration: 700}, at + 100)
    const row = detail.querySelector<HTMLElement>(`.chain-pic__rows li[data-node="${id}"]`)
    const rowLit = row?.querySelector(":scope > .chain-pic__lit")
    if (row && rowLit && !row.dataset.latest) loop.add(rowLit, {opacity: [0, 1, 0], duration: 800}, at + 700)
    if (take.length) loop.add(take, {...RUN, duration: 500}, at + 900)
    if (bar) loop.add(bar, {scaleY: [1, 1.18, 1], duration: 400, ease: EASE_OUT}, at + 1300)
  })
  return loop
}
