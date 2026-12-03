import {prepareShader} from "@vgpu/wgsl/prepare"
import {draw, effect, frame, geometry, sampler, surface, target, uniforms, type Gpu} from "vgpu"
import type {IslandRenderer} from "../canvas_island"
import {pageDevice, release} from "../value_cards/shared_device"
import {fieldCamera, fitDistance, type FieldCamera} from "./camera"
import {
  cubic, cursorOf, framePoints, lerp3, linkControls, nextTime, nodeAt, project, screenRadius, smoothPieces, STILL_TIME,
  type Inks, type Live, type LiveLink, type LiveNode, type SceneLink, type Vec3,
} from "./model"
import * as shaders from "./shaders"

export type Anchor = {u: number; v: number}
export type ChainFieldRenderer = IslandRenderer & {
  replay(): void
  nodeAt(u: number, v: number): LiveNode | undefined
  /** Where a node's ring tops out, in 0..1 of the canvas. */
  nodeAnchor(id: string): Anchor | undefined
  /** Where each date tick ends below the axis, in 0..1 of the canvas. */
  tickAnchors(): Anchor[]
  setInks(inks: Inks, light: boolean): void
  setCalm(calm: boolean): void
}

const NODES = 128
const LINKS = 512
const AXES = 16
const BEADS = 128

// Line widths in page pixels, and how strongly each kind of line is drawn at rest.
const WIDTH: Record<SceneLink["kind"] | "series", number> = {rail: 2.2, read: 1.1, merge: 0.8, series: 2}
const ALPHA: Record<SceneLink["kind"] | "series", number> = {rail: 0.85, read: 0.7, merge: 0.9, series: 0.75}
// A disagreed line stays in its ink, dashed and fainter.
const OFF = 0.72
const STYLE = {event: 0, disagreed: 1, conclusion: 2, series: 3, output: 4}

const STRIP = ["a", "c", "d", "b", "form", "tint", "motion"]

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
  !spec.powered ? STYLE.disagreed : spec.terminal ? STYLE.conclusion : STYLE[spec.kind]

// The point on a series' line at world x, along the piece that spans it.
function pointAtX(pieces: readonly [Vec3, Vec3, Vec3, Vec3][], x: number): Vec3 | undefined {
  const piece = pieces.find(([a, , , b]) => x >= a[0] && x <= b[0])
  if (!piece) return
  const span = piece[3][0] - piece[0][0]
  return cubic(piece, span > 0 ? (x - piece[0][0]) / span : 0)
}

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
      up: camera.up, calm: Number(calm), ground: inks.ground, pixel: 1, lift: inks.lift, cursor: cursorOf(live.scene, live.sweep),
      viewport: [size[0], size[1]] as [number, number], fogNear: 0, fogFar: 1,
    }
    const field = own(uniforms(gpu, fieldValues))
    const marks = instances(gpu, "nodes", NODES, ["body", "tint", "live"])
    const strips = instances(gpu, "links", LINKS, STRIP)
    const axes = instances(gpu, "axes", AXES, STRIP)
    const beads = instances(gpu, "dots", BEADS, ["body", "tint"])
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

    let time = calm ? STILL_TIME : 0
    let previousTime: number | undefined
    let previousView = ""

    const writeNodes = () => {
      marks.reset()
      for (const node of live.nodes) {
        marks.append(node.x, node.y, node.z, node.r, ...inks[node.spec.ink], styleOf(node), node.presence, node.charge, node.focus, node.flash)
      }
      marks.upload()
    }

    // How far into the sweep's run a bead may show: it fades in as the sweep leaves and out as it lands.
    const sweepShows = () => {
      const {at} = live.sweep
      return at > 0 && at < 1 ? Math.min(1, at * 25, (1 - at) * 25) : 0
    }

    const writeLink = (link: LiveLink) => {
      const {spec, from, to} = link
      const a: Vec3 = [from.x, from.y, from.z]
      const b: Vec3 = [to.x, to.y, to.z]
      const [c, d] = linkControls(a, b, live.scene.camera.curve)
      const travelling = link.head > 0 && link.head < 1
      const width = spec.kind === "merge" ? WIDTH.merge + 2.4 * spec.strength
        : spec.kind === "read" ? WIDTH.read + 0.8 * spec.strength : WIDTH.rail
      const heat = Math.max(link.heat, 0.6 * Math.min(from.focus, to.focus))
      strips.append(
        ...a, from.r, ...c, 0, ...d, 0, ...b, to.r,
        width, Number(!spec.powered), from.presence, to.presence,
        ...inks[spec.ink], spec.powered ? ALPHA[spec.kind] : OFF,
        travelling ? link.head : -1, heat, 0, 0,
      )
      if (spec.kind !== "rail" && spec.powered && travelling) {
        const ends = Math.min(1, link.head * 8, (1 - link.head) * 8) * Math.min(from.presence, to.presence)
        beads.append(...cubic([a, c, d, b], link.head), 2.6, ...inks[spec.ink], ends)
      }
    }

    const writeSeries = (node: LiveNode, cursor: number, shows: number) => {
      if (node.spec.kind !== "series" || node.path.length < 2) return
      const pieces = smoothPieces(node.path)
      const {powered, ink} = node.spec
      const width = WIDTH.series * (1 + 0.5 * node.focus)
      const alpha = powered ? ALPHA.series : OFF
      pieces.forEach(([a, c, d, b], k) => strips.append(
        ...a, 0, ...c, 0, ...d, 0, ...b, k === pieces.length - 1 ? node.r : 0,
        width, Number(!powered), node.presence, node.presence,
        ...inks[ink], alpha,
        -1, 0.8 * node.focus, node.trail, node.flash,
      ))
      const at = shows * node.trail > 0 ? pointAtX(pieces, cursor) : undefined
      if (at) beads.append(...at, 2.6, ...inks[ink], shows * node.trail * node.presence)
    }

    const writeLines = (cursor: number) => {
      strips.reset()
      beads.reset()
      const shows = sweepShows()
      for (const node of live.nodes) writeSeries(node, cursor, shows)
      for (const link of live.links) writeLink(link)
      if (shows > 0) {
        const {origin} = live.scene.axis
        beads.append(cursor, origin[1], origin[2], 2, ...inks.lit, 0.9 * shows)
      }
      strips.upload()
      beads.upload()
    }

    const writeAxes = (cursor: number) => {
      const {origin, x, y, z, tick, ticks} = live.scene.axis
      const line = (a: Vec3, b: Vec3, color = inks.axis, opacity = 0.75) => axes.append(
        ...a, 0, ...lerp3(a, b, 1 / 3), 0, ...lerp3(a, b, 2 / 3), 0, ...b, 0,
        1, 0, 1, 1, ...color, opacity, -1, 0, 0, 0,
      )
      axes.reset()
      for (const end of [x, y, z]) line(origin, end)
      for (const {p} of ticks) line(p, [p[0], p[1] - tick, p[2]])
      const show = sweepShows()
      if (show > 0) {
        const top = Math.max(...live.nodes.map(node => node.y + node.r))
        line([cursor, origin[1], origin[2]], [cursor, top, origin[2]], inks.lit, 0.38 * show)
      }
      axes.upload()
    }

    const anchor = (p: Vec3, lift = 0): Anchor => {
      const at = project(camera.matrix, p)
      return {u: at.u, v: at.v - lift / Math.max(1, canvas.clientHeight)}
    }

    return {
      replay() {
        if (calm) return
        time = 0
        previousTime = undefined
      },
      nodeAt(u, v) {
        return nodeAt(camera.matrix, camera.focal, live.nodes, u, v, canvas.clientWidth, canvas.clientHeight)
      },
      nodeAnchor(id) {
        const node = live.nodes.find(each => each.spec.id === id)
        if (!node) return
        const w = project(camera.matrix, [node.x, node.y, node.z]).w
        return anchor([node.x, node.y, node.z], screenRadius(node.r, w, camera.focal, canvas.clientHeight))
      },
      tickAnchors() {
        const {tick, ticks} = live.scene.axis
        return ticks.map(({p}) => anchor([p[0], p[1] - tick, p[2]]))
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
        const playing = !calm && time < STILL_TIME
        time = Math.min(STILL_TIME, nextTime(time, previousTime === undefined ? 0 : now - previousTime, calm))
        previousTime = now
        live.seek(time)
        return playing
      },
      present() {
        const [width, height] = stage.size
        const view = viewOf(width / height)
        const key = `${view.yaw} ${view.pitch} ${view.distance} ${view.target.join(" ")} ${width} ${height}`
        if (key !== previousView) {
          camera = fieldCamera(view, width / height)
          previousView = key
          onView()
        }
        const cursor = cursorOf(live.scene, live.sweep)
        Object.assign(fieldValues, {
          viewProjection: camera.matrix, eye: camera.eye, focal: camera.focal, right: camera.right, up: camera.up,
          pixel: width / Math.max(1, canvas.clientWidth), cursor, viewport: [width, height],
          fogNear: view.distance - 3.5, fogFar: view.distance + 4.5,
        })
        field.set(fieldValues)
        writeNodes()
        writeLines(cursor)
        writeAxes(cursor)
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
