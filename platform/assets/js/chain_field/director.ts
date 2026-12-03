import {animate, createTimeline, spring, utils, type JSAnimation, type Timeline} from "animejs"
import {
  lerp3, type Live, type LiveCamera, type LiveLink, type LiveNode, type LivePlane, type Scene, type SceneLink, type SceneNode,
  type Sweep, type Vec3,
} from "./model"

// One paused Anime timeline follows the days. The sweep crosses the planes, each rim
// flashing as it passes; each event lights its link when the sweep reaches its day; the
// streams rise to their chains' outputs at today and the outputs feed the conclusion.
// After that the same timeline holds one quiet cycle, replayed every few seconds: a pulse
// runs each chain from its first event to the conclusion.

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
const SWEEP = 2.8
const READ = 0.5
const MERGE = 0.6
const RISE = 0.14
const FALL = 0.9
const COOL = 0.9
const SHORTEST = 0.15
const FLASH = 0.7
const EASE_TO = 520

// The chains' outputs, then the conclusion, then a breath before the cycle.
const OUTPUT = SWEEP + READ
const CONCLUSION = OUTPUT + MERGE
const OPENING = CONCLUSION + 1.4
// The cycle: each chain's pulse takes RUN to reach its output, chains a little apart.
const CYCLE = 5
const RUN = 2.2
const APART = 0.45

const restCharge = ({powered}: SceneNode) => powered ? 0.35 : 0
// The chosen chain's links rest a little brighter than the others.
const restHeat = ({powered, lane}: SceneLink, selected: number) => !powered ? 0 : lane === selected ? 0.5 : 0.28

function choreograph(
  scene: Scene, nodes: readonly LiveNode[], links: readonly LiveLink[], planes: readonly LivePlane[], sweep: Sweep, selected: number,
): Timeline {
  const ms = 1000
  const timeline = createTimeline({autoplay: false})
  const from = scene.planes[0]!.x
  const span = scene.planes.at(-1)!.x - from
  // The moment the sweep reaches a node; an output's moment comes after today.
  const reached = (node: LiveNode) =>
    node.spec.kind === "event" ? SWEEP * Math.min(1, (node.spec.p[0] - from) / span)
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

  // The opening.
  timeline.add(sweep, {at: {from: 0, to: 1}, duration: SWEEP * ms, ease: "linear"}, 0)
  planes.forEach((plane, i) => {
    const at = SWEEP * i / Math.max(1, planes.length - 1)
    timeline
      .add(plane, {flash: {from: 0, to: 1}, duration: 80, ease: "outQuad"}, at * ms)
      .add(plane, {flash: {from: 1, to: 0}, duration: FLASH * ms, ease: "outCubic"}, at * ms + 80)
  })
  for (const node of nodes) {
    pulse(node, reached(node), node.spec.terminal ? 1 : node.spec.kind === "output" ? 0.75 : 0.8)
  }
  for (const link of links) travel(link, link.spec.kind === "read" ? SWEEP : reached(link.from), reached(link.to))

  // The cycle: along each chain's links by date, then into the conclusion.
  scene.chains.forEach((chain, c) => {
    const start = OPENING + c * APART
    const rails = links.filter(link => link.spec.kind === "rail" && link.spec.lane === chain.lane)
    const origin = Math.min(...rails.map(link => link.from.spec.p[0]))
    const output = nodes.find(node => node.spec.kind === "output" && !node.spec.terminal && node.spec.lane === chain.lane)
    if (!output) return
    const reach = output.spec.p[0] - origin
    const when = (node: LiveNode) => start + RUN * (node === output ? 1 : (node.spec.p[0] - origin) / reach)
    for (const rail of rails.filter(rail => rail.spec.powered)) {
      travel(rail, when(rail.from), when(rail.to))
      pulse(rail.to, when(rail.to), rail.to === output ? 0.7 : 0.55)
    }
    const merge = links.find(link => link.spec.kind === "merge" && link.from === output)
    if (!merge?.spec.powered) return
    travel(merge, start + RUN, start + RUN + MERGE)
    pulse(merge.to, start + RUN + MERGE, 0.85)
  })

  for (const [node, list] of pulses) {
    const rest = restCharge(node.spec)
    const ordered = list.sort((a, b) => a.at - b.at)
      .filter((each, i, all) => i === 0 || each.at - all[i - 1]!.at >= RISE + 0.12)
    ordered.forEach(({at, peak}, i) => {
      const until = ordered[i + 1]?.at ?? OPENING + CYCLE
      timeline
        .add(node, {charge: {from: rest, to: peak}, duration: RISE * ms, ease: "outQuad"}, at * ms)
        .add(node, {charge: {from: peak, to: rest}, duration: Math.min(FALL, until - at - RISE) * ms, ease: "outExpo"}, (at + RISE) * ms)
    })
  }

  return timeline
}

/** The timeline's moment for `seconds` since the opening began: the opening once, then the cycle over and over. */
export const momentOf = (seconds: number) =>
  seconds < OPENING + CYCLE ? seconds : OPENING + (seconds - OPENING) % CYCLE

const liveNode = (spec: SceneNode, presence: number): LiveNode => ({
  spec, x: spec.p[0], y: spec.p[1], z: spec.p[2], r: spec.r, path: pathOf(spec),
  presence, charge: restCharge(spec), focus: 0, flash: 0,
})

const pathOf = (spec: SceneNode): Vec3[] => spec.kind === "series" ? spec.path.map(p => [...p] as Vec3) : []

function wire(scene: Scene, nodes: readonly LiveNode[], selected: number): LiveLink[] {
  const byId = new Map(nodes.map(node => [node.spec.id, node]))
  return scene.links.map(spec => ({spec, from: byId.get(spec.a)!, to: byId.get(spec.b)!, head: 0, heat: restHeat(spec, selected)}))
}

const restingCamera = ({camera}: Scene) => ({tx: camera.target[0], ty: camera.target[1], tz: camera.target[2], distance: camera.distance})

export function createDirector(first: Scene, chosen: number, instant: () => boolean, nudge: () => void): Director {
  let scene = first
  let selected = chosen
  let nodes = scene.nodes.map(spec => liveNode(spec, 1))
  let links = wire(scene, nodes, selected)
  let planes: LivePlane[] = scene.planes.map(spec => ({spec, flash: 0}))
  const camera: LiveCamera = {yaw: scene.camera.yaw, pitch: scene.camera.pitch, ...restingCamera(scene)}
  const sweep: Sweep = {at: 0}
  let timeline = choreograph(scene, nodes, links, planes, sweep, selected)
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
    get planes() { return planes },
    camera,
    sweep,
    seek(seconds) {
      if (performance.now() >= impactUntil) timeline.seek(Math.min(momentOf(seconds) * 1000, timeline.duration))
    },
    focus(id, lane) {
      Object.assign(goal, {id, lane})
      if (instant()) utils.set(nodes, {focus: focusOf})
      else animate(nodes, {focus: focusOf, duration: 220, ease: "outCubic", onUpdate: nudge})
      nudge()
    },
    burst(id) {
      const node = nodes.find(each => each.spec.id === id)
      if (!node || instant()) return
      // Hold only the timeline on the confirmed edit. Input, the camera and the packets
      // stay live, including when several edits arrive together.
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
      // A strand eases from where it is drawn now to its new place.
      const shapes = nodes.filter(node => node.path.length > 0)
        .map(node => ({node, from: node.path, to: pathOf(node.spec)}))
      const blend = {k: 0}
      const reshape = () => {
        for (const {node, from, to} of shapes) node.path = to.map((p, i) => lerp3(from[i] ?? p, p, blend.k))
      }
      const place = (node: LiveNode) => ({x: node.spec.p[0], y: node.spec.p[1], z: node.spec.p[2], r: node.spec.r, presence: 1})
      if (instant()) {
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
      planes = scene.planes.map(spec => ({spec, flash: 0}))
      timeline = choreograph(scene, nodes, links, planes, sweep, selected)
      timeline.seek(Math.min(time, timeline.duration))
      for (const node of nodes) node.focus = focusOf(node)
      nudge()
    },
    release(yaw, pitch) {
      settling?.cancel()
      settling = instant() ? undefined : animate(camera, {yaw, pitch, ease: spring({bounce: 0.12}).stretch(520), onUpdate: nudge})
    },
    hold() {
      settling?.cancel()
      settling = undefined
    },
  }
}
