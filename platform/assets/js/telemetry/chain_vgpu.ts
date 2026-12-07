/**
 * WebGPU spline, time-slice hairline, and luminous causal pulse renderer for
 * `CHAIN.RECON` (`TelemetryStage.chain_stage`), built with `vgpu` 0.6 inside the
 * shared `createCanvasIsland` lifecycle (`skills/vgpu-island/SKILL.md`).
 *
 * Draws smooth anti-aliased cubic S-curve segments, delicate vertical time-slice
 * guides (illuminating the hovered slice in Edit mode), and Anime.js-driven
 * travelling causal light pulses on the shared page `GPUDevice`.
 */
import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"

import type {IslandRenderer} from "../canvas_island"
import type {Rgb} from "../token_colour"
import {pageDevice} from "../value_cards/shared_device"

export const RECON_SEGMENT_SLOTS = 128
export const RECON_SLICE_SLOTS = 8

export type ReconVgpuSegment = {
  a: readonly [number, number]
  b: readonly [number, number]
  /** 0..1 normalized position of segment start along its curve. */
  t0: number
  /** 0..1 normalized position of segment end along its curve. */
  t1: number
  /** 0..1 draw progress for animated curve entrance. */
  drawn: number
  /** 0 = resting neutral, 1 = fact/active, 2 = support, 3 = dispute/delete, 4 = chain/violet. */
  tone: number
  /** 0 = dimmed, 1 = normal, 2 = emphasized/active. */
  emphasis: number
}

export type ReconVgpuScene = {
  width: number
  height: number
  /** 0..1 pulse position along emphasized curves (driven by Anime.js). */
  pulse: number
  /** 0 = view mode, 1 = edit mode. */
  editMode: number
  /** Hovered time-slice X in CSS pixels, or -1 if none. */
  hoverSliceX: number
  /** Screen X coordinates of vertical time-slice guides. */
  slices: readonly number[]
  /** Subdivided cubic S-curve segments in viewport CSS pixels. */
  segments: readonly ReconVgpuSegment[]
  colours: {
    ground: Rgb
    slice: Rgb
    curve: Rgb
    fact: Rgb
    support: Rgb
    dispute: Rgb
    chain: Rgb
  }
}

export type ChainVgpuRenderer = IslandRenderer & {
  show(read: () => ReconVgpuScene): void
}

export const chainReconWgsl = /* wgsl */ `
struct Params {
  // scale (dpr), css width, css height, pulse phase (0..1)
  frame: vec4f,
  // segment count, slice count, editMode (0/1), hoverSliceX (-1 if none)
  counts: vec4f,
  ground: vec4f,
  sliceCol: vec4f,
  curveCol: vec4f,
  factCol: vec4f,
  supportCol: vec4f,
  disputeCol: vec4f,
  chainCol: vec4f,
  // up to 8 vertical time-slice X positions packed 4 per vec4
  slices: array<vec4f, ${RECON_SLICE_SLOTS / 4}>,
  // segment endpoints: a.x, a.y, b.x, b.y
  ends: array<vec4f, ${RECON_SEGMENT_SLOTS}>,
  // t0, t1, tone (0..4), packed drawn + emphasis*2.0
  spans: array<vec4f, ${RECON_SEGMENT_SLOTS}>,
}
@group(0) @binding(0) var<uniform> params: Params;

fn segDistAndT(p: vec2f, a: vec2f, b: vec2f) -> vec2f {
  let ab = b - a;
  let denom = max(dot(ab, ab), 1.0e-5);
  let t = clamp(dot(p - a, ab) / denom, 0.0, 1.0);
  return vec2f(distance(p, a + ab * t), t);
}

fn toneRgb(tone: f32) -> vec3f {
  if (tone > 3.5) { return params.chainCol.rgb; }
  if (tone > 2.5) { return params.disputeCol.rgb; }
  if (tone > 1.5) { return params.supportCol.rgb; }
  if (tone > 0.5) { return params.factCol.rgb; }
  return params.curveCol.rgb;
}

@fragment fn fs_main(@builtin(position) position: vec4f) -> @location(0) vec4f {
  let scale = max(params.frame.x, 1.0);
  let p = position.xy / scale;
  let size = params.frame.yz;
  let pulse = params.frame.w;
  let segCount = u32(params.counts.x);
  let sliceCount = u32(params.counts.y);
  let editMode = params.counts.z;
  let hoverX = params.counts.w;

  var col = params.ground.rgb;

  // 1. Subtle vertical time-slice guides (crisp hairline dashes, brightened on hovered Edit slice)
  let inVerticalBand = step(28.0, p.y) * step(p.y, size.y - 14.0);
  if (inVerticalBand > 0.5) {
    let dash = step(0.45, fract(p.y * 0.12));
    for (var s = 0u; s < ${RECON_SLICE_SLOTS}u; s = s + 1u) {
      if (s >= sliceCount) { break; }
      let v = params.slices[s / 4u];
      var sx = v.x;
      let lane = s % 4u;
      if (lane == 1u) { sx = v.y; }
      else if (lane == 2u) { sx = v.z; }
      else if (lane == 3u) { sx = v.w; }

      let dx = abs(p.x - sx);
      let isHover = select(0.0, 1.0, editMode > 0.5 && hoverX >= 0.0 && abs(sx - hoverX) < 3.0);
      let lineW = select(0.95, 1.45, isHover > 0.5);
      let lineMask = (1.0 - smoothstep(lineW * 0.5 - 0.35, lineW * 0.5 + 0.55, dx * scale)) * dash;
      let sliceAlpha = select(select(0.32, 0.52, editMode > 0.5), 0.88, isHover > 0.5);
      let sliceTint = mix(params.sliceCol.rgb, params.factCol.rgb, isHover);
      col = mix(col, sliceTint, lineMask * sliceAlpha);

      // Gentle column wash when hovering a clickable time-slice in Edit mode
      if (isHover > 0.5) {
        let wash = exp(-dx * dx / 520.0) * 0.055;
        col = mix(col, params.factCol.rgb, wash);
      }
    }
  }

  // 2. Anti-aliased cubic S-curve causal connectors + travelling luminous pulses
  for (var i = 0u; i < ${RECON_SEGMENT_SLOTS}u; i = i + 1u) {
    if (i >= segCount) { break; }
    let e = params.ends[i];
    let m = params.spans[i];
    let t0 = m.x;
    let t1 = m.y;
    let tone = m.z;
    let emph = floor(m.w * 0.5);
    let drawn = fract(m.w * 0.5) * 2.0;

    if (t0 >= drawn) { continue; }
    let segSpan = max(t1 - t0, 1.0e-4);
    let segReach = clamp((drawn - t0) / segSpan, 0.0, 1.0);
    let bPt = mix(e.xy, e.zw, segReach);

    let dt = segDistAndT(p, e.xy, bPt);
    let dist = dt.x;
    let localT = mix(t0, t0 + segSpan * segReach, dt.y);

    let strokePx = select(select(1.25, 1.45, emph > 0.5), 2.15, emph > 1.5);
    let aa = 1.0 - smoothstep(strokePx * 0.5 - 0.35, strokePx * 0.5 + 0.65, dist * scale);

    if (aa > 0.002 || (emph > 1.5 && dist < 8.0)) {
      let baseRgb = toneRgb(tone);
      let alpha = select(select(0.32, 0.72, emph > 0.5), 0.96, emph > 1.5);
      col = mix(col, baseRgb, aa * alpha);

      // Travelling luminous signal pulse along emphasized causal splines
      if (emph > 1.5 && pulse > 0.001 && pulse < 0.999) {
        let delta = localT - pulse;
        let trail = exp(-delta * delta / 0.0085) * smoothstep(-0.18, 0.02, delta);
        let halo = exp(-dist * dist / 7.5) * trail * 0.55;
        let core = aa * trail * 0.85;
        let bright = mix(baseRgb, vec3f(1.0, 1.0, 1.0), 0.38);
        col = mix(col, bright, clamp(halo + core, 0.0, 0.92));
      }
    }
  }

  return vec4f(col, 1.0);
}
`

const rgba = (colour: Rgb): [number, number, number, number] => [colour[0], colour[1], colour[2], 1]

export async function createChainVgpuRenderer(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
): Promise<ChainVgpuRenderer> {
  let disposed = false
  const onLost = () => {
    if (!disposed) onDeviceLost()
  }
  const shared = await pageDevice.join(onLost)
  const {gpu} = shared
  let stage: ReturnType<typeof surface> | undefined
  let shader: ReturnType<typeof effect> | undefined

  try {
    stage = surface(gpu, canvas, {autoResize: false, alphaMode: "opaque", label: "chain-recon"})
    stage.resize([size[0], size[1]])
    shader = effect(gpu, prepareShader(chainReconWgsl, "chain_recon.wgsl"), {
      label: "chain-recon.pass",
    })
    await shader.compile(stage)
    const output = stage
    const pass = shader

    const slices = Array.from({length: RECON_SLICE_SLOTS / 4}, () => new Float32Array(4))
    const ends = Array.from({length: RECON_SEGMENT_SLOTS}, () => new Float32Array(4))
    const spans = Array.from({length: RECON_SEGMENT_SLOTS}, () => new Float32Array(4))
    let read: (() => ReconVgpuScene) | undefined

    return {
      show(next) {
        read = next
      },
      resize(width, height) {
        output.resize([width, height])
      },
      step() {
        return false
      },
      present() {
        if (!read) return
        const scene = read()
        const [bufWidth] = output.size
        const dpr = bufWidth / Math.max(scene.width, 1)
        const sliceCount = Math.min(scene.slices.length, RECON_SLICE_SLOTS)
        const segCount = Math.min(scene.segments.length, RECON_SEGMENT_SLOTS)

        for (let g = 0; g < slices.length; g++) {
          slices[g]!.fill(-1000)
        }
        for (let s = 0; s < sliceCount; s++) {
          slices[s >> 2]![s & 3] = scene.slices[s]!
        }

        for (let i = 0; i < segCount; i++) {
          const seg = scene.segments[i]!
          ends[i]!.set([seg.a[0], seg.a[1], seg.b[0], seg.b[1]])
          const clampedDrawn = Math.min(0.999, Math.max(0, seg.drawn))
          const packed = seg.emphasis * 2 + clampedDrawn
          spans[i]!.set([seg.t0, seg.t1, seg.tone, packed])
        }

        pass.set({
          params: {
            frame: [dpr, scene.width, scene.height, scene.pulse],
            counts: [segCount, sliceCount, scene.editMode, scene.hoverSliceX],
            ground: rgba(scene.colours.ground),
            sliceCol: rgba(scene.colours.slice),
            curveCol: rgba(scene.colours.curve),
            factCol: rgba(scene.colours.fact),
            supportCol: rgba(scene.colours.support),
            disputeCol: rgba(scene.colours.dispute),
            chainCol: rgba(scene.colours.chain),
            slices,
            ends,
            spans,
          },
        })
        frame(gpu, current => current.pass(output, pass))
      },
      settled() {
        return gpu.settled()
      },
      dispose() {
        if (disposed) return
        disposed = true
        pass.dispose()
        output.dispose()
        pageDevice.leave(shared, onLost)
      },
    }
  } catch (error) {
    disposed = true
    shader?.dispose()
    stage?.dispose()
    pageDevice.leave(shared, onLost)
    throw error
  }
}
