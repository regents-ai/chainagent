import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"
import type {IslandRenderer} from "../canvas_island"
import {pageDevice} from "../value_cards/shared_device"

type Vec4 = [number, number, number, number]
export type Ribbon = {ends: Vec4; colour: Vec4}
export type GlassView = {
  width: number; height: number
  // CSS pixels. Basis vectors span the causal map, lift runs from first to last record.
  basis: Vec4; lift: number; cursor: number
  seed: number; light: number[]; focus: number[]; pulse: number
  ribbons: Ribbon[]; lit: number
}
export type GlassRenderer = IslandRenderer & {show(view: GlassView): void}

// SVG carries every link. Spend the shader's extra detail on the selected path first.
const slots = 32
export const glassWGSL = /* wgsl */ `
struct Params {
  size: vec4f,
  basis: vec4f,
  scan: vec4f,
  light: vec4f,
  focus: vec4f,
  ends: array<vec4f, ${slots}>,
  colour: array<vec4f, ${slots}>,
}
@group(0) @binding(0) var<uniform> u: Params;

fn spectrum(phase: f32) -> vec3f {
  return 0.55 + 0.45 * cos(vec3f(3.75, 5.35, 6.1) + phase);
}

// Invert the projected map at the selected instant. Fine, refracted lines of
// light pool around the selected event and follow the pointer across the plane.
fn sheet(pixel: vec2f) -> vec3f {
  let ab = u.basis;
  let p = pixel - u.size.zw * 0.5 + vec2f(0.0, u.scan.x * (u.scan.y - 0.5));
  let uv = (p.x * vec2f(ab.w, -ab.y) + p.y * vec2f(-ab.z, ab.x)) / (ab.x*ab.w - ab.z*ab.y);
  let edge = max(abs(uv.x), abs(uv.y));
  if (edge > 0.5) { return vec3f(0.0); }
  let seed = u.scan.z * 6.28318;
  let eye = (pixel - u.light.xy) / u.size.zw;
  let lamp = exp(-dot(eye, eye)*17.0);
  let d = distance(pixel, u.focus.xy) / u.size.z;
  let bend = 0.12*sin(uv.x*6.0 + seed) + 0.065*sin(uv.x*13.0 - seed + uv.y*3.0);
  let s = uv.y + bend + 0.13*lamp + 0.11*sin(d*14.0 - u.scan.y*2.2);
  let ray = s * 84.0 + cos(uv.x*22.0 + s*8.0 + seed);
  let glint = pow(0.5 + 0.5*cos(ray), 5.0);
  let sheen = exp(-s*s*13.0) * (0.34 + 0.66*glint);
  let hue = spectrum(uv.x*3.3 + s*1.2 + seed*0.48 - 1.1 + lamp*0.82);
  let edgeLight = exp((edge-0.5)*160.0);
  let cell = fract(uv * vec2f(104.0,62.0)) - 0.5;
  let dots = 1.0 - smoothstep(0.04, 0.21, length(cell));
  let rim = exp(-abs(s+0.075)*53.0) + 0.5*exp(-abs(s-0.11)*93.0);
  return hue * (sheen*(0.32 + lamp*0.4) + edgeLight*0.34 + 0.028)
    + hue.bgr * (dots*(0.06 + 0.28*sheen) + rim*(0.32 + lamp*0.7))
    + vec3f(0.05,0.48,0.65)*(0.046+0.32*exp(-d*d*130.0));
}

// A ruled band of optical fibres between the exact projected event endpoints.
// The centre follows the same quadratic as the accessible drawing underneath.
fn ribbon(pixel: vec2f, i: u32) -> vec3f {
  let ends = u.ends[i];
  let ink = u.colour[i];
  let delta = ends.zw - ends.xy;
  let span = max(1.0, length(delta));
  let along = delta / span;
  let v = pixel - ends.xy;
  let t = dot(v, along)/span;
  if (t <= 0.0 || t >= 1.0) { return vec3f(0.0); }
  let height = 4.0*t*(1.0-t);
  let d = dot(v, vec2f(-along.y, along.x)) - height * ink.w;
  let width = min(span*0.19, u.size.z*0.071);
  if (abs(d) > width*height + 30.0) {return vec3f(0.0);}
  let lit = select(0.0, 1.0, f32(i) < u.light.w);
  let seed = 6.28318*u.scan.z + dot(ink.rgb, vec3f(1.93,4.4,8.6));
  let lamp = exp(-distance(pixel, u.light.xy)*0.013);
  let phase = t*6.0 + seed + lit*sin(u.light.z*3.14159) + lamp*1.1;
  let twist = sin(phase);
  let arc = max(0.8, width * height * (0.32 + 0.68*abs(twist)));
  let x = d / arc;
  let tint = mix(ink.rgb, spectrum(phase*0.45 + x*0.94), 0.43);
  let streak = exp(-abs(d)*0.18);
  let foil = exp(-abs(x)*1.85);
  let lip = abs(x) - 0.88;
  let strand = pow(0.5 + 0.5*cos((14.0 + width*0.7)*x + phase), 6.0);
  let caustic = exp(-abs(lip)*23.0) * (0.16 + 0.36*lamp);
  let wave = lit * exp(-abs(t-u.light.z)*15.0) * u.light.z * (1.0-u.light.z) * 4.0;
  let prism = 0.5 + 0.5*cos(x*9.0 - phase*1.4);
  let fibre = foil*(0.16+0.61*strand) + caustic + streak*0.34;
  let gloss = pow(prism, 6.0)*foil*smoothstep(0.0, 0.24, height);
  let hot = mix(tint, vec3f(0.95,0.97,1.0), 0.6)*gloss*0.55;
  let gain = select(0.76, 1.32, lit > 0.5);

  return gain * (hot + tint*fibre*(1.0 + lamp + wave*1.6) + vec3f(wave*streak)) * smoothstep(0.02,0.21,height);
}

@fragment fn fs_main(@builtin(position) frag: vec4f) -> @location(0) vec4f {
  let pixel = frag.xy * u.size.zw / u.size.xy;
  var col = sheet(pixel);
  for (var i = 0u; i < u32(u.scan.w); i++) { col += ribbon(pixel, i); }
  let delta = abs(pixel - u.focus.xy);
  let beam = exp(-delta.x*0.15 - delta.y*0.022);
  let flare = exp(-delta.y*0.62 - delta.x*0.048);
  col += vec3f(0.50,0.8,1.0) * (beam*0.42 + flare*0.96 + 0.24*exp(-length(delta)*0.048));
  let rgb = 1.0 - exp(-col*1.25);
  return vec4f(rgb, max(max(rgb.r, rgb.g), rgb.b));
}
`

export async function createGlass(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  lost: () => void,
): Promise<GlassRenderer> {
  const device = await pageDevice.join(lost)
  const gpu = device.gpu
  let stage: ReturnType<typeof surface> | undefined
  let pass: ReturnType<typeof effect> | undefined
  function dispose() {
    pass?.dispose()
    stage?.dispose()
    pageDevice.leave(device, lost)
  }
  try {
    const output = stage = surface(gpu, canvas, {autoResize: false, alphaMode: "premultiplied", label: "chain-glass"})
    output.resize([size[0], size[1]])
    const shader = pass = effect(gpu, prepareShader(glassWGSL, "chain_glass.wgsl"))
    await shader.compile(output)
    const ends = Array.from({length: slots}, () => new Float32Array(4))
    const colour = Array.from({length: slots}, () => new Float32Array(4))
    let view: GlassView
    return {
      show(next) { view = next },
      resize(w, h) { output.resize([w, h]) },
      step() { return false },
      present() {
        const [w, h] = output.size
        const count = Math.min(view.ribbons.length, slots)
        for (let i = 0; i < count; i++) {
          ends[i].set(view.ribbons[i].ends)
          colour[i].set(view.ribbons[i].colour)
        }
        shader.set({u: {
          size: [w, h, view.width, view.height],
          basis: view.basis,
          scan: [view.lift, view.cursor, view.seed, count],
          light: [...view.light, view.pulse, view.lit],
          focus: [...view.focus, 0, 0],
          ends, colour,
        }})
        frame(gpu, f => f.pass(output, shader))
      },
      settled: () => gpu.settled(),
      dispose,
    }
  } catch (err) {
    dispose()
    throw err
  }
}
