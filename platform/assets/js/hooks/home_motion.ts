/**
 * Motion the homepage's two Chain pictures share, the journey's stage and the demo:
 * the streams that flow through the simple view, the one light that runs along a wire
 * and round what it reaches, the gate that runs a loop only while its picture is on
 * screen, and where things sit inside the picture.
 */
import {animate, createTimeline, cubicBezier, type AnimationParams, type Timeline} from "animejs"
import {EASE_IN_OUT, EASE_OUT} from "./motion/shared"

// Where a lane's cube sits along its track, in the picture's own pixels: its centre,
// from the track's start. Cubes stand at their day, from the first day to today.
export function cubeAt(track: HTMLElement) {
  const cube = track.querySelector<HTMLElement>(".chain-pic__cube")
  const box = cube?.offsetWidth ?? 0
  const x = Number(track.style.getPropertyValue("--x")) || 0
  return {x, centre: x * (track.offsetWidth - box) + box / 2, box}
}

// The lanes of a picture's simple view that are switched on, in order.
export const lanesOn = (picture: HTMLElement) =>
  [...picture.querySelectorAll<HTMLElement>(".chain-pic__simple .chain-pic__lane:not([data-side='off'])")]

// A loop that is built each time it plays and reverted when it rests, newest first
// since its animations may share an element, so nothing it moved is left part-way.
export type Ambient = {play(): void; rest(): void}
export type Revertible = {revert(): unknown}

export const ambient = (build: () => Revertible[]): Ambient => {
  let running: Revertible[] = []
  return {
    play() {
      if (!running.length) running = build()
    },
    rest() {
      for (const animation of running.reverse()) animation.revert()
      running = []
    },
  }
}

// A drop speeds up as it falls.
const FALL = cubicBezier(0.5, 0, 0.9, 0.5)
// The length of one loop of the streams.
const FLOW = 20_000

// The light's parts on one wire under `root`, where they are drawn: the trace it leaves
// and the comet's wake, tail and head.
export const cometOf = (root: ParentNode | null, id: string) =>
  [...(root?.querySelectorAll<SVGPathElement>(`[data-comet="${id}"]`) ?? [])].filter(part => part.getClientRects().length > 0)

// How far each part of the comet runs ahead of the wake, in hundredths of its wire, and
// the comet's whole length, so it starts off the wire.
const lead = (part: Element) =>
  part.matches(".chain-pic__comet--head") ? 24 : part.matches(".chain-pic__comet--tail") ? 12 : 0
const COMET = 28

type Add = (targets: Element, params: AnimationParams, at: number) => unknown

/**
 * Sends the light along a wire, starting at `at`: the comet's parts run the whole
 * path together, the head leading, and the trace fills the wire behind the head, then
 * fades over `fade` once the comet has passed. Returns when the head reaches the end.
 */
export function sendComet(add: Add, parts: SVGPathElement[], at: number, duration: number, fade = 600) {
  for (const part of parts) {
    if (part.classList.contains("chain-pic__trace")) {
      add(part, {
        strokeDashoffset: {from: 203, to: 75, duration, ease: "linear"},
        opacity: [
          {from: 0, to: 0.55, duration: duration * 0.2, ease: "linear"},
          {to: 0.55, duration: duration * 0.8},
          {to: 0, duration: fade, ease: EASE_OUT},
        ],
      }, at)
    } else {
      const ahead = lead(part)
      add(part, {strokeDashoffset: [COMET - ahead, -100 - ahead], opacity: [0, 1, 1, 1, 0], duration, ease: "linear"}, at)
    }
  }
  return arrival(at, duration)
}

// When a comet sent at `at` for `duration` reaches its wire's end with its head.
export const arrival = (at: number, duration: number) => at + (duration * 100) / (COMET + 100)

const SVG = "http://www.w3.org/2000/svg"

/**
 * An outline laid over `target` for the light to run round once, its rounded box or,
 * round the orb, a circle. Hidden until it runs; the caller removes it with
 * `shape.parentElement.remove()`.
 */
export function runner(target: Element, round = false) {
  const svg = document.createElementNS(SVG, "svg")
  svg.setAttribute("class", round ? "chain-pic__run chain-pic__run--round" : "chain-pic__run")
  svg.setAttribute("aria-hidden", "true")
  const shape = document.createElementNS(SVG, round ? "circle" : "rect")
  shape.setAttribute("pathLength", "100")
  svg.append(shape)
  target.append(svg)
  return shape
}

// The run itself: a short hot dash once round the outline.
export const RUN = {strokeDashoffset: [12, -100], opacity: [0, 1, 1, 0], ease: EASE_IN_OUT}

/**
 * The river: in the simple view, the spectrum flows through each switched-on lane's
 * stream into its cube, each lane at its own phase and pace. Once a loop per lane the
 * light leaves its cube: a comet runs the cube's wire to the orb, the drop it becomes
 * falls into the liquid, the surface ripples and the orb's arc flashes. One loop.
 */
export function river(picture: HTMLElement): Timeline {
  const loop = createTimeline({loop: true, defaults: {ease: "linear"}})
  const add: Add = (target, params, at) => loop.add(target, params, at)
  const simple = picture.querySelector<HTMLElement>(".chain-pic__simple")
  const orb = simple?.querySelector<HTMLElement>(".chain-pic__orb")
  const drip = orb?.querySelector<HTMLElement>(".chain-pic__drip")
  const ripple = orb?.querySelector<HTMLElement>(".chain-pic__ripple")
  const flash = simple?.querySelector<SVGElement>(".chain-pic__arc--flash")
  const fall = orb && drip ? Math.max(6, drip.offsetTop - orb.clientHeight * 0.1) : 0
  const lanes = lanesOn(picture)
  const every = (FLOW - 3200) / Math.max(lanes.length, 1)

  lanes.forEach((lane, i) => {
    // A strip moves a whole number of pulses each loop, so the loop has no seam.
    const flow = lane.querySelector<HTMLElement>(".chain-pic__flow")
    const pulses = 4 + (i % 2)
    const phase = (i * 3.7) % 10
    if (flow) add(flow, {x: [`-${10 * pulses + phase}%`, `-${phase}%`], duration: FLOW}, 0)

    const at = 600 + every * i
    const comet = cometOf(simple?.querySelector(".chain-pic__chain") ?? null, lane.dataset.node!)
    const lands = comet.length ? sendComet(add, comet, at, 1400) : at
    if (drip) add(drip, {y: [-fall, 0], opacity: [0, 1, 1, 0], duration: 520, ease: FALL}, lands)
    if (ripple) add(ripple, {scale: [0.3, 1.5], opacity: [0, 0.8, 0], duration: 900, ease: EASE_OUT}, lands + 500)
    if (flash) add(flash, {opacity: [0, 0.9, 0], duration: 900, ease: EASE_OUT}, lands + 500)
  })
  loop.add({duration: 1}, FLOW - 1)
  return loop
}

// The arrivals along the top of the demo's Incoming card: the same flow, in one row.
export const arrive = (strip: HTMLElement) =>
  animate(strip, {x: ["-50%", "0%"], duration: FLOW, ease: "linear", loop: true})

/**
 * Plays a loop only while `el` is on screen and nothing holds it, and rests it
 * otherwise, so nothing it moved is left part-way. The engine itself pauses every
 * animation while the tab is hidden.
 */
export function onScreen(el: Element, loop: Ambient) {
  let seen = false
  let held = false
  const sync = () => (seen && !held ? loop.play() : loop.rest())
  const watch = new IntersectionObserver(([entry]) => {
    seen = entry?.isIntersecting ?? false
    sync()
  })
  watch.observe(el)
  return {
    hold(on: boolean) {
      if (on === held) return
      held = on
      sync()
    },
    stop() {
      watch.disconnect()
      loop.rest()
    },
  }
}

/**
 * A figure made ready to count up: each digit becomes a column of 0 to 9 in a slot
 * one digit high, which moves by transform alone. The slot keeps its digit, hidden,
 * so it stands on the figure's baseline at the digit's width. `restore` puts the
 * figure back.
 */
export function odometer(el: HTMLElement) {
  const original = el.innerHTML
  const columns: {column: HTMLElement; digit: number}[] = []
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
  const texts: Text[] = []
  while (walker.nextNode()) texts.push(walker.currentNode as Text)

  for (const text of texts) {
    const parts = document.createDocumentFragment()
    for (const char of text.data) {
      if (!/\d/.test(char)) {
        parts.append(char)
        continue
      }
      const slot = Object.assign(document.createElement("span"), {className: "chain-pic__odo"})
      const hold = Object.assign(document.createElement("span"), {className: "chain-pic__odo-hold", textContent: char})
      const column = Object.assign(document.createElement("span"), {className: "chain-pic__odo-roll"})
      for (let digit = 0; digit < 10; digit++) column.append(Object.assign(document.createElement("span"), {textContent: String(digit)}))
      slot.append(hold, column)
      parts.append(slot)
      columns.push({column, digit: Number(char)})
    }
    text.replaceWith(parts)
  }

  return {columns, restore: () => { el.innerHTML = original }}
}
