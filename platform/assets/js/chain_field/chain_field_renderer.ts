import {prepareShader} from "@vgpu/wgsl/prepare"
import {draw, effect, frame, geometry, sampler, surface, target, uniforms, type Gpu} from "vgpu"
import type {IslandRenderer} from "../canvas_island"
import {pageDevice, release} from "../value_cards/shared_device"
import {fieldCamera, fitDistance, type FieldCamera} from "./camera"
import {
  bezier, nextTime, nodeAt, project, screenRadius, STILL_TIME,
  type Inks, type Live, type LiveLink, type LiveNode, type SceneLink, type Vec3,
} from "./model"
import * as shaders from "./shaders"

export type Anchor = {u: number; v: number}
export type ChainFieldRenderer = IslandRenderer & {
  nodeAt(u: number, v: number): LiveNode | undefined
  /** Where a node's ring tops out, in 0..1 of the canvas. */
  nodeAnchor(id: string): Anchor | undefined
  /** Where the time axis ends, in 0..1 of the canvas. */
  axisAnchor(): Anchor
  setInks(inks: Inks, light: boolean): void
  setCalm(calm: boolean): void
}

const NODES = 128
const LINKS = 256
const AXES = 16
const TICK = 0.16

// Line widths in page pixels, and how strongly each kind of link is drawn at rest.
const WIDTH: Record<SceneLink["kind"], number> = {mesh: 1.3, ghost: 1.1, feed: 1.3, rail: 2.2, merge: 0.8}
const ALPHA: Record<SceneLink["kind"], number> = {mesh: 0.8, ghost: 0.45, feed: 0.75, rail: 0.85, merge: 0.9}
const STYLE = {lake: 0, ghost: 1, lit: 2, dim: 3, terminal: 4}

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

const styleOf = ({spec}: LiveNode) =>
  spec.kind === "lake" ? STYLE.lake : spec.kind === "ghost" ? STYLE.ghost
    : spec.terminal ? STYLE.terminal : spec.powered ? STYLE.lit : STYLE.dim

export async function createChainFieldRenderer(
  canvas: HTMLCanvasElement, size: readonly [number, number], onDeviceLost: () => void,
  live: Live, inks: Inks, light: boolean, calm: boolean, onView: () => void,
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
    return await build(shared.gpu, canvas, size, live, inks, light, calm, onView, leave)
  } catch (error) {
    leave()
    throw error
  }
}

async function build(
  gpu: Gpu, canvas: HTMLCanvasElement, size: readonly [number, number], live: Live,
  inks: Inks, light: boolean, calm: boolean, onView: () => void, leave: () => void,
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

    // Turned away from its resting view the network needs more room, so the camera steps
    // back just far enough to keep all of it in frame.
    const viewOf = (aspect: number) => {
      const {look, axis, nodes} = live.scene
      const points = [axis.origin, axis.x, axis.y, axis.z, ...nodes.map(node => node.p)]
      const yaw = live.camera.yaw + look.sway * live.camera.sway
      const {pitch} = live.camera
      const room = fitDistance(points, yaw, pitch, aspect) / fitDistance(points, look.yaw, look.pitch, aspect)
      return {yaw, pitch, distance: look.distance * Math.max(1, room)}
    }
    let camera: FieldCamera = fieldCamera(viewOf(size[0] / size[1]), size[0] / size[1])
    const fieldValues = {
      viewProjection: camera.matrix, eye: camera.eye, focal: camera.focal, right: camera.right, light: Number(light),
      up: camera.up, calm: Number(calm), ground: inks.ground, pixel: 1, lift: inks.lift, curve: live.scene.look.curve,
      viewport: [size[0], size[1]] as [number, number], fogNear: 0, fogFar: 1,
    }
    const field = own(uniforms(gpu, fieldValues))
    const marks = instances(gpu, "nodes", NODES, ["body", "tint", "live"])
    const strips = instances(gpu, "links", LINKS, ["a", "b", "form", "tint", "motion"])
    const axes = instances(gpu, "axes", AXES, ["a", "b", "form", "tint", "motion"])
    const beads = instances(gpu, "dots", LINKS, ["body", "tint"])
    for (const each of [marks, strips, axes, beads]) own(each.mesh)
    const part = (name: "backdrop" | "discs" | "links" | "rings" | "dots") => ({
      shader: prepareShader(shaders[name], `chain_field_${name}.wgsl`), set: {field}, label: `chain-field.${name}`,
    })
    const translucent = {depth: {write: false}, blend: "alpha"} as const
    const ground = own(draw(gpu, {...part("backdrop"), depth: false, vertices: 3}))
    const discs = own(draw(gpu, {...part("discs"), geometry: marks.mesh, vertices: 6}))
    const axisLines = own(draw(gpu, {...part("links"), geometry: axes.mesh, ...translucent, vertices: shaders.SEGMENTS * 6}))
    const links = own(draw(gpu, {...part("links"), geometry: strips.mesh, ...translucent, vertices: shaders.SEGMENTS * 6}))
    const rings = own(draw(gpu, {...part("rings"), geometry: marks.mesh, ...translucent, vertices: 6}))
    const dots = own(draw(gpu, {...part("dots"), geometry: beads.mesh, depth: {write: false}, blend: "premultiplied", vertices: 6}))
    const paper = own(uniforms(gpu, {light: fieldValues.light}))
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
      ...[ground, discs, axisLines, links, rings, dots].map(pass => pass.compile(scene)),
      bright.compile(glow), horizontal.compile(across), vertical.compile(glow), finish.compile(stage),
    ])

    let time = STILL_TIME
    let previousTime: number | undefined
    let previousView = ""

    const writeNodes = () => {
      marks.reset()
      for (const node of live.nodes) {
        marks.append(node.x, node.y, node.z, node.r, ...inks[node.spec.ink], styleOf(node), node.presence, node.charge, node.focus, node.flash)
      }
      marks.upload()
    }

    const writeLink = (link: LiveLink) => {
      const {spec, from, to} = link
      const comet = (spec.kind === "rail" || spec.kind === "merge") && link.head > 0 && link.head < 1 ? link.head : -1
      const width = spec.kind === "merge" ? WIDTH.merge + 2.4 * spec.strength : WIDTH[spec.kind]
      const dashed = spec.kind === "ghost" || !spec.powered
      const alpha = spec.powered || spec.kind === "ghost" ? ALPHA[spec.kind] : 0.35
      strips.append(
        from.x, from.y, from.z, from.r, to.x, to.y, to.z, to.r,
        width, Number(dashed), from.presence, to.presence,
        ...inks[spec.ink], alpha, comet, link.heat, 0, 0,
      )
      if ((spec.kind === "mesh" || spec.kind === "feed") && link.head > 0 && link.head < 1) {
        const at = bezier([from.x, from.y, from.z], [to.x, to.y, to.z], live.scene.look.curve, link.head)
        const ends = Math.min(1, link.head * 8, (1 - link.head) * 8) * Math.min(from.presence, to.presence)
        const ink = spec.kind === "mesh" ? inks.lit : inks[spec.ink]
        beads.append(...at, spec.kind === "mesh" ? 1.8 : 2.6, ...ink, (spec.kind === "mesh" ? 0.8 : 1) * ends)
      }
    }

    const writeLinks = () => {
      strips.reset()
      beads.reset()
      for (const link of live.links) writeLink(link)
      strips.upload()
      beads.upload()
    }

    const writeAxes = () => {
      const {origin, x, y, z, ticks} = live.scene.axis
      const line = (a: Vec3, b: Vec3) =>
        axes.append(...a, 0, ...b, 0, 1, 0, 1, 1, ...inks.ghost, 0.6, -1, 0, 0, 0)
      axes.reset()
      for (const end of [x, y, z]) line(origin, end)
      for (const tick of ticks) line(tick, [tick[0], tick[1] - TICK, tick[2]])
      axes.upload()
    }

    const anchor = (p: Vec3, lift = 0): Anchor => {
      const at = project(camera.matrix, p)
      return {u: at.u, v: at.v - lift / Math.max(1, canvas.clientHeight)}
    }

    return {
      nodeAt(u, v) {
        return nodeAt(camera.matrix, camera.focal, live.nodes, u, v, canvas.clientWidth, canvas.clientHeight)
      },
      nodeAnchor(id) {
        const node = live.nodes.find(each => each.spec.id === id)
        if (!node) return
        const w = project(camera.matrix, [node.x, node.y, node.z]).w
        return anchor([node.x, node.y, node.z], screenRadius(node.r, w, camera.focal, canvas.clientHeight))
      },
      axisAnchor() {
        return anchor(live.scene.axis.x)
      },
      setInks(next, nextLight) {
        inks = next
        Object.assign(fieldValues, {ground: inks.ground, lift: inks.lift, light: Number(nextLight)})
        paper.set({light: fieldValues.light})
      },
      setCalm(next) {
        if (calm === next) return
        calm = next
        previousTime = undefined
        fieldValues.calm = Number(calm)
        if (calm) time = STILL_TIME
      },
      resize(w, h) {
        stage.resize([w, h])
        scene.resize([w, h])
        glow.resize(quarter(w, h))
        across.resize(quarter(w, h))
        horizontal.set({kernel: {stride: [1 / glow.size[0], 0]}})
        vertical.set({kernel: {stride: [0, 1 / glow.size[1]]}})
      },
      step() {
        const now = performance.now() / 1000
        time = nextTime(time, previousTime === undefined ? 0 : now - previousTime, calm)
        previousTime = now
        live.seek(time)
        return !calm
      },
      present() {
        const [width, height] = stage.size
        const view = viewOf(width / height)
        const key = `${view.yaw} ${view.pitch} ${view.distance} ${width} ${height}`
        if (key !== previousView) {
          camera = fieldCamera(view, width / height)
          previousView = key
          onView()
        }
        Object.assign(fieldValues, {
          viewProjection: camera.matrix, eye: camera.eye, focal: camera.focal, right: camera.right, up: camera.up,
          pixel: width / Math.max(1, canvas.clientWidth), curve: live.scene.look.curve, viewport: [width, height],
          fogNear: view.distance - 3.5, fogFar: view.distance + 4.5,
        })
        field.set(fieldValues)
        writeNodes()
        writeLinks()
        writeAxes()
        frame(gpu, current => {
          current.pass({target: scene, clear: true}, pass => {
            pass.draw(ground)
            pass.draw(discs, {instances: marks.count})
            pass.draw(axisLines, {instances: axes.count})
            pass.draw(links, {instances: strips.count})
            pass.draw(rings, {instances: marks.count})
            if (beads.count) pass.draw(dots, {instances: beads.count})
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
