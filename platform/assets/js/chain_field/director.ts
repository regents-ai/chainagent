import {animate, createTimeline, spring, utils, type JSAnimation, type Timeline} from "animejs"
import {
  lerp3, type Live, type LiveCamera, type LiveLink, type LiveNode, type Scene, type SceneLink, type SceneNode, type Sweep, type Vec3,
} from "./model"

// Anime directs the picture: one paused loop the island's clock seeks, and short
// animations outside it for what a visitor does. The renderer only reads the result.
//
// The loop is a sweep of time. A cursor crosses the window from its first date to today;
// each event pulses as the cursor reaches its date and its rail lights on toward the
// next node, while each series draws brighter behind the cursor. At today the series
// pulse and their readings travel to their outputs, the feeding chains' outputs pulse
// and merge into the conclusion, which pulses last. Then the picture rests until the
// loop starts again.

export type Director = Live & {
  /** Lights one node, or every node of a chain when only a lane is given. */
  focus(id: string | undefined, lane: number | undefined): void
  burst(id: string): void
  retarget(scene: Scene, selected: number): void
  /** Lets a drag settle at the given view. */
  release(yaw: number, pitch: number): void
  /** Stops a settling view so a new drag owns the camera. */
  hold(): void
}

// Seconds.
const LOOP = 9
const SWEEP = 5.2
const READ = 0.6
const MERGE = 0.8
const RISE = 0.14
const FALL = 0.9
const COOL = 1.2
const FADE = 0.8
const SHORTEST = 0.15
const EASE_TO = 520

// The feeding chains' outputs, then the conclusion.
const OUTPUT = SWEEP + READ
const CONCLUSION = OUTPUT + MERGE

const restCharge = ({powered}: SceneNode) => powered ? 0.35 : 0
// The chosen chain's links rest a little brighter than the others.
const restHeat = ({powered, lane}: SceneLink, selected: number) => !powered ? 0 : lane === selected ? 0.5 : 0.28

function choreograph(
  scene: Scene, nodes: readonly LiveNode[], links: readonly LiveLink[], camera: LiveCamera, sweep: Sweep, selected: number,
): Timeline {
  const ms = 1000
  const timeline = createTimeline({autoplay: false})
  const from = scene.axis.ticks[0]!.p[0]
  const span = scene.axis.ticks.at(-1)!.p[0] - from
  // The moment the cursor reaches a node; an output's moment comes after today.
  const reached = (node: LiveNode) =>
    node.spec.kind === "event" ? SWEEP * (node.spec.p[0] - from) / span
      : node.spec.kind === "series" ? SWEEP
        : node.spec.terminal ? CONCLUSION : OUTPUT
  const pulses = new Map<LiveNode, {at: number; peak: number}[]>()
  const pulse = (node: LiveNode, at: number, peak: number) => {
    if (node.spec.powered) pulses.set(node, [...pulses.get(node) ?? [], {at, peak}])
  }
  const travel = (link: LiveLink, at: number, until: number) => {
    if (!link.spec.powered) return
    const duration = Math.max(SHORTEST, until - at)
    const rest = restHeat(link.spec, selected)
    timeline
      .add(link, {head: {from: 0, to: 1}, duration: duration * ms, ease: link.spec.kind === "rail" ? "linear" : "inOutSine"}, at * ms)
      .add(link, {heat: {from: rest, to: 1}, duration: duration * ms, ease: "inOutSine"}, at * ms)
      .add(link, {heat: {from: 1, to: rest}, duration: COOL * ms, ease: "outQuad"}, (at + duration) * ms)
  }

  timeline.add(sweep, {at: {from: 0, to: 1}, duration: SWEEP * ms, ease: "linear"}, 0)
  for (const node of nodes) {
    pulse(node, reached(node), node.spec.terminal ? 1 : node.spec.kind === "output" ? 0.75 : 0.8)
    if (node.spec.kind === "series" && node.spec.powered) {
      timeline
        .add(node, {trail: {from: 0, to: 1}, duration: 0.25 * ms, ease: "outQuad"}, 0)
        .add(node, {trail: {from: 1, to: 0}, duration: FADE * ms, ease: "inOutSine"}, (LOOP - FADE - 0.1) * ms)
    }
  }
  for (const link of links) travel(link, link.spec.kind === "read" ? SWEEP : reached(link.from), reached(link.to))

  for (const [node, list] of pulses) {
    const rest = restCharge(node.spec)
    const ordered = list.sort((a, b) => a.at - b.at)
      .filter((each, i, all) => i === 0 || each.at - all[i - 1]!.at >= RISE + 0.12)
    ordered.forEach(({at, peak}, i) => {
      const until = Math.min(ordered[i + 1]?.at ?? LOOP, LOOP)
      timeline
        .add(node, {charge: {from: rest, to: peak}, duration: RISE * ms, ease: "outQuad"}, at * ms)
        .add(node, {charge: {from: peak, to: rest}, duration: Math.min(FALL, until - at - RISE) * ms, ease: "outExpo"}, (at + RISE) * ms)
    })
  }

  // The camera sways a little, and is back at rest when the conclusion pulses.
  return timeline
    .add(camera, {sway: {from: -0.5, to: 1}, duration: 3.4 * ms, ease: "inOutSine"}, 0)
    .add(camera, {sway: {from: 1, to: 0}, duration: (CONCLUSION + RISE - 3.4) * ms, ease: "inOutSine"}, 3.4 * ms)
    .add(camera, {sway: {from: 0, to: -0.5}, duration: (LOOP - CONCLUSION - RISE) * ms, ease: "inOutSine"}, (CONCLUSION + RISE) * ms)
}

const liveNode = (spec: SceneNode, presence: number): LiveNode => ({
  spec, x: spec.p[0], y: spec.p[1], z: spec.p[2], r: spec.r, path: pathOf(spec),
  presence, charge: restCharge(spec), focus: 0, flash: 0, trail: 0,
})

const pathOf = (spec: SceneNode): Vec3[] => spec.kind === "series" ? spec.path.map(p => [...p] as Vec3) : []

function wire(scene: Scene, nodes: readonly LiveNode[], selected: number): LiveLink[] {
  const byId = new Map(nodes.map(node => [node.spec.id, node]))
  return scene.links.map(spec => ({spec, from: byId.get(spec.a)!, to: byId.get(spec.b)!, head: 0, heat: restHeat(spec, selected)}))
}

const restingCamera = ({camera}: Scene) => ({tx: camera.target[0], ty: camera.target[1], tz: camera.target[2], distance: camera.distance})

export function createDirector(first: Scene, chosen: number, calm: () => boolean, nudge: () => void): Director {
  let scene = first
  let selected = chosen
  let nodes = scene.nodes.map(spec => liveNode(spec, 1))
  let links = wire(scene, nodes, selected)
  const camera: LiveCamera = {yaw: scene.camera.yaw, pitch: scene.camera.pitch, sway: 0, ...restingCamera(scene)}
  const sweep: Sweep = {at: 0}
  let timeline = choreograph(scene, nodes, links, camera, sweep, selected)
  let settling: JSAnimation | undefined
  let reshaping: JSAnimation | undefined
  let impactUntil = 0
  const goal = {id: undefined as string | undefined, lane: undefined as number | undefined}
  const focusOf = (target: unknown) => {
    const {spec} = target as LiveNode
    return spec.id === goal.id ? 1 : goal.lane !== undefined && spec.lane === goal.lane ? 0.7 : 0
  }

  return {
    get scene() { return scene },
    get nodes() { return nodes },
    get links() { return links },
    camera,
    sweep,
    seek(seconds) {
      if (performance.now() >= impactUntil) timeline.seek(seconds * 1000 % timeline.duration)
    },
    focus(id, lane) {
      Object.assign(goal, {id, lane})
      if (calm()) utils.set(nodes, {focus: focusOf})
      else animate(nodes, {focus: focusOf, duration: 220, ease: "outCubic", onUpdate: nudge})
      nudge()
    },
    burst(id) {
      const node = nodes.find(each => each.spec.id === id)
      if (!node || calm()) return
      // Hold only the ambient sweep on the confirmed edit. Input, the camera and
      // the reading stay live, including when several edits arrive together.
      impactUntil = performance.now() + 45
      node.flash = 1
      animate(node, {flash: {from: 1, to: 0}, delay: 45, duration: 190, ease: "outCubic", onUpdate: nudge})
      nudge()
    },
    retarget(next, nextSelected) {
      const time = timeline.currentTime
      timeline.revert()
      reshaping?.cancel()
      const kept = new Map(nodes.map(node => [node.spec.id, node]))
      nodes = next.nodes.map(spec => {
        const node = kept.get(spec.id)
        if (!node) return liveNode(spec, 0)
        node.spec = spec
        return node
      })
      // A series' line eases from where it is drawn now to its new readings' places.
      const shapes = nodes.filter(node => node.path.length > 0)
        .map(node => ({node, from: node.path, to: pathOf(node.spec)}))
      const blend = {k: 0}
      const reshape = () => {
        for (const {node, from, to} of shapes) node.path = to.map((p, i) => lerp3(from[i] ?? p, p, blend.k))
      }
      const place = (node: LiveNode) => ({x: node.spec.p[0], y: node.spec.p[1], z: node.spec.p[2], r: node.spec.r, presence: 1})
      if (calm()) {
        for (const node of nodes) Object.assign(node, place(node))
        Object.assign(camera, restingCamera(next))
        blend.k = 1
        reshape()
      } else {
        for (const node of nodes) animate(node, {...place(node), duration: EASE_TO, ease: "outCubic", onUpdate: nudge})
        animate(camera, {...restingCamera(next), duration: EASE_TO, ease: "outCubic", onUpdate: nudge})
        reshaping = animate(blend, {k: 1, duration: EASE_TO, ease: "outCubic", onUpdate: reshape})
      }
      scene = next
      selected = nextSelected
      links = wire(scene, nodes, selected)
      timeline = choreograph(scene, nodes, links, camera, sweep, selected)
      timeline.seek(time % timeline.duration)
      for (const node of nodes) node.focus = focusOf(node)
      nudge()
    },
    release(yaw, pitch) {
      settling?.cancel()
      settling = calm() ? undefined : animate(camera, {yaw, pitch, ease: spring({bounce: 0.12}).stretch(520), onUpdate: nudge})
    },
    hold() {
      settling?.cancel()
      settling = undefined
    },
  }
}
