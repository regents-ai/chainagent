/**
 * Draws the chain's picture with WebGPU through vgpu: one instanced draw of flat
 * shapes, each five vec4s from the view (view.ts), in the order the view lists
 * them. A shape is a filled four-sided sheet, a line, or a small mark (a disc, a
 * diamond, a tile or an arrowhead), each edged to the device pixel so it stays
 * sharp without a blur. Every colour comes from the page (chain_graph.ts).
 *
 * It draws a frame only when the island asks, which is when something changed or
 * is on its way; it never runs a loop of its own. After each frame it hands the
 * words their places from the same numbers, so they never lag the picture.
 *
 * Loaded only once the picture is really going to be drawn.
 */
import {prepareShader} from "@vgpu/wgsl/prepare"
import {draw, frame, init, storage, surface, type StorageBuffer} from "vgpu"

import type {IslandRenderer} from "../canvas_island"
import {FLOATS, type Frame, type GraphView, type Palette} from "./view"

export type ChainGraphRenderer = IslandRenderer & {
  /** What to draw, in what colours, and who places the words after each frame. */
  show(view: GraphView, palette: () => Palette, placed: (frame: Frame, width: number, height: number) => void): void
}

export const graphWgsl = /* wgsl */ `
struct View {
  // The drawing's width and height in device px, device px per CSS px, unused.
  size: vec4f,
}

// a, b: a sheet's four corners in drawing order; a line's ends, then its width and
// dash; a mark's middle, then its kind, radius, stroke and turn. All in CSS px.
// colour: the stroke, already multiplied by its opacity. fill: the inside, the same.
// what: what it is (0 a sheet, 1 a line, 2 a mark), and 1 when its stroke is dashed.
struct Shape {
  a: vec4f,
  b: vec4f,
  colour: vec4f,
  fill: vec4f,
  what: vec4f,
}

@group(0) @binding(0) var<uniform> view: View;
@group(0) @binding(1) var<storage, read> shapes: array<Shape>;

struct Out {
  @builtin(position) position: vec4f,
  @location(0) local: vec2f,
  @location(1) @interpolate(flat) index: u32,
}

@vertex fn vs_main(@builtin(vertex_index) vertex: u32, @builtin(instance_index) i: u32) -> Out {
  let s = shapes[i];
  let kind = u32(s.what.x);
  let corner = vec2f(f32(vertex & 1u), f32(vertex >> 1u));
  var p = vec2f(0.0);
  var local = vec2f(0.0);
  if (kind == 0u) {
    var corners = array<vec2f, 4>(s.a.xy, s.a.zw, s.b.xy, s.b.zw);
    p = corners[vertex];
  } else if (kind == 1u) {
    // A line's own frame: along it from its start, and across it from its middle,
    // one CSS px past each edge for the edge's softening.
    let span = max(distance(s.a.xy, s.a.zw), 0.0001);
    let along = (s.a.zw - s.a.xy) / span;
    let across = vec2f(-along.y, along.x);
    let half = s.b.x * 0.5 + 1.0;
    local = vec2f(mix(-1.0, span + 1.0, corner.x), mix(-half, half, corner.y));
    p = s.a.xy + along * local.x + across * local.y;
  } else {
    let reach = s.b.y + 1.5;
    local = (corner * 2.0 - 1.0) * reach;
    p = s.a.xy + local;
  }
  let px = p * view.size.z;
  var out: Out;
  out.position = vec4f(px.x / view.size.x * 2.0 - 1.0, 1.0 - px.y / view.size.y * 2.0, 0.0, 1.0);
  out.local = local;
  out.index = i;
  return out;
}

// How much of a pixel a shape covers, from its signed distance in CSS px (inside below 0).
fn cover(d: f32) -> f32 {
  return clamp(0.5 - d * view.size.z, 0.0, 1.0);
}

// The signed distance to a mark's outline, in CSS px.
fn mark(kind: u32, p: vec2f, r: f32, turn: f32) -> f32 {
  if (kind == 0u) {
    return length(p) - r;
  }
  if (kind == 1u) {
    return (abs(p.x) + abs(p.y) - r) * 0.70710678;
  }
  if (kind == 2u) {
    let q = abs(p) - vec2f(r);
    return length(max(q, vec2f(0.0))) + min(max(q.x, q.y), 0.0);
  }
  // An arrowhead pointing along its turn: its tip r ahead of its middle, its base r behind.
  let c = cos(turn);
  let s = sin(turn);
  let q = vec2f(c * p.x + s * p.y, -s * p.x + c * p.y);
  let side = normalize(vec2f(0.75, 2.0));
  let tip = vec2f(r, 0.0);
  return max(-r - q.x, max(dot(q - tip, side), dot(q - tip, vec2f(side.x, -side.y))));
}

@fragment fn fs_main(in: Out) -> @location(0) vec4f {
  let s = shapes[in.index];
  let kind = u32(s.what.x);
  if (kind == 0u) {
    return s.colour;
  }
  if (kind == 1u) {
    let span = distance(s.a.xy, s.a.zw);
    var d = max(abs(in.local.y) - s.b.x * 0.5, max(-in.local.x, in.local.x - span));
    let dash = s.b.y;
    if (dash > 0.0) {
      let phase = in.local.x - floor(in.local.x / (2.0 * dash)) * 2.0 * dash;
      d = max(d, max(-phase, phase - dash));
    }
    return s.colour * cover(d);
  }
  let d = mark(u32(s.b.x), in.local, s.b.y, s.b.w);
  let stroke = s.b.z;
  var line = 0.0;
  if (stroke > 0.0) {
    line = cover(abs(d + stroke * 0.5) - stroke * 0.5);
    if (s.what.y > 0.5) {
      // A dashed tile: dashes along each edge, measured along that edge.
      let along = select(in.local.x, in.local.y, abs(in.local.x) > abs(in.local.y));
      let dash = max(s.b.y * 0.45, 2.0);
      let phase = along + s.b.y - floor((along + s.b.y) / (2.0 * dash)) * 2.0 * dash;
      line *= cover(max(-phase, phase - dash));
    }
  }
  return s.colour * line + s.fill * cover(d) * (1.0 - line);
}
`

/** Room for this many shapes at first; a bigger picture makes room for twice as many. */
const FIRST_ROOM = 512

export async function createChainGraphRenderer(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
): Promise<ChainGraphRenderer> {
  const gpu = await init()
  let disposed = false
  // Disposing the device resolves the same promise, so only a picture still in use reports a loss.
  void gpu.lost.then(() => {
    if (!disposed) onDeviceLost()
  })

  try {
    const stage = surface(gpu, canvas, {autoResize: false, alphaMode: "premultiplied", label: "chain-graph"})
    stage.resize([size[0], size[1]])
    let store: StorageBuffer = storage(gpu, FIRST_ROOM * FLOATS * 4, "read")
    const paint = draw(gpu, {
      shader: prepareShader(graphWgsl, "chain_graph.wgsl"),
      geometry: {topology: "triangle-strip"},
      vertices: 4,
      instances: FIRST_ROOM,
      blend: "premultiplied",
      depth: false,
      label: "chain-graph.shapes",
      set: {view: {size: [1, 1, 1, 0]}, shapes: store},
    })
    await paint.compile(stage)

    let view: GraphView | undefined
    let palette: (() => Palette) | undefined
    let placed: ((frame: Frame, width: number, height: number) => void) | undefined

    return {
      show(next, colours, words) {
        view = next
        palette = colours
        placed = words
      },
      resize(width, height) {
        stage.resize([width, height])
      },
      step(snap) {
        return view?.step(snap) ?? false
      },
      present() {
        if (!view || !palette || !placed) return
        const width = canvas.clientWidth
        const height = canvas.clientHeight
        if (width === 0 || height === 0) return
        view.setSize(width, height)
        const shown = view.frame(palette())
        const bytes = shown.count * FLOATS * 4
        if (store.size < bytes) {
          store = storage(gpu, Math.max(bytes, store.size * 2), "read")
          paint.set({shapes: store})
        }
        if (shown.count > 0) store.write(shown.items.subarray(0, shown.count * FLOATS))
        paint.set({view: {size: [stage.size[0], stage.size[1], stage.size[0] / width, 0]}})
        frame(gpu, f => {
          f.pass({target: stage, clear: [0, 0, 0, 0]}, pass => {
            if (shown.count > 0) pass.draw(paint, {instances: shown.count})
          })
        })
        placed(shown, width, height)
      },
      settled() {
        return gpu.settled()
      },
      dispose() {
        if (disposed) return
        disposed = true
        stage.dispose()
        gpu.dispose()
      },
    }
  } catch (error) {
    gpu.dispose()
    throw error
  }
}
