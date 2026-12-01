import {prepareShader} from "@vgpu/wgsl/prepare"
import {draw, effect, frame, geometry, sampler, surface, target, uniforms, type Gpu} from "vgpu"
import type {IslandRenderer} from "../canvas_island"
import {pageDevice, release} from "../value_cards/shared_device"
import {fieldCamera, rayThrough} from "./camera"
import {
  HEIGHT, burstOrigin, chainPosition, convergencePoint, frontierIndices, intakePoint, nextTime, nodeAtRay, nodeScale, outputSign, palette, project, STILL_TIME,
  type FeedingChain, type Sign, type FieldCamera, type FieldNode, type FieldState, type Theme, type Vec3,
} from "./model"
import * as shaders from "./shaders"

export type ChainFieldRenderer = IslandRenderer & {
  nodeAt(u: number, v: number): FieldNode | null
  setHovered(id: string | undefined): void
  setHoveredChain(lane: number | undefined): void
  nodeAnchor(id: string): {u: number; v: number} | undefined
  setState(state: FieldState): void
  burst(id: string, sign: 1 | -1): void
  setTheme(theme: Theme): void
  setCalm(calm: boolean): void
}

const STRANDS = 5
const CURVE_STEPS = 20
const BRIDGE_STEPS = 10
// HomeWorkbench allows five seeded nodes plus six authored nodes.
const MAX_ACTIVE = 11
const CONVERGE_STEPS = 28
const FEEDERS = 2
const MAX_HOUSINGS = MAX_ACTIVE * 3
const MAX_CONDUITS = MAX_HOUSINGS * STRANDS * CURVE_STEPS
  + (MAX_HOUSINGS - 3) * 3 * BRIDGE_STEPS + FEEDERS * 3 * CONVERGE_STEPS
const MAX_BURSTS = 6
const MAX_GLYPHS = 3 * 7 + FEEDERS * 4 + MAX_BURSTS * 8
export const capacity = {housings: MAX_HOUSINGS, conduits: MAX_CONDUITS, glyphs: MAX_GLYPHS}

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
      data.set(values, count * stride)
      count++
    },
    upload() {
      if (count) mesh.write(data.subarray(0, count * stride))
    },
  }
}

type InstanceWriter = {append(...values: number[]): void}

export function writeChainGeometry(
  activeNodes: readonly FieldNode[], feedingChains: readonly FeedingChain[], terminalEffect: Sign, colours: ReturnType<typeof palette>, body: InstanceWriter, paths: InstanceWriter,
) {
  function tintOf(tag: string): Vec3 {
    switch (tag.toLowerCase()) {
      case "risk": return colours.minus
      case "hype": return colours.hype
      case "event": return colours.event
      case "signal": return colours.signal
      default: return colours.plus
    }
  }

  // Draw the two distant chains first. The nearer rails can then cover them at crossings.
  const mutedTint = colours.minus.map((v, i) => v * 0.35 + colours.ground[i]! * 0.65) as Vec3
  const terminal = chainPosition(activeNodes.length - 1, activeNodes.length, 0)
  for (const chain of feedingChains) {
    const {lane, impact, nodes} = chain
    const colour: Vec3 = impact === 0 ? mutedTint : impact > 0 ? colours.plus : colours.minus
    const strength = Math.sqrt(Math.abs(impact) / (lane === 1 ? 12 : 10))
    const width = 0.28 + 0.72 * strength
    const source = chainPosition(nodes.length - 1, nodes.length, lane)
    for (const strand of [-1, 0, 1]) {
      let a = source
      for (let step = 1; step <= CONVERGE_STEPS; step++) {
        const t = step / CONVERGE_STEPS
        const b = convergencePoint(source, terminal, lane, strand, t)
        paths.append(...a, (step - 1) / CONVERGE_STEPS, ...b, t, ...colour,
          (strand === 0 ? 0.056 : 0.024) * width, lane, activeNodes.length - 1, strength, impact === 0 ? 3 : 2)
        a = b
      }
    }
  }
  const lanes = [activeNodes, ...feedingChains.map(chain => chain.nodes)]
  for (let lane = lanes.length - 1; lane >= 0; lane--) {
    const nodes = lanes[lane]!
    const count = nodes.length
    for (let i = 0; i < count; i++) {
      const node = nodes[i]!
      const p = chainPosition(i, count, lane)
      const scale = nodeScale(i, count, lane)
      const drag = node.polarity === "bearish" || node.polarity === "risk_cap" || (lane > 0 && node.polarity === "noise")
      const dimmed = drag && node.subtracted
      const tint = dimmed ? mutedTint : drag ? colours.minus : tintOf(node.tag)
      const nodeColour = dimmed ? mutedTint : node.subtracted ? colours.minus : tint
      const isTerminal = lane === 0 && i === count - 1
      const sign = isTerminal ? terminalEffect : outputSign(node)
      body.append(...p, scale, ...nodeColour, dimmed ? 0 : 1, lane, i, sign, Number(isTerminal))
      for (let strand = 0; strand < STRANDS; strand++) {
        let a = intakePoint(p, strand, 0, lane)
        for (let step = 1; step <= CURVE_STEPS; step++) {
          const t = step / CURVE_STEPS
          const b = intakePoint(p, strand, t, lane)
          paths.append(...a, (step - 1) / CURVE_STEPS, ...b, t, ...tint, strand === 2 ? 0.031 : 0.014, lane, i, (strand - 2) * 0.13, dimmed ? 3 : 0)
          a = b
        }
      }
      if (i + 1 === count) continue
      const next = chainPosition(i + 1, count, lane)
      for (const offset of [-0.22, 0, 0.22]) {
        const rail = (t: number): Vec3 => [
          p[0] + (next[0] - p[0]) * t,
          p[1] + (next[1] - p[1]) * t - 0.14 * Math.sin(t * Math.PI),
          p[2] + (next[2] - p[2]) * t + offset * scale,
        ]
        let a = rail(0)
        for (let step = 1; step <= BRIDGE_STEPS; step++) {
          const t = step / BRIDGE_STEPS
          const b = rail(t)
          paths.append(...a, (step - 1) / BRIDGE_STEPS, ...b, t, ...nodeColour, offset ? 0.025 : 0.055, lane, i + 1, 0, dimmed ? 3 : 1)
          a = b
        }
      }
    }
  }
}

type Burst = {id: string; sign: Sign; born: number}

export function writeOutletGeometry(activeNodes: readonly FieldNode[], terminalEffect: Sign, bursts: readonly Burst[], marks: InstanceWriter, feedingChains: readonly FeedingChain[] = []) {
  function outlet(index: number, sign: number, born: number, strength: number, countInLane = activeNodes.length, lane = 0) {
    const origin = chainPosition(index, countInLane, lane)
    const scale = nodeScale(index, countInLane, lane)
    const negative = sign < 0
    origin[1] += (negative ? 0.98 : 0.79) * scale
    origin[0] += sign * 0.38 * scale
    origin[2] += (negative ? 0.38 : 0.18) * scale
    const burst = born >= 0
    const count = burst ? 7 : strength
    for (let k = 0; k < count; k++) {
      const fan = (k % 3 - 1) * (burst ? 0.18 : 0.1)
      const velocity: Vec3 = [
        negative ? -0.48 + 2 * fan : 0.48 + fan,
        negative ? 0.98 + 0.10 * (k % 3) : 0.82 + 0.14 * (k % 2),
        (negative ? 0.36 : -0.45) + (k % 4 - 1) * 0.19,
      ]
      const phase = (k / count + index * 0.19) % 1
      const size = scale * (burst ? 0.21 : 0.235) * (negative ? 1.22 : 1) * (1 - (k % 3) * 0.12)
      marks.append(...origin, sign, ...velocity, 0, phase, born, size, 0)
    }
    marks.append(...origin, sign, sign * 0.28, 0.65, 0.05, 0, index * 0.23, born, 0.26 * scale, 1)
  }

  for (const i of frontierIndices(activeNodes.length)) {
    const node = activeNodes[i]!
    const sign = i === activeNodes.length - 1 ? terminalEffect : outputSign(node)
    outlet(i, sign, -1, i === activeNodes.length - 1 || sign < 0 || node.tag === "prior" ? 6 : 3)
  }
  for (const chain of feedingChains) {
    if (chain.nodes.length && chain.impact !== 0) {
      outlet(chain.nodes.length - 1, Math.sign(chain.impact), -1, 3, chain.nodes.length, chain.lane)
    }
  }
  for (const burst of bursts) {
    const i = activeNodes.findIndex(n => n.id === burst.id)
    if (i >= 0) {
      const index = burstOrigin(i, activeNodes.length)
      outlet(index, index === activeNodes.length - 1 ? terminalEffect : burst.sign, burst.born, 7)
    }
  }
}

export async function createChainFieldRenderer(
  canvas: HTMLCanvasElement, size: readonly [number, number], onDeviceLost: () => void,
  camera: FieldCamera, state: FieldState, theme: Theme, calm: boolean,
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
    return await build(shared.gpu, canvas, size, camera, state, theme, calm, leave)
  } catch (error) {
    leave()
    throw error
  }
}

async function build(
  gpu: Gpu, canvas: HTMLCanvasElement, size: readonly [number, number], view: FieldCamera,
  state: FieldState, theme: Theme, calm: boolean, leave: () => void,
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
    const scene = own(target(gpu, {size, format: "rgba16float", depth: true, msaa: true, label: "chain-field.scene"}))
    const glow = own(target(gpu, {size: quarter(...size), label: "chain-field.highlights"}))
    const across = own(target(gpu, {size: quarter(...size), label: "chain-field.horizontal"}))
    const linear = sampler(gpu, {minFilter: "linear", magFilter: "linear"})
    let camera = fieldCamera(view, size[0] / size[1])
    let previousView = {...view}
    let colours = palette(theme)
    const fieldValues = {
      viewProjection: camera.matrix, eye: camera.eye, time: STILL_TIME, right: camera.right, light: Number(theme === "light"),
      up: camera.up, aspect: camera.aspect, ground: colours.ground, flow: 0.32, plus: colours.plus, flashIndex: -1,
      minus: colours.minus, flashTime: 10, hoveredLane: -1, hoveredIndex: -1, hoveredChain: -1, selectedChain: state.selectedChain,
    }
    const field = own(uniforms(gpu, fieldValues))
    const body = instances(gpu, "housings", MAX_HOUSINGS, ["body", "tint", "info"])
    const paths = instances(gpu, "conductors", MAX_CONDUITS, ["start", "end", "colour", "info"])
    const marks = instances(gpu, "outlets", MAX_GLYPHS, ["origin", "flight", "timing"])
    for (const each of [body, paths, marks]) own(each.mesh)
    const scenePart = (name: "backdrop" | "housing" | "conduits" | "emissions") => ({
      shader: prepareShader(shaders[name], `chain_field_${name}.wgsl`), set: {field}, label: `chain-field.${name}`,
    })
    const ground = own(draw(gpu, {...scenePart("backdrop"), depth: false, vertices: 3}))
    const shell = own(draw(gpu, {...scenePart("housing"), geometry: body.mesh, vertices: shaders.HOUSING_VERTICES}))
    const translucent = {depth: {write: false}, blend: "alpha", vertices: 6} as const
    const conductors = own(draw(gpu, {...scenePart("conduits"), geometry: paths.mesh, ...translucent}))
    const glyphs = own(draw(gpu, {...scenePart("emissions"), geometry: marks.mesh, ...translucent}))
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
      ...[ground, shell, conductors, glyphs].map(pass => pass.compile(scene)),
      bright.compile(glow), horizontal.compile(across), vertical.compile(glow), finish.compile(stage),
    ])

    let time = STILL_TIME
    let activeNodes = state.nodes.slice(0, MAX_ACTIVE)
    let previousTime: number | undefined
    let hoveredLane = -1
    let hoveredIndex = -1
    let hoveredChain = -1
    let flashId = ""
    let flashedAt = -Infinity
    let bursts: Burst[] = []

    function writeOutlets() {
      marks.reset()
      writeOutletGeometry(activeNodes, state.terminalEffect, bursts, marks, state.feedingChains)
      marks.upload()
    }

    function writeScene() {
      body.reset()
      paths.reset()
      writeChainGeometry(activeNodes, state.feedingChains, state.terminalEffect, colours, body, paths)
      body.upload()
      paths.upload()
      writeOutlets()
      fieldValues.flow = 0.32 + 0.018 * Math.log1p(Math.max(0, state.publicCount))
    }

    function locate(id: string | undefined) {
      for (const nodes of [activeNodes, ...state.feedingChains.map(chain => chain.nodes)]) {
        const index = nodes.findIndex(node => node.id === id)
        if (index >= 0) return {index, count: nodes.length, lane: nodes[index]!.lane}
      }
    }

    writeScene()
    return {
      nodeAt(u, v) {
        return nodeAtRay(camera.eye, rayThrough(camera, u, v), activeNodes, state.feedingChains)
      },
      setHovered(id) {
        const hit = locate(id)
        hoveredLane = hit?.lane ?? -1
        hoveredIndex = hit?.index ?? -1
      },
      setHoveredChain(lane) { hoveredChain = lane ?? -1 },
      nodeAnchor(id) {
        const hit = locate(id)
        if (!hit) return
        const {index, count, lane} = hit
        const roof = chainPosition(index, count, lane)
        roof[1] += HEIGHT * nodeScale(index, count, lane)
        return project(camera.matrix, roof)
      },
      setState(next) {
        if (next === state) return
        if (next.perspective !== state.perspective) bursts = []
        fieldValues.selectedChain = next.selectedChain
        state = next
        activeNodes = state.nodes.slice(0, MAX_ACTIVE)
        writeScene()
      },
      burst(id, sign) {
        flashId = id
        flashedAt = time
        bursts = [...bursts.filter(b => !calm && time - b.born < 1.18), {id, sign, born: calm ? time - 0.4 : time}].slice(-MAX_BURSTS)
        writeOutlets()
      },
      setTheme(next) {
        if (next === theme) return
        theme = next
        colours = palette(theme)
        Object.assign(fieldValues, {ground: colours.ground, plus: colours.plus, minus: colours.minus, light: Number(theme === "light")})
        paper.set({light: fieldValues.light})
        writeScene()
      },
      setCalm(next) {
        if (calm === next) return
        calm = next
        previousTime = undefined
        bursts = []
        flashedAt = -Infinity
        if (calm) time = STILL_TIME
        writeOutlets()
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
        return !calm
      },
      present() {
        const aspect = stage.size[0] / stage.size[1]
        if (aspect !== camera.aspect || view.yaw !== previousView.yaw || view.pitch !== previousView.pitch || view.distance !== previousView.distance) {
          camera = fieldCamera(view, aspect)
          previousView = {...view}
        }
        Object.assign(fieldValues, {
          viewProjection: camera.matrix, right: camera.right, up: camera.up, eye: camera.eye, aspect, time,
          hoveredLane, hoveredIndex, hoveredChain,
          flashIndex: activeNodes.findIndex(n => n.id === flashId),
          flashTime: Math.min(10, Math.max(0, time - flashedAt)),
        })
        field.set(fieldValues)
        frame(gpu, current => {
          current.pass({target: scene, clear: true}, pass => {
            pass.draw(ground)
            pass.draw(shell, {instances: body.count})
            pass.draw(conductors, {instances: paths.count})
            if (marks.count) pass.draw(glyphs, {instances: marks.count})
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
