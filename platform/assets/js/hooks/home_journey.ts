/**
 * The homepage journey (#home-journey): five chapters beside one sticky stage that
 * holds a Chain picture. One timeline, scrubbed by the scroll, tells the story on
 * the stage, with a label per chapter: the Chain takes in its readings, its cubes
 * open into cards, the cards report to the thesis, the thesis picks an Autotake, and
 * the camera pulls back to the whole picture. At the top of the scroll the picture
 * is exactly as the page drew it.
 *
 * Light flows in, and what it reaches lights up: comets run the wires as they draw,
 * each card lights as it lands and settles back to the newest alone, and the thesis
 * and the running Autotake light when the light reaches them, each with the light
 * running once round its border.
 *
 * Every box is measured when the hook mounts and again when the stage changes size,
 * never while scrolling. Only transform, opacity and the stroke dash move.
 * With less motion asked for, nothing moves: the hook only names the chapter in view
 * on the section, and the stylesheet shows each chapter's picture.
 */
import {createScope, createTimeline, onScroll, splitText, stagger, type AnimationParams, type Scope, type Timeline} from "animejs"
import {EASE_IN_OUT, EASE_OUT, still} from "./motion/shared"
import {RUN, ambient, arrival, cometOf, cubeAt, odometer, onScreen, river, runner, sendComet} from "./home_motion"

// The timeline's length; each chapter takes the share of the scroll its words do.
const T = 10_000

type Box = {x: number; y: number; w: number; h: number}
type Pose = {x: number; y: number; scale: number}
type JourneyHook = {el: HTMLElement; scope?: Scope; resized?: ResizeObserver; calm?: MutationObserver; due?: number}

const REST: Pose = {x: 0, y: 0, scale: 1}
const all = <E extends Element = HTMLElement>(root: ParentNode, selector: string) => [...root.querySelectorAll<E>(selector)]
const shown = (el: Element) => getComputedStyle(el).display !== "none"
const px = (value: string) => Number.parseFloat(value) || 0
const opacityOf = (el: Element) => Number(getComputedStyle(el).opacity)

export const HomeJourney = {
  mounted(this: JourneyHook) {
    const root = this.el
    const stage = root.querySelector<HTMLElement>(".home-journey__stage")!
    const scope = createScope({root, mediaQueries: {reduced: "(prefers-reduced-motion: reduce)", narrow: "(max-width: 40rem)"}})

    this.scope = scope.add(() => {
      const follow = chapters(root)
      if (still(root)) return follow
      const stop = journey(root, stage)
      return () => {
        stop()
        follow()
      }
    })

    // A new stage size moves every box, so the story is measured and built again: in the
    // next frame, since built inside the observer's own pass its scroll watcher would start
    // observing mid-pass, which the browser reports as a page error.
    let size = `${stage.clientWidth}x${stage.clientHeight}`
    this.resized = new ResizeObserver(() => {
      const next = `${stage.clientWidth}x${stage.clientHeight}`
      if (next === size) return
      size = next
      cancelAnimationFrame(this.due ?? 0)
      this.due = requestAnimationFrame(() => scope.refresh())
    })
    this.resized.observe(stage)

    // A page's own Less motion switch stops the story as the system setting does.
    this.calm = new MutationObserver(() => scope.refresh())
    this.calm.observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ["data-motion"]})
  },

  destroyed(this: JourneyHook) {
    cancelAnimationFrame(this.due ?? 0)
    this.resized?.disconnect()
    this.calm?.disconnect()
    this.scope?.revert()
  },
}

// The section names the chapter whose words stand at the top, for the stylesheet.
function chapters(root: HTMLElement) {
  const copy = root.querySelector<HTMLElement>(".home-journey__copy")!
  const line = px(getComputedStyle(copy).top)
  const watch = new IntersectionObserver(entries => {
    for (const entry of entries) {
      const chapter = (entry.target as HTMLElement).dataset.chapter
      if (entry.isIntersecting && chapter) root.dataset.chapter = chapter
    }
  }, {rootMargin: `${-line}px 0px ${-(innerHeight - line - 1)}px 0px`})
  for (const chapter of all(root, ".home-journey__chapter")) watch.observe(chapter)
  return () => watch.disconnect()
}

function journey(root: HTMLElement, stage: HTMLElement) {
  root.dataset.scrub = ""
  const camera = stage.querySelector<HTMLElement>(".home-journey__camera")!
  const picture = camera.querySelector<HTMLElement>(".chain-pic")!
  const simple = picture.querySelector<HTMLElement>(".chain-pic__simple")!
  const detail = picture.querySelector<HTMLElement>(".chain-pic__detail")!
  const narrow = matchMedia("(max-width: 40rem)").matches

  // Boxes, in the camera's pixels while it stands still.
  const view = camera.getBoundingClientRect()
  const fit = picture.getBoundingClientRect().width / picture.offsetWidth
  const box = (...els: Element[]): Box => {
    const rects = els.map(el => el.getBoundingClientRect())
    const x = Math.min(...rects.map(r => r.left))
    const y = Math.min(...rects.map(r => r.top))
    const w = Math.max(...rects.map(r => r.right)) - x
    const h = Math.max(...rects.map(r => r.bottom)) - y
    return {x: x - view.left, y: y - view.top, w, h}
  }
  const centre = (b: Box) => ({x: b.x + b.w / 2, y: b.y + b.h / 2})

  // Where each chapter starts: the moment its words reach the top of the stage.
  const top = px(getComputedStyle(stage).top)
  const pad = px(getComputedStyle(root).paddingTop)
  const copyTop = px(getComputedStyle(root.querySelector(".home-journey__copy")!).top)
  const distance = Math.max(1, root.offsetHeight - pad - stage.offsetHeight)
  const rootTop = root.getBoundingClientRect().top
  const starts = all(root, ".home-journey__chapter").map(chapter => {
    const share = (top - pad + chapter.getBoundingClientRect().top - rootTop - copyTop) / distance
    return Math.min(1, Math.max(0, share)) * T
  })
  const at = [...starts, T]
  const span = (k: number) => at[k + 1]! - at[k]!
  const [c1, c2, c3, c4, c5] = [0, 1, 2, 3, 4].map(k => at[k]!) as [number, number, number, number, number]
  const [l1, l2, l3, l4, l5] = [0, 1, 2, 3, 4].map(span) as [number, number, number, number, number]

  const gate = onScreen(stage, ambient(() => [river(picture)]))

  const tl: Timeline = createTimeline({
    defaults: {ease: "linear"},
    autoplay: onScroll({
      target: root,
      enter: {container: top - pad, target: "top"},
      leave: {container: top + stage.offsetHeight, target: "bottom"},
      sync: 0.5,
    }),
    // The river runs only while the story rests at its start.
    onUpdate: self => gate.hold(self.progress > 0.002),
  })
  ;[c1, c2, c3, c4, c5].forEach((time, i) => tl.label(`chapter-${i + 1}`, time))
  const add = (target: Element, params: AnimationParams, at: number) => tl.add(target, params, at)
  // The outlines the light runs round, laid over their things while the story is built.
  const outlines: Element[] = []
  const outline = (target: Element, round = false) => {
    const shape = runner(target, round)
    outlines.push(shape.parentElement!)
    return shape
  }

  // The camera: poses from the boxes in focus, held while something happens in them.
  // On a phone it zooms until the focused words read at 11px or more and pans across
  // what does not fit; a desktop moves the same way, more gently.
  const whole = box(picture)
  const lens = (b: Box, words: Element, most = 3) => {
    const read = 11 / (px(getComputedStyle(words).fontSize) * fit)
    const fits = Math.min(view.width / b.w, view.height / b.h) * 0.92
    return narrow ? Math.max(read, Math.min(fits, most)) : Math.min(Math.max(fits, 1), Math.max(1.3, read))
  }
  // One axis: the chapter's box centred when it fits, else the part in focus centred
  // when that fits, else the part held at the start or the end margin. The picture
  // always covers the window.
  const along = (scale: number, start: number, size: number, partStart: number, partSize: number,
    room: number, from: number, length: number, end: number) => {
    const keep = (t: number) =>
      scale * length >= room
        ? Math.min(-scale * from, Math.max(room - scale * (from + length), t))
        : (room - scale * length) / 2 - scale * from
    if (scale * size <= room) return keep(room / 2 - scale * (start + size / 2))
    if (scale * partSize <= room * 0.92) return keep(room / 2 - scale * (partStart + partSize / 2))
    const margin = room * 0.04
    return keep(end ? room - margin - scale * (partStart + partSize) : margin - scale * partStart)
  }
  const look = (scale: number, b: Box, part: Box, ax = 0, ay = ax): Pose => ({
    scale,
    x: along(scale, b.x, b.w, part.x, part.w, view.width, whole.x, whole.w, ax),
    y: along(scale, b.y, b.h, part.y, part.h, view.height, whole.y, whole.h, ay),
  })

  const lanes = all(simple, ".chain-pic__lane")
  const cards = all(detail, ".chain-pic__card")
  const policy = detail.querySelector<HTMLElement>(".chain-pic__policy")!
  const takes = detail.querySelector<HTMLElement>(":scope > .chain-pic__takes")!
  const lead = (k: number) => at[k]! - span(k - 1) * 0.06
  const end = (k: number) => at[k + 1]! - span(k) * 0.06

  // 1. The lanes, panning with the cursor. 2. The figures while they count, then down
  // the cards. 3. The thesis' head and rows while the rows light, then its headline.
  // 4. The running Autotake while it types, then the bars. 5. The whole picture.
  const chainBox = box(simple.querySelector(".chain-pic__chain")!)
  const s1 = lens(chainBox, simple.querySelector(".chain-pic__title")!)
  const figureBox = box(...all(detail, ".chain-pic__figure"))
  const cardBox = box(detail.querySelector(".chain-pic__cards")!)
  const gridBox = box(...all(detail, ".chain-pic__figure"), detail.querySelector(".chain-pic__cards")!)
  const s2 = lens(gridBox, detail.querySelector(".chain-pic__body > .chain-pic__title") ?? detail)
  const policyBox = box(policy)
  const listBox = box(...all(policy, ".chain-pic__policy-head, .chain-pic__rows li"))
  const closing = all(policy, ".chain-pic__headline, .chain-pic__policy-foot")
  const closeBox = box(...closing)
  const s3 = lens(listBox, policy.querySelector(".chain-pic__rows li") ?? policy)
  const s3end = lens(closeBox, closing[0] ?? policy, 4)
  const takesBox = box(takes)
  const name = takes.querySelector(".chain-pic__take-name") ?? takes
  const cardsBox = box(...all(takes, ":scope > .chain-pic__wires--out, .chain-pic__take-card").filter(shown))
  const barsBox = box(...all(takes, ".chain-pic__bars li"))
  const keys: [number, Pose][] = [
    [c1, REST],
    [c1 + l1 * 0.22, look(s1, chainBox, chainBox, 0)],
    [end(0), look(s1, chainBox, chainBox, 1)],
    [lead(1) + l2 * 0.22, look(s2, gridBox, figureBox, 0, 0)],
    [c2 + l2 * 0.5, look(s2, gridBox, figureBox, 1, 0)],
    [end(1), look(s2, gridBox, cardBox, 1, 1)],
    [lead(2) + l3 * 0.22, look(s3, policyBox, listBox, 0)],
    [c3 + l3 * 0.3, look(s3, policyBox, listBox, 0)],
    [c3 + l3 * 0.64, look(s3, policyBox, listBox, 0, 1)],
    [c3 + l3 * 0.8, look(s3end, policyBox, closeBox, 0, 1)],
    [end(2), look(s3end, policyBox, closeBox, 0, 1)],
    [lead(3) + l4 * 0.22, look(lens(cardsBox, name), takesBox, cardsBox, 0)],
    [c4 + l4 * 0.58, look(lens(cardsBox, name), takesBox, cardsBox, 0)],
    [c4 + l4 * 0.66, look(lens(barsBox, name), takesBox, barsBox, 0, 1)],
    [c5 - l4 * 0.06, look(lens(barsBox, name), takesBox, barsBox, 0, 1)],
    [c5 - l4 * 0.06 + l5 * 0.4, REST],
  ]
  keys.reduce(([time, from], [next, to]) => {
    if (from.x !== to.x || from.y !== to.y || from.scale !== to.scale) {
      tl.add(camera, {x: [from.x, to.x], y: [from.y, to.y], scale: [from.scale, to.scale], duration: Math.max(1, next - time), ease: EASE_IN_OUT}, time)
    }
    return [next, to]
  })

  // 1. Chain. The wires and streams let go and the orb's arc empties; a cursor sweeps
  // the days from the first to today, and as it passes each cube pings, the droplet it
  // carries runs in, its stream fills, its wire draws and a comet runs it into the
  // orb, whose arc grows back to the conviction as the comets land.
  const wires = all<SVGPathElement>(simple, ".chain-pic__chain > .chain-pic__wires--in path[data-wire]")
  const solid = wires.filter(wire => wire.dataset.side !== "off")
  const dashed = wires.filter(wire => wire.dataset.side === "off")
  tl.add(solid, {strokeDasharray: ["100 100", "100 100"], strokeDashoffset: [0, 100], duration: l1 * 0.08}, c1)
  tl.add(dashed, {opacity: [1, 0], duration: l1 * 0.08}, c1)
  tl.add(all(simple, ".chain-pic__stream"), {opacity: [1, 0], duration: l1 * 0.08}, c1)
  const arc = simple.querySelector<SVGElement>(".chain-pic__arc:not(.chain-pic__arc--flash)")
  const level = arc?.getAttribute("stroke-dasharray") ?? "0 100"
  if (arc) tl.add(arc, {strokeDasharray: [level, "0 100"], duration: l1 * 0.08}, c1)
  const landings: number[] = []

  const cursor = simple.querySelector<HTMLElement>(".chain-pic__cursor")!
  const firstTrack = simple.querySelector<HTMLElement>(".chain-pic__track")!
  const cubeBox = cubeAt(firstTrack).box
  const sweep = firstTrack.offsetWidth - cubeBox
  const sweepFrom = c1 + l1 * 0.12
  const sweepFor = l1 * 0.62
  const passes = (x: number) => sweepFrom + x * sweepFor
  tl.add(cursor, {opacity: [0, 1], duration: l1 * 0.04}, sweepFrom - l1 * 0.04)
  tl.add(cursor, {x: [0, sweep], duration: sweepFor}, sweepFrom)
  tl.add(cursor, {opacity: [1, 0], duration: l1 * 0.05}, sweepFrom + sweepFor)

  for (const lane of lanes) {
    const track = lane.querySelector<HTMLElement>(".chain-pic__track")!
    const cube = cubeAt(track)
    const on = lane.dataset.side !== "off"
    const reached = passes(cube.x)
    for (const drop of all(track, ".chain-pic__drop")) {
      const x = Number(drop.style.getPropertyValue("--x")) || 0
      tl.add(drop, {scale: [1, 1.9, 1], duration: l1 * 0.06, ease: EASE_OUT}, passes(x) - l1 * 0.01)
    }
    if (!on) continue
    const ride = track.querySelector<HTMLElement>(".chain-pic__ride")
    if (ride) {
      tl.add(ride, {opacity: [0, 1], duration: l1 * 0.03}, sweepFrom - l1 * 0.02)
      tl.add(ride, {x: [cubeBox / 2, cube.centre], duration: reached - sweepFrom}, sweepFrom)
      tl.add(ride, {opacity: [1, 0], scale: [1, 0.4], duration: l1 * 0.03}, reached)
    }
    tl.add(track.querySelector(".cube")!, {scale: [1, 1.24, 1], duration: l1 * 0.09, ease: EASE_OUT}, reached)
    const glow = track.querySelector(".cube__glow")!
    const glowRest = opacityOf(glow)
    tl.add(glow, {opacity: [glowRest, 1, glowRest], duration: l1 * 0.12}, reached)
    const stream = track.querySelector(".chain-pic__stream")
    if (stream) tl.add(stream, {opacity: [0, 1], duration: l1 * 0.08}, reached - l1 * 0.04)
    const wire = solid.find(path => path.dataset.wire === lane.dataset.node)
    if (wire) tl.add(wire, {strokeDashoffset: [100, 0], duration: l1 * 0.12, ease: EASE_OUT}, reached + l1 * 0.02)
    const comet = cometOf(simple.querySelector(".chain-pic__chain"), lane.dataset.node!)
    const lands = sendComet(add, comet, reached + l1 * 0.04, l1 * 0.1, l1 * 0.06)
    if (comet.length) landings.push(lands)
  }
  tl.add(dashed, {opacity: [0, 1], duration: l1 * 0.06}, sweepFrom + sweepFor)
  const firstLanding = landings.length ? Math.min(...landings) : sweepFrom + sweepFor
  const lastLanding = landings.length ? Math.max(...landings) : firstLanding + l1 * 0.08
  if (arc) tl.add(arc, {strokeDasharray: ["0 100", level], duration: lastLanding - firstLanding}, firstLanding)
  const flash = simple.querySelector(".chain-pic__arc--flash")
  if (flash) tl.add(flash, {opacity: [0, 0.9, 0], duration: l1 * 0.08}, lastLanding)
  tl.add(outline(simple.querySelector(":scope > .chain-pic__thesis")!, true), {...RUN, duration: l1 * 0.1}, lastLanding)
  tl.add(simple.querySelector(".chain-pic__orb")!, {scale: [1, 1.06, 1], duration: l1 * 0.1, ease: EASE_OUT}, sweepFrom + sweepFor + l1 * 0.1)

  // 2. Detail. The simple view gives way, each cube flies toward its card and fades
  // as the card grows out of its place and lights, the light running round it, one
  // after another in the Chain's order; the figures count up, the card wires and
  // sparklines draw and the feeds tick in. Then only the newest card stays lit.
  const scenery2 = all(simple, [
    ":scope > .chain-pic__label", ".chain-pic__name", ".chain-pic__stream", ".chain-pic__line", ".chain-pic__drop", ".chain-pic__axis",
    ".chain-pic__chain > .chain-pic__wires", ":scope > .chain-pic__thesis", ":scope > .chain-pic__takes",
    ".cube__floor",
  ].join(", "))
  tl.add(scenery2, {opacity: 0, duration: l2 * 0.16}, c2)
  tl.add(detail, {opacity: [0, 1], duration: l2 * 0.06}, c2 + l2 * 0.04)
  tl.add(all(detail, ":scope > .chain-pic__label"), {opacity: [0, 1], duration: l2 * 0.1}, c2 + l2 * 0.08)

  const grow = l2 * 0.2
  const gap = cards.length > 1 ? (l2 * 0.36) / (cards.length - 1) : 0
  cards.forEach((card, i) => {
    const lane = lanes.find(l => l.dataset.node === card.dataset.node)
    const cube = lane?.querySelector<HTMLElement>(".cube")
    const time = c2 + l2 * 0.06 + i * gap
    const to = box(card)
    if (cube) {
      const from = box(cube)
      const dx = (centre(from).x - centre(to).x) / fit
      const dy = (centre(from).y - centre(to).y) / fit
      tl.add(cube, {x: [0, -dx * 0.5], y: [0, -dy * 0.5], scale: [1, 1.5], opacity: [1, 0], duration: grow, ease: EASE_OUT}, time)
      tl.add(card, {x: [dx, 0], y: [dy, 0], scale: [Math.max(0.12, from.w / to.w), 1], opacity: [0, 1], duration: grow, ease: EASE_OUT}, time)
    } else {
      tl.add(card, {opacity: [0, 1], duration: grow}, time)
    }
    const lit = card.querySelector(":scope > .chain-pic__lit")
    if (lit) {
      const rest = opacityOf(lit)
      tl.add(outline(card), {...RUN, duration: l2 * 0.12}, time + grow * 0.5)
      tl.add(lit, {opacity: [0, 1], duration: l2 * 0.1}, time + grow * 0.5)
      tl.add(lit, {opacity: [1, rest], duration: l2 * 0.08}, c2 + l2 * 0.8)
    }
    const spark = card.querySelector(".chain-pic__spark path")
    if (spark) tl.add(spark, {strokeDasharray: ["100 100", "100 100"], strokeDashoffset: [100, 0], duration: l2 * 0.16, ease: EASE_OUT}, time + grow * 0.6)
    const dot = card.querySelector(".chain-pic__spark circle")
    if (dot) tl.add(dot, {opacity: [0, 1], duration: l2 * 0.04}, time + grow * 0.6 + l2 * 0.14)
  })

  const figures = all(detail, ".chain-pic__figure dd").map(odometer)
  const policyFigure = odometer(policy.querySelector(".chain-pic__policy-head strong")!)
  const countFrom = c2 + l2 * 0.18
  tl.add(detail.querySelector(".chain-pic__figures")!, {opacity: [0, 1], duration: l2 * 0.06}, countFrom - l2 * 0.06)
  for (const {column, digit} of figures.flatMap(figure => figure.columns)) {
    tl.add(column, {y: ["0em", `${-1.2 * digit}em`], duration: l2 * 0.32, ease: EASE_OUT}, countFrom)
  }

  const detailWires = all(detail, ".chain-pic__chain > .chain-pic__wires--in").filter(shown)
  const cardWires = detailWires.flatMap(svg => all<SVGPathElement>(svg, "path[data-wire]"))
  const cardSolid = cardWires.filter(wire => wire.dataset.side !== "off")
  tl.add(cardSolid, {strokeDasharray: ["100 100", "100 100"], strokeDashoffset: [100, 0], duration: l2 * 0.2, delay: stagger(l2 * 0.03), ease: EASE_OUT}, c2 + l2 * 0.5)
  tl.add(cardWires.filter(wire => wire.dataset.side === "off"), {opacity: [0, 1], duration: l2 * 0.12}, c2 + l2 * 0.55)

  const feed = all(detail, ".chain-pic__feed li").filter(shown)
  if (feed.length) tl.add(feed, {opacity: [0, 1], y: [6, 0], duration: l2 * 0.06, delay: stagger((l2 * 0.24) / feed.length), ease: EASE_OUT}, c2 + l2 * 0.62)

  // The thesis and the Autotakes come in quietly, waiting for their chapters.
  const thesis = detail.querySelector<HTMLElement>(":scope > .chain-pic__thesis")!
  const chain = detail.querySelector<HTMLElement>(":scope > .chain-pic__chain")!
  const rows = all(policy, ".chain-pic__rows li")
  const sides = all(policy, ".chain-pic__row-side")
  const policyLit = policy.querySelector(":scope > .chain-pic__lit")!
  const runningCard = takes.querySelector<HTMLElement>(".chain-pic__take-card[data-running]")
  const runningLit = runningCard?.querySelector(":scope > .chain-pic__lit")
  const [policyRest, runningRest] = [policyLit, runningLit].map(lit => (lit ? opacityOf(lit) : 0))
  tl.add(thesis, {opacity: [0, 1], duration: l2 * 0.12}, c2 + l2 * 0.4)
  tl.add(policyLit, {opacity: [0, 0], duration: 1}, c2 + l2 * 0.4)
  if (runningLit) tl.add(runningLit, {opacity: [0, 0], duration: 1}, c2 + l2 * 0.4)
  tl.add(takes, {opacity: [0, 0.5], duration: l2 * 0.12}, c2 + l2 * 0.45)
  tl.add(rows, {opacity: [0.35, 0.35], duration: 1}, c2 + l2 * 0.4)
  tl.add(sides, {opacity: [0, 0], duration: 1}, c2 + l2 * 0.4)
  tl.add(closing, {opacity: [0, 0], duration: 1}, c2 + l2 * 0.4)

  // 3. Thesis. Comets run from the cards into the thesis; the first to arrive runs
  // round its border and lights it, and as each arrives its row lights and its figure
  // appears, and conviction counts up alongside. The headline comes last.
  const run = l3 * 0.14
  const step = rows.length > 1 ? (l3 * 0.4) / (rows.length - 1) : 0
  const firstArrival = arrival(c3 + l3 * 0.1, run)
  tl.add(outline(policy), {...RUN, duration: l3 * 0.12}, firstArrival)
  tl.add(policyLit, {opacity: [0, policyRest], duration: l3 * 0.1}, firstArrival)
  rows.forEach((row, i) => {
    const arrives = sendComet(add, cometOf(chain, row.dataset.node!), c3 + l3 * 0.1 + i * step, run, run * 0.5)
    tl.add(row, {opacity: [0.35, 1], duration: l3 * 0.05}, arrives)
    const lit = row.querySelector(":scope > .chain-pic__lit")
    if (lit) tl.add(lit, {opacity: row.dataset.latest ? [0, 1] : [0, 1, 0], duration: l3 * 0.12}, arrives)
    const side = row.querySelector(".chain-pic__row-side")
    if (side) tl.add(side, {opacity: [0, 1], x: [6, 0], duration: l3 * 0.06, ease: EASE_OUT}, arrives)
  })
  for (const {column, digit} of policyFigure.columns) {
    tl.add(column, {y: ["0em", `${-1.2 * digit}em`], duration: Math.max(1, step * (rows.length - 1))}, firstArrival)
  }
  tl.add(closing, {opacity: [0, 1], y: [6, 0], duration: l3 * 0.08, delay: stagger(l3 * 0.03), ease: EASE_OUT}, c3 + l3 * 0.68)

  // 4. Autotake. The wire to the running Autotake draws and a comet runs it; the light
  // runs round the card, which stays lit while its strategy types in behind a caret,
  // and the bars grow.
  tl.add(chain, {opacity: [1, 0.45], duration: l4 * 0.1}, c4)
  tl.add(thesis, {opacity: [1, 0.45], duration: l4 * 0.1}, c4)
  tl.add(takes, {opacity: [0.5, 1], duration: l4 * 0.1}, c4)
  const takeWires = all(takes, ":scope > .chain-pic__wires--out").filter(shown)
  const running = takeWires.flatMap(svg => all<SVGPathElement>(svg, "path[data-running]"))
  tl.add(running, {strokeDasharray: ["100 100", "100 100"], strokeDashoffset: [100, 0], duration: l4 * 0.12, ease: EASE_OUT}, c4 + l4 * 0.1)
  const reachesTake = sendComet(add, cometOf(takes, runningCard?.dataset.autotake ?? ""), c4 + l4 * 0.1, l4 * 0.12, l4 * 0.06)
  if (runningCard && runningLit) {
    tl.add(outline(runningCard), {...RUN, duration: l4 * 0.12}, reachesTake)
    tl.add(runningLit, {opacity: [0, runningRest], duration: l4 * 0.08}, reachesTake)
  }

  const dsl = takes.querySelector<HTMLElement>(".chain-pic__dsl")
  if (dsl?.clientHeight) {
    const typed = splitText(dsl, {words: "<span>{value}</span>", chars: "<span data-char='{i}'>{value}</span>"})
    const caret = Object.assign(document.createElement("span"), {className: "chain-pic__caret"})
    dsl.append(caret)
    const visible = typed.chars.filter(char => char.offsetTop < dsl.clientHeight)
    const from = c4 + l4 * 0.24
    const each = visible.length ? (l4 * 0.26) / visible.length : 0
    tl.add(visible, {opacity: [0, 0], duration: 1}, c4)
    tl.add(caret, {opacity: [0, 1], duration: 1}, from)
    visible.forEach((char, i) => {
      tl.add(char, {opacity: [0, 1], duration: 1}, from + i * each)
      tl.set(caret, {x: char.offsetLeft + char.offsetWidth, y: char.offsetTop}, from + i * each)
    })
    tl.add(caret, {opacity: [1, 0], duration: l4 * 0.04}, from + visible.length * each + l4 * 0.06)
  }
  const bars = all(takes, ".chain-pic__bars li")
  if (bars.length) tl.add(bars, {scaleY: [0, 1], duration: l4 * 0.1, delay: stagger((l4 * 0.2) / bars.length), ease: EASE_OUT}, c4 + l4 * 0.64)

  // 5. Your call. The camera pulls back to the whole picture, everything lit.
  tl.add([chain, thesis], {opacity: [0.45, 1], duration: l5 * 0.2}, c5)
  tl.add({duration: 1}, T - 1)

  return () => {
    gate.stop()
    for (const svg of outlines) svg.remove()
    for (const figure of [...figures, policyFigure]) figure.restore()
    delete root.dataset.scrub
  }
}
