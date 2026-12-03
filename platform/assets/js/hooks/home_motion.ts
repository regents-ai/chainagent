/**
 * Motion the homepage's two Chain pictures share, the journey's stage and the demo:
 * the river that drifts through the simple view, the gate that runs a loop only
 * while its picture is on screen, and where things sit inside the picture.
 */
import {createTimeline, type Timeline} from "animejs"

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

/**
 * The river: in the simple view, a droplet drifts slowly along each switched-on
 * series into its cube, and a short bright packet then runs along the cube's wire
 * into the orb. One loop, built paused.
 */
export function river(picture: HTMLElement): Timeline {
  const loop = createTimeline({loop: true, autoplay: false, defaults: {ease: "linear"}})
  lanesOn(picture).forEach((lane, i) => {
    const track = lane.querySelector<HTMLElement>(".chain-pic__track")
    const drift = lane.querySelector<HTMLElement>(".chain-pic__drift:not(.chain-pic__drift--ride)")
    const packet = picture.querySelector(`.chain-pic__simple .chain-pic__packet[data-packet="${lane.dataset.node}"]`)
    const start = i * 900
    let arrives = start
    if (track && drift) {
      loop.add(drift, {x: [0, cubeAt(track).centre], opacity: [0, 0.9, 0.9, 0], duration: 3600}, start)
      arrives += 3600
    }
    if (packet) loop.add(packet, {strokeDashoffset: [7, -100], opacity: [0, 1, 1, 0], duration: 1400}, arrives)
  })
  return loop
}

/**
 * Plays a loop only while `el` is on screen and nothing holds it, and puts it back
 * at its start otherwise, so nothing it moved is left part-way. The engine itself
 * pauses every animation while the tab is hidden.
 */
export function onScreen(el: Element, loop: Timeline) {
  let seen = false
  let held = false
  const sync = () => {
    if (seen && !held) loop.play()
    else loop.pause().seek(0)
  }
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
    stop: () => watch.disconnect(),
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
