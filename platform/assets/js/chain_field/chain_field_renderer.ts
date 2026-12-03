import {prepareShader} from "@vgpu/wgsl/prepare"
import {draw, effect, frame, geometry, sampler, surface, target, uniforms, type Gpu} from "vgpu"
import type {IslandRenderer} from "../canvas_island"
import {pageDevice, release} from "../value_cards/shared_device"
import {fieldCamera, fitDistance, type FieldCamera} from "./camera"
import {
  chipAt, chipOffset, cursorOf, framePoints, labelAnchor, lerp3, nextTime, nodeAt, packetsAt, plateCovers, project,
  ribbonPitch, screenRadius, strandOffset,
  type Inks, type Live, type LiveLink, type LiveNode, type Scene, type SceneLink, type Vec3,
} from "./model"
import * as shaders from "./shaders"

export type Anchor = {u: number; v: number}
/** A chip riding its stream: where it is, which feed item it shows and how clearly. */
export type Chip = Anchor & {id: string; item: number; opacity: number}
export type ChainFieldRenderer = IslandRenderer & {
  replay(): void
  setPaused(paused: boolean): void
  nodeAt(u: number, v: number): LiveNode | undefined
  /** Where a node's ring tops out, in 0..1 of the canvas. */
  nodeAnchor(id: string): Anchor | undefined
  /** Where each plane's date sits, in plane order, in 0..1 of the canvas. */
  planeAnchors(): Anchor[]
  chips(): Chip[]
  setInks(inks: Inks, light: boolean): void
}

const NODES = 128
const LINES = 512
const PLANES = 32

// Line widths in page pixels at full size, and how strongly each kind of line is drawn
// at rest. Risers cover what they cross, so where they fan out from today they never
// sum to white.
const WIDTH = {rail: 1.6, read: 0.8, merge: 1.0, strand: 5, packet: 3.2}
const ALPHA: Record<SceneLink["kind"] | "strand", number> = {rail: 0.9, read: 0.55, merge: 0.95, strand: 1}
const GLOW: Record<SceneLink["kind"], number> = {rail: 1, read: 0.5, merge: 1}
// The picture is at full size when one world unit at its centre spans this many page
// pixels, as on a desktop. A smaller picture's glow and links shrink with it, and its
// strands narrow to stay apart.
const FULL_SIZE = 34
const SMALLEST = 0.3
// A line switched off stays in its ink, dashed and fainter.
const OFF = 0.72
const LINE = {link: 0, strand: 1, packet: 2, dashed: 10}
const STYLE = {event: 0, offStream: 1, conclusion: 2, tip: 3, output: 4, offEvent: 5}
// A packet's length along its strand, in world units.
const PACKET = 0.22

function instances(gpu: Gpu, label: string, capacity: number, attributes: string[]) {
  const stride = attributes.length * 4
  const data = new Float32Array(capacity * stride)
  const mesh = geometry(gpu, {
    buffers: [{
      data, stride: stride * 4, stepMode: "instance",
      attributes: Object.fromEntries(attributes.map((name, i) => [name, {format: "float32x4" as const, location: i, offset: i * 16}])),
    }],
    instanceCount: capacity, label: `chain-field.${label}`,
  })
  let count = 0
  return {
    mesh,
    get count() { return count },
    reset() { count = 0 },
    append(...values: number[]) {
      if (count === capacity) return
      data.set(values, count * stride)
      count++
    },
    upload() {
      if (count) mesh.write(data.subarray(0, count * stride))
    },
  }
}

const styleOf = ({spec}: LiveNode) => {
  if (spec.kind === "series") return spec.powered ? STYLE.tip : STYLE.offStream
  if (spec.kind === "event") return spec.powered ? STYLE.event : STYLE.offEvent
  return spec.terminal ? STYLE.conclusion : STYLE.output
}

// The planes' spacing and the slab every plane shares, for the floor and the plates.
const roomOf = ({planes, floor}: Scene) => {
  const [first, second] = planes
  return {
    floorY: floor.y,
    floor: [floor.x0, floor.z0, floor.x1, floor.z1] as [number, number, number, number],
    days: [first!.x, second ? second.x - first!.x : 1, planes.length, first!.half] as [number, number, number, number],
    slab: [first!.y1, first!.z0, first!.z1, 0] as [number, number, number, number],
  }
}

export async function createChainFieldRenderer(
  canvas: HTMLCanvasElement, size: readonly [number, number], onDeviceLost: () => void,
  live: Live, inks: Inks, light: boolean, onView: (moved: boolean) => void,
): Promise<ChainFieldRenderer> {
  let disposed = false
  const onLost = () => { if (!disposed) onDeviceLost() }
  const shared = await pageDevice.join(onLost)
  const leave = () => {
    if (disposed) return
    disposed = true
    pageDevice.leave(shared, onLost)
  }
  try {
    return await build(shared.gpu, canvas, size, live, inks, light, onView, leave)
  } catch (error) {
    leave()
    throw error
  }
}

async function build(
  gpu: Gpu, canvas: HTMLCanvasElement, size: readonly [number, number], live: Live,
  inks: Inks, light: boolean, onView: (moved: boolean) => void, leave: () => void,
): Promise<ChainFieldRenderer> {
  // The device is the page's, so everything made on it here is given back on dispose.
  const owned: unknown[] = []
  const own = <T,>(resource: T): T => {
    owned.push(resource)
    return resource
  }
  const cleanup = () => release(...owned.splice(0).reverse())
  try {
    const stage = own(surface(gpu, canvas, {autoResize: false, alphaMode: "opaque", label: "chain-field"}))
    stage.resize(size)
    const quarter = (w: number, h: number): [number, number] => [Math.max(1, Math.ceil(w / 4)), Math.max(1, Math.ceil(h / 4))]
    const scene = own(target(gpu, {size, format: "rgba16float", depth: true, label: "chain-field.scene"}))
    const glow = own(target(gpu, {size: quarter(...size), label: "chain-field.highlights"}))
    const across = own(target(gpu, {size: quarter(...size), label: "chain-field.horizontal"}))
    const linear = sampler(gpu, {minFilter: "linear", magFilter: "linear"})

    // Turned away from its resting view the picture needs more room, so the camera steps
    // back just far enough to keep all of it in frame.
    const viewOf = (aspect: number) => {
      const rest = live.scene.camera
      const {yaw, pitch, tx, ty, tz, distance} = live.camera
      const centre: Vec3 = [tx, ty, tz]
      const points = framePoints(live.scene)
      const room = fitDistance(points, centre, yaw, pitch, aspect) / fitDistance(points, centre, rest.yaw, rest.pitch, aspect)
      return {yaw, pitch, distance: distance * Math.max(1, room), target: centre}
    }
    let camera: FieldCamera = fieldCamera(viewOf(size[0] / size[1]), size[0] / size[1])
    const fieldValues = {
      viewProjection: camera.matrix, eye: camera.eye, focal: camera.focal, right: camera.right, light: Number(light),
      up: camera.up, pixel: 1, ground: inks.ground, cursor: cursorOf(live.scene, live.sweep), lift: inks.lift, scanning: 0,
      lit: inks.lit, fogNear: 0, viewport: [size[0], size[1]] as [number, number], fogFar: 1, ...roomOf(live.scene),
    }
    const field = own(uniforms(gpu, fieldValues))
    const slabs = instances(gpu, "planes", PLANES, ["bounds", "station"])
    const beads = instances(gpu, "nodes", NODES, ["body", "tint", "live"])
    const strips = instances(gpu, "lines", LINES, ["a", "b", "tint", "motion"])
    for (const each of [slabs, beads, strips]) own(each.mesh)
    const part = (name: "backdrop" | "plates" | "spheres" | "lines" | "halos") => ({
      shader: prepareShader(shaders[name], `chain_field_${name}.wgsl`), set: {field}, label: `chain-field.${name}`,
    })
    const glowing = {depth: {write: false}, blend: "premultiplied"} as const
    const ground = own(draw(gpu, {...part("backdrop"), depth: false, vertices: 3}))
    // Planes and nodes are solid and write depth; light is drawn over them and hides behind them.
    const plates = own(draw(gpu, {...part("plates"), geometry: slabs.mesh, depth: {write: true}, vertices: 18}))
    const spheres = own(draw(gpu, {...part("spheres"), geometry: beads.mesh, depth: {write: true}, blend: "alpha", vertices: 6}))
    const lines = own(draw(gpu, {...part("lines"), geometry: strips.mesh, ...glowing, vertices: 6}))
    const halos = own(draw(gpu, {...part("halos"), geometry: beads.mesh, ...glowing, vertices: 6}))
    const paper = own(uniforms(gpu, {light: fieldValues.light, bloom: 1}))
    const bright = own(effect(gpu, prepareShader(shaders.bright, "chain_field_bright.wgsl"), {
      set: {src: scene, srcSampler: linear, paper},
    }))
    // Separate bindings keep the two directions independent even when encoded in the same command buffer.
    const kernel = prepareShader(shaders.blur, "chain_field_blur.wgsl")
    const horizontal = own(effect(gpu, kernel, {set: {src: glow, srcSampler: linear, kernel: {stride: [1 / glow.size[0], 0]}}}))
    const vertical = own(effect(gpu, kernel, {set: {src: across, srcSampler: linear, kernel: {stride: [0, 1 / glow.size[1]]}}}))
    const finish = own(effect(gpu, prepareShader(shaders.finish, "chain_field_finish.wgsl"), {
      set: {scene, glow, screenSampler: linear, paper},
    }))
    await Promise.all([
      ...[ground, plates, spheres, lines, halos].map(pass => pass.compile(scene)),
      bright.compile(glow), horizontal.compile(across), vertical.compile(glow), finish.compile(stage),
    ])

    // `time` drives the director: the opening sweep, then the recurring pulses. `clock`
    // carries the packets along the strands.
    let time = 0
    let clock = 0
    let previousTime: number | undefined
    let previousView = ""
    let previousScene: Scene | undefined
    let paused = false
    let riding: Chip[] = []

    const writePlanes = () => {
      slabs.reset()
      for (const {spec, flash} of live.planes) {
        slabs.append(spec.y0, spec.y1, spec.z0, spec.z1, spec.x, spec.half, flash, Number(spec.today))
      }
      slabs.upload()
    }

    const writeNodes = () => {
      beads.reset()
      for (const node of live.nodes) {
        beads.append(node.x, node.y, node.z, node.r, ...inks[node.spec.ink], styleOf(node), node.presence, node.charge, node.focus, node.flash)
      }
      beads.upload()
    }

    // How large the picture is drawn, 0.3 to 1, and the gap between its strands in pixels.
    let drawn = 1
    let pitch = Infinity
    const line = (a: Vec3, b: Vec3, width: number, style: number, ink: Vec3, strength: number, head = -1, heat = 0, glows = 1, covers = 0) =>
      strips.append(...a, width, ...b, style, ...ink, strength, head, heat, glows, covers)

    const writeLink = ({spec, from, to, head, heat}: LiveLink) => {
      const presence = Math.min(from.presence, to.presence)
      if (presence <= 0) return
      const width = spec.kind === "merge" ? WIDTH.merge + 2.2 * spec.strength
        : spec.kind === "read" ? WIDTH.read + 0.5 * spec.strength : WIDTH.rail
      const warmth = Math.max(heat, 0.6 * Math.min(from.focus, to.focus))
      line(
        [from.x, from.y, from.z], [to.x, to.y, to.z], width * (0.6 + 0.4 * drawn), LINE.link + (spec.powered ? 0 : LINE.dashed),
        inks[spec.ink], (spec.powered ? ALPHA[spec.kind] : OFF) * presence, head > 0 && head < 1 ? head : -1, warmth, GLOW[spec.kind],
        spec.kind === "merge" ? 1 : 0,
      )
    }

    const writeStrand = (node: LiveNode, index: number, chips: readonly string[]) => {
      const {spec, path} = node
      if (spec.kind !== "series" || path.length < 2) return
      const a = path[0]!, b = path.at(-1)!
      const ink = inks[spec.ink]
      line(a, b, Math.min(WIDTH.strand, Math.max(1.2, 0.6 * pitch)) + node.focus, LINE.strand + (spec.powered ? 0 : LINE.dashed), ink,
        (spec.powered ? ALPHA.strand : OFF) * node.presence, -1, Math.max(node.focus, node.flash))
      if (!spec.powered) return
      const length = Math.hypot(b[0] - a[0], b[1] - a[1], b[2] - a[2])
      const chip = chips.indexOf(spec.id)
      const offset = chip >= 0 ? chipOffset(chip) : strandOffset(index)
      for (const at of packetsAt(clock, offset)) {
        const tail = Math.max(0, at - PACKET / length)
        const shows = Math.min(1, at * 12, (1 - at) * 30) * node.presence
        line(lerp3(a, b, tail), lerp3(a, b, at), Math.min(WIDTH.packet, Math.max(1.6, 0.7 * pitch)), LINE.packet, ink, shows)
      }
      if (chip < 0) return
      const ride = chipAt(clock, offset, spec.feed.length)
      if (!ride) return
      const point = lerp3(a, b, ride.at)
      const at = project(camera.matrix, point)
      const opacity = Math.min(1, ride.at * 10, (1 - ride.at) * 10) * node.presence
      if (at.w > 0 && !plateCovers(camera.eye, point, live.scene.planes)) riding.push({id: spec.id, u: at.u, v: at.v, item: ride.item, opacity})
    }

    // How far into the sweep's run its line may show: it fades in as the sweep leaves and out as it lands.
    const sweepShows = () => {
      const {at} = live.sweep
      return at > 0 && at < 1 ? Math.min(1, at * 25, (1 - at) * 25) : 0
    }

    const writeLines = () => {
      strips.reset()
      riding = []
      const {chips} = live.scene
      live.nodes.forEach((node, index) => writeStrand(node, index, chips))
      for (const link of live.links) writeLink(link)
      strips.upload()
    }

    const anchor = (p: Vec3, lift = 0): Anchor => {
      const at = project(camera.matrix, p)
      return {u: at.u, v: at.v - lift / Math.max(1, canvas.clientHeight)}
    }

    return {
      replay() {
        time = 0
        paused = false
        previousTime = undefined
      },
      setPaused(next) {
        paused = next
        previousTime = undefined
      },
      nodeAt(u, v) {
        return nodeAt(camera, live.nodes, live.scene.planes, u, v, canvas.clientWidth, canvas.clientHeight)
      },
      nodeAnchor(id) {
        const node = live.nodes.find(each => each.spec.id === id)
        if (!node) return
        const point: Vec3 = [node.x, node.y, node.z]
        const w = project(camera.matrix, point).w
        return anchor(point, screenRadius(node.r, w, camera.focal, canvas.clientHeight))
      },
      planeAnchors: () => live.scene.planes.map(plane => anchor(labelAnchor(plane))),
      chips: () => riding,
      setInks(next, nextLight) {
        inks = next
        Object.assign(fieldValues, {ground: inks.ground, lift: inks.lift, lit: inks.lit, light: Number(nextLight)})
        paper.set({light: fieldValues.light, bloom: drawn})
      },
      resize(w, h) {
        stage.resize([w, h])
        scene.resize([w, h])
        glow.resize(quarter(w, h))
        across.resize(quarter(w, h))
      },
      step() {
        const now = performance.now() / 1000
        const elapsed = previousTime === undefined ? 0 : now - previousTime
        if (!paused) {
          clock = nextTime(clock, elapsed)
          time = nextTime(time, elapsed)
        }
        previousTime = now
        live.seek(time)
        return !paused
      },
      present() {
        const [width, height] = stage.size
        const pose = live.camera
        const key = [pose.yaw, pose.pitch, pose.tx, pose.ty, pose.tz, pose.distance, width, height].join(" ")
        const changed = key !== previousView || previousScene !== live.scene
        if (changed) {
          const view = viewOf(width / height)
          camera = fieldCamera(view, width / height)
          previousView = key
          if (previousScene !== live.scene) {
            Object.assign(fieldValues, roomOf(live.scene))
            previousScene = live.scene
          }
          fieldValues.fogNear = view.distance - 2
          fieldValues.fogFar = view.distance + 7
          // The glow's reach and strength follow the picture's drawn size.
          const unit = camera.focal * canvas.clientHeight / 2 / view.distance
          drawn = Math.min(1, Math.max(SMALLEST, unit / FULL_SIZE))
          pitch = ribbonPitch(camera.matrix, live.nodes, canvas.clientWidth, canvas.clientHeight)
          horizontal.set({kernel: {stride: [drawn / glow.size[0], 0]}})
          vertical.set({kernel: {stride: [0, drawn / glow.size[1]]}})
          paper.set({light: fieldValues.light, bloom: drawn})
        }
        Object.assign(fieldValues, {
          viewProjection: camera.matrix, eye: camera.eye, focal: camera.focal, right: camera.right, up: camera.up,
          pixel: width / Math.max(1, canvas.clientWidth), cursor: cursorOf(live.scene, live.sweep), viewport: [width, height],
          scanning: sweepShows(),
        })
        field.set(fieldValues)
        writePlanes()
        writeNodes()
        writeLines()
        onView(changed)
        frame(gpu, current => {
          current.pass({target: scene, clear: true}, pass => {
            pass.draw(ground)
            pass.draw(plates, {instances: slabs.count})
            pass.draw(spheres, {instances: beads.count})
            if (strips.count) pass.draw(lines, {instances: strips.count})
            pass.draw(halos, {instances: beads.count})
          })
          current.pass(glow, bright)
          current.pass(across, horizontal)
          current.pass(glow, vertical)
          current.pass(stage, finish)
        })
      },
      settled: () => gpu.settled(),
      dispose() {
        cleanup()
        leave()
      },
    }
  } catch (error) {
    cleanup()
    throw error
  }
}
