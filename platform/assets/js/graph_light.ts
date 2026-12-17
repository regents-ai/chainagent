import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"
import type {IslandRenderer} from "./canvas_island"
import {pageDevice} from "./value_cards/shared_device"

// The inspector, labels and every edge remain in the SVG. The shader only
// gets drawing coordinates and counts. No story text or account data crosses.
export type LightPlot = {mode: number; width: number; height: number; sites: number[][]}
export type GraphLight = IslandRenderer & {
  plot(data: LightPlot): void
  cursor(x: number, y: number): void
  hold(pause: boolean): void
}

const fragment = /* wgsl */ `
struct Plot {
  view: vec4f, pointer: vec4f,
  a: vec4f, b: vec4f, c: vec4f, d: vec4f,
  e: vec4f, f: vec4f, g: vec4f, h: vec4f,
}
@group(0) @binding(0) var<uniform> plot: Plot;

fn grain(p: vec2f) -> f32 {
  var q = fract(vec3f(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}
fn hair(t: f32, w: f32) -> f32 {
  return 1.0 - smoothstep(0.0, w, abs(fract(t + 0.5) - 0.5));
}

@fragment fn fs_main(@location(0) uv: vec2f) -> @location(0) vec4f {
  let size = plot.view.xy;
  let t = plot.view.z;
  let mode = plot.view.w;
  let p = uv * size;
  let delta = p - plot.pointer.xy;
  let lens = exp(-dot(delta,delta) / 15200.0);
  let q = p - delta * lens * 0.26;
  let home = p - plot.a.xy;
  let sites = array<vec4f, 8>(plot.a,plot.b,plot.c,plot.d,plot.e,plot.f,plot.g,plot.h);
  var field = 0.0;
  var halo = 0.0;
  var wall = 0.0;
  for (var i = 0; i < 8; i++) {
    let site = sites[i];
    let r = (q - site.xy) * vec2f(1.0, 1.35);
    let power = 1.0 + 0.13 * min(5.0, site.z);
    field += power / (1.0 + dot(r,r) / 3900.0);
    let rad = distance(p, site.xy);
    halo += (1.0 + site.w) / (1.0 + 0.012 * rad * rad);
    wall += power / (1.0 + r.x * r.x / 540.0);
  }
  let center = q - size * 0.5;
  let glint = exp(-abs(home.y) * 0.54) * exp(-abs(home.x) / 52.0);
  let shine = 0.8 + 0.2 * sin(t * 1.8);
  let cells = floor(q / 4.0);
  let dots = (1.0 - smoothstep(0.3, 1.25, length(fract(q / 4.0) * 4.0 - 2.0)));
  // A quiet phosphor trace behind the selected rail. Labels and paths stay crisp.
  if (mode > 3.5) {
    let scan = 0.5 + 0.5 * cos(3.14 * p.y);
    let beam = exp(-abs(home.y) * 0.066 - abs(home.x) * 0.004);
    let drift = 0.5 + 0.5 * sin(home.x * 0.017 - t * 0.8);
    let wash = vec3f(0.69, 0.9, 0.88) * (0.016 * field + 0.026 * lens + 0.005 * scan);
    let gold = vec3f(1.0, 0.79, 0.31) * (0.045 * beam * drift + 0.14 * halo + 0.16 * glint);
    return vec4f(wash + gold + grain(p) * 0.009, 1.0);
  }
  var tint = vec3f(1.0, 0.69, 0.35);
  var lum = 0.0;
  if (mode < 0.5) {
    // Rows of etched copper, bent locally by the evidence and pointer.
    let y = q.y + 11.0 * field + 2.0 * sin(q.x * 0.03 - t);
    let trace = hair(y / 6.0, 0.16);
    let spark = pow(hair((q.x - t * 32.0) / 290.0 + floor(y / 6.0) * 0.071, 0.24), 2.0);
    lum = (0.12 + spark * 0.55) * trace * min(1.0, field) + 0.024 * field;
  } else if (mode < 1.5) {
    // Diffraction fringes along the circumference of the event dial.
    tint = vec3f(0.65, 0.54, 1.0);
    let ring = center / (size * vec2f(0.348, 0.326));
    let r = length(ring);
    let angle = atan2(ring.y, ring.x + 0.00001);
    let wave = r * 27.0 + 1.5 * field + sin(angle * 5.0 + t * 0.45);
    let band = exp(-abs(r - 1.0) * 4.3);
    lum = (0.16 + hair(wave, 0.18) * 0.47) * band * (0.65 + 0.35 * sin(3.0 * angle - t));
    lum += dots * step(0.974, grain(cells)) * (0.34 + 0.24 * sin(t + cells.x));
  } else if (mode < 2.5) {
    // Elevation contours and the two families of lines on the perspective grid.
    tint = vec3f(0.25, 0.92, 0.83);
    let v = q.y + 23.0 * field + 2.7 * sin(t * 0.7 + field * 4.0);
    let mesh = max(hair((q.x + 2.0 * v) / 32.0, 0.053), hair((q.x - 2.0 * v) / 32.0, 0.053));
    lum = mesh * (0.055 + 0.085 * field) + hair(field * 9.0 - t * 0.17, 0.12) * min(0.28, field * 0.29);
  } else {
    tint = vec3f(1.0, 0.39, 0.56);
    let reach = 0.16 + wall * 0.82 + lens * 0.22;
    let freq = abs(center.y / size.y) * 2.0;
    let sweep = 0.6 + 0.4 * cos(t * 1.3 - q.x * 0.04);
    let stripe = 0.34 + 0.66 * grain(vec2f(cells.x, 4.0));
    lum = dots * stripe * (0.16 + 0.72 * sweep) * max(0.0, reach - freq) + 0.025 * wall;
  }
  let edge = smoothstep(0.0, 0.11, min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y)));
  let flare = 0.38 * halo + 0.52 * glint * shine;
  let light = (lum + 0.09 * lens + flare) * edge;
  return vec4f(tint * light + vec3f(flare * 0.15 * edge + grain(p) * 0.013), 1.0);
}`

export async function illuminate(canvas: HTMLCanvasElement, size: readonly [number, number], lost: () => void): Promise<GraphLight> {
  let disposed = false
  const onLost = () => { if (!disposed) lost() }
  const shared = await pageDevice.join(onLost)
  const {gpu} = shared
  let output: ReturnType<typeof surface> | undefined
  let shader: ReturnType<typeof effect> | undefined
  function dispose() {
    if (disposed) return
    disposed = true
    shader?.dispose()
    output?.dispose()
    pageDevice.leave(shared, onLost)
  }
  try {
    output = surface(gpu, canvas, {autoResize: false, alphaMode: "opaque", label: "chain-graph"})
    output.resize(size)
    shader = effect(gpu, prepareShader(fragment, "chain-graph.wgsl"), {label: "chain-graph.pass"})
    await shader.compile(output)
    const stage = output, pass = shader
    let plot: LightPlot = {mode: 0, width: size[0], height: size[1], sites: []}
    let pointer = [-1000, -1000, 0, 0], held = false, t = 0, last = 0
    const absent = [-10000, -10000, 0, 0]
    return {
      plot(value) { plot = value },
      cursor(x, y) { pointer = [x, y, 0, 0] },
      hold(pause) { held = pause },
      resize(width, height) { stage.resize([width, height]) },
      step() {
        const now = performance.now()
        if (!held) t += Math.min(50, now - last) / 1000
        last = now
        return !held
      },
      present() {
        const {width, height, mode, sites} = plot
        const [a,b,c,d,e,f,g,h] = Array.from({length: 8}, (_, i) => sites[i] ?? absent)
        pass.set({plot: {view: [width, height, t, mode], pointer, a,b,c,d,e,f,g,h}})
        frame(gpu, current => current.pass(stage, pass))
      },
      settled: () => gpu.settled(),
      dispose,
    }
  } catch (error) {
    dispose()
    throw error
  }
}
