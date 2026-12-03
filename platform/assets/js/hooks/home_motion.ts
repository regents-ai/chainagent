/**
 * Motion the homepage's two Chain pictures share, the journey's stage and the demo:
 * the river that runs through the simple view, the gate that runs a loop only while
 * its picture is on screen, and where things sit inside the picture.
 */
import {animate, createTimeline, cubicBezier, type Timeline} from "animejs"
import {EASE_OUT} from "./motion/shared"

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
type Revertible = {revert(): unknown}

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
// A light's glow breathes as it travels, never quite steady.
const SHIMMER = [0, 0.85, 0.5, 0.95, 0.55, 0.8, 0]

/**
 * The river: in the simple view, soft lights travel slowly along each switched-on
 * series into its cube, each at its own pace. After the first light of a lane
 * arrives, a packet runs along the cube's wire to the orb, a drop falls into the
 * liquid and its surface ripples once. Every lane keeps its own time.
 */
export function river(picture: HTMLElement): Ambient {
  return ambient(() => {
    const orb = picture.querySelector<HTMLElement>(".chain-pic__simple .chain-pic__orb")
    const drip = orb?.querySelector<HTMLElement>(".chain-pic__drip")
    const ripple = orb?.querySelector<HTMLElement>(".chain-pic__ripple")
    const fall = orb && drip ? Math.max(6, drip.offsetTop - orb.clientHeight * 0.1) : 0
    const lanes = lanesOn(picture).filter(lane => lane.querySelector(".chain-pic__drift:not(.chain-pic__drift--ride)"))
    return lanes.flatMap((lane, i) => {
      const track = lane.querySelector<HTMLElement>(".chain-pic__track")!
      const [first, ...more] = lane.querySelectorAll<HTMLElement>(".chain-pic__drift:not(.chain-pic__drift--ride)")
      const packet = picture.querySelector<SVGPathElement>(`.chain-pic__simple .chain-pic__packet[data-packet="${lane.dataset.node}"]`)
      const wired = packet?.getClientRects().length ? packet : null
      const to = cubeAt(track).centre
      const travel = 5600 + 420 * (i % 3)
      const lands = travel + (wired ? 1400 : 600)
      const cycle: Timeline = createTimeline({loop: true, defaults: {ease: "linear"}})
      cycle.add(first!, {x: [0, to], opacity: SHIMMER, duration: travel}, 0)
      if (wired) cycle.add(wired, {strokeDashoffset: [7, -100], opacity: [0, 1, 1, 0], duration: 1400}, travel)
      if (drip) cycle.add(drip, {y: [-fall, 0], opacity: [0, 1, 1, 0], duration: 520, ease: FALL, composition: "none"}, lands)
      if (ripple) cycle.add(ripple, {scale: [0.3, 1.5], opacity: [0, 0.8, 0], duration: 900, ease: EASE_OUT, composition: "none"}, lands + 500)
      cycle.add({duration: 1}, lands + 1400 + 300 * (i % 2))
      cycle.seek(cycle.iterationDuration * (i / lanes.length))
      const others = more.map((light, j) =>
        animate(light, {x: [0, to], opacity: SHIMMER, duration: travel * (1.12 + 0.09 * j), ease: "linear", loop: true})
          .seek(travel * (0.35 + 0.33 * j + 0.07 * (i % 3))))
      return [cycle, ...others]
    })
  })
}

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
