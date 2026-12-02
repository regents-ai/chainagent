import {animate, createTimeline, spring, utils, type JSAnimation, type Timeline} from "animejs"
import type {Live, LiveCamera, LiveLink, LiveNode, Scene, SceneNode} from "./model"

// Anime directs the network: one paused loop the island's clock seeks, and short
// animations outside it for what a visitor does. The renderer only reads the result.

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

// Seconds at tempo 1. The loop ends with everything back at rest.
const LOOP = 9
const RAIL = 0.55
const MERGE = 0.8
const FEED = 1.0
const RISE = 0.14
const FALL = 0.9
const COOL = 1.2
const EASE_TO = 520
// The chains reach the terminal in turn, core last and strongest.
const ARRIVAL: Record<number, number> = {1: 5.0, 2: 5.9, 0: 6.8}

const clamp = (value: number, min: number, max: number) => Math.max(min, Math.min(value, max))
const unit = (text: string) => {
  let h = 2166136261
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619)
  return (h >>> 0) / 4294967296
}

const restCharge = ({kind, powered}: SceneNode) => kind === "chain" && powered ? 0.35 : 0
const restHeat = (link: LiveLink, selected: number) =>
  !link.spec.powered || link.spec.kind === "mesh" || link.spec.kind === "ghost" ? 0 : link.spec.lane === selected ? 0.5 : 0.28

function choreograph(scene: Scene, nodes: readonly LiveNode[], links: readonly LiveLink[], camera: LiveCamera, selected: number): Timeline {
  const ms = 1000 / scene.look.tempo
  const loop = LOOP * ms
  const timeline = createTimeline({autoplay: false})
  const pulses = new Map<LiveNode, {at: number; peak: number}[]>()
  const pulse = (node: LiveNode | undefined, at: number, peak: number) => {
    if (!node || !node.spec.powered && node.spec.kind === "chain") return
    pulses.set(node, [...pulses.get(node) ?? [], {at, peak}])
  }
  const travel = (link: LiveLink, at: number, duration: number, ease: string) =>
    timeline.add(link, {head: {from: 0, to: 1}, duration: duration * ms, ease}, at * ms)
  const kindle = (link: LiveLink, at: number, duration: number) => {
    const rest = restHeat(link, selected)
    timeline
      .add(link, {heat: {from: rest, to: 1}, duration: duration * ms, ease: "inOutSine"}, at * ms)
      .add(link, {heat: {from: 1, to: rest}, duration: COOL * ms, ease: "outQuad"}, (at + duration) * ms)
  }
  const terminal = nodes.find(node => node.spec.terminal)

  for (const chain of scene.chains) {
    const members = nodes.filter(node => node.spec.kind === "chain" && node.spec.lane === chain.lane)
    const arrival = ARRIVAL[chain.lane]!
    const lands = chain.lane === 0 ? arrival : arrival - MERGE + 0.1
    const step = clamp(2.6 / Math.max(1, members.length - 1), 0.25, 0.48)
    // A node is reached when the rail into it lands; the first node when its rail leaves.
    const landing = (i: number) => lands - (members.length - 1 - i) * step
    const reached = members.map((_, i) => i === 0 && members.length > 1 ? landing(1) - RAIL : landing(i))
    members.forEach((node, i) => {
      pulse(node, reached[i]!, node.spec.terminal ? 1 : 0.8)
      const feed = links.find(link => link.spec.kind === "feed" && link.to === node)
      if (feed) travel(feed, reached[i]! - 0.08 - FEED, FEED, "inOutSine")
      const rail = links.find(link => link.spec.kind === "rail" && link.to === node)
      if (rail?.spec.powered) {
        travel(rail, reached[i]! - RAIL, RAIL, "inOutSine")
        kindle(rail, reached[i]! - RAIL, RAIL)
      }
    })
    const merge = links.find(link => link.spec.kind === "merge" && link.spec.lane === chain.lane)
    if (merge?.spec.powered) {
      travel(merge, arrival - MERGE, MERGE, "inOutSine")
      kindle(merge, arrival - MERGE, MERGE)
      pulse(terminal, arrival, 0.65)
    }
  }

  for (const link of links) {
    if (link.spec.kind !== "mesh") continue
    const key = `${link.spec.a}>${link.spec.b}`
    const duration = 1.6 + 0.8 * unit(key)
    const at = unit(`${key}:at`) * (LOOP - duration - RISE - 0.3)
    travel(link, at, duration, "linear")
    if (link.to.spec.kind === "lake") pulse(link.to, at + duration, 0.45)
  }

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

  return timeline
    .add(camera, {sway: {from: 0, to: 1}, duration: loop / 4, ease: "inOutSine"}, 0)
    .add(camera, {sway: {from: 1, to: -1}, duration: loop / 2, ease: "inOutSine"}, loop / 4)
    .add(camera, {sway: {from: -1, to: 0}, duration: loop / 4, ease: "inOutSine"}, loop * 3 / 4)
}

const liveNode = (spec: SceneNode, presence: number): LiveNode => ({
  spec, x: spec.p[0], y: spec.p[1], z: spec.p[2], r: spec.r, presence, charge: restCharge(spec), focus: 0, flash: 0,
})

function wire(scene: Scene, nodes: readonly LiveNode[]): LiveLink[] {
  const byId = new Map(nodes.map(node => [node.spec.id, node]))
  return scene.links.map(spec => ({spec, from: byId.get(spec.a)!, to: byId.get(spec.b)!, head: 0, heat: 0}))
}

export function createDirector(first: Scene, selected: number, calm: () => boolean, nudge: () => void): Director {
  let scene = first
  let nodes = scene.nodes.map(spec => liveNode(spec, 1))
  let links = wire(scene, nodes)
  const camera: LiveCamera = {yaw: scene.look.yaw, pitch: scene.look.pitch, sway: 0}
  let timeline = choreograph(scene, nodes, links, camera, selected)
  let settling: JSAnimation | undefined
  const goal = {id: undefined as string | undefined, lane: undefined as number | undefined}
  const focusOf = (target: unknown) => {
    const {spec} = target as LiveNode
    return spec.id === goal.id ? 1 : goal.lane !== undefined && spec.kind === "chain" && spec.lane === goal.lane ? 0.7 : 0
  }

  return {
    get scene() { return scene },
    get nodes() { return nodes },
    get links() { return links },
    camera,
    seek(seconds) {
      timeline.seek(seconds * 1000 % timeline.duration)
    },
    focus(id, lane) {
      Object.assign(goal, {id, lane})
      if (calm()) utils.set(nodes, {focus: focusOf})
      else animate(nodes, {focus: focusOf, duration: 220, ease: "outCubic", onUpdate: nudge})
      nudge()
    },
    burst(id) {
      const node = nodes.find(each => each.spec.id === id)
      if (!node) return
      if (calm()) animate(node, {flash: {from: 0.8, to: 0}, duration: 700, ease: "linear", onUpdate: nudge})
      else animate(node, {flash: {from: 1, to: 0}, ease: spring({bounce: 0.15}).stretch(900), onUpdate: nudge})
    },
    retarget(next, nextSelected) {
      const time = timeline.currentTime
      timeline.revert()
      const kept = new Map(nodes.map(node => [node.spec.id, node]))
      nodes = next.nodes.map(spec => {
        const node = kept.get(spec.id)
        if (!node) return liveNode(spec, 0)
        node.spec = spec
        return node
      })
      const place = (node: LiveNode) => ({x: node.spec.p[0], y: node.spec.p[1], z: node.spec.p[2], r: node.spec.r, presence: 1})
      if (calm()) for (const node of nodes) Object.assign(node, place(node))
      else for (const node of nodes) animate(node, {...place(node), duration: EASE_TO, ease: "outCubic", onUpdate: nudge})
      scene = next
      selected = nextSelected
      links = wire(scene, nodes)
      timeline = choreograph(scene, nodes, links, camera, selected)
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
