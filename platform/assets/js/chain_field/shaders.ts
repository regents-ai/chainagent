import {MIN_RADIUS} from "./model"

export const SEGMENTS = 24

const view = /* wgsl */ `
struct Field {
  viewProjection: mat4x4f,
  eye: vec3f,
  focal: f32,
  right: vec3f,
  light: f32,
  up: vec3f,
  calm: f32,
  ground: vec3f,
  pixel: f32,
  lift: vec3f,
  curve: f32,
  viewport: vec2f,
  fogNear: f32,
  fogFar: f32,
}
@group(0) @binding(0) var<uniform> field: Field;
const CORNERS = array<vec2f, 6>(vec2f(-1,-1), vec2f(1,-1), vec2f(1,1), vec2f(-1,-1), vec2f(1,1), vec2f(-1,1));
// The far side of the network sinks about a third of the way into the ground.
fn fade(rgb: vec3f, p: vec3f) -> vec3f {
  let depth = dot(p - field.eye, cross(field.up, field.right));
  return mix(rgb, field.ground, 0.36 * smoothstep(field.fogNear, field.fogFar, depth));
}
fn screen(clip: vec4f) -> vec2f {
  return vec2f(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * field.viewport;
}
// A ring's radius on screen in pixels: never smaller than ${MIN_RADIUS} page pixels, and none
// for a node that is not there yet.
fn ringPixels(r: f32, presence: f32, w: f32) -> f32 {
  return select(0.0, max(${MIN_RADIUS}.0 * field.pixel, r * field.focal * field.viewport.y * 0.5 / w) * presence, r > 0.0);
}
// Pixel offsets from a projected centre, back in clip space.
fn shift(clip: vec4f, pixels: vec2f) -> vec4f {
  return clip + vec4f(pixels.x * 2.0 / field.viewport.x, -pixels.y * 2.0 / field.viewport.y, 0, 0) * clip.w;
}
fn stroke(distance: f32, width: f32) -> f32 {
  return clamp(width * 0.5 + 0.5 - abs(distance), 0.0, 1.0);
}
`

export const backdrop = /* wgsl */ `${view}
struct Screen { @builtin(position) p: vec4f, @location(0) ndc: vec2f }
@vertex fn vs_main(@builtin(vertex_index) i: u32) -> Screen {
  let p = array<vec2f, 3>(vec2f(-1,-1), vec2f(3,-1), vec2f(-1,3))[i];
  return Screen(vec4f(p, 1, 1), p);
}
@fragment fn fs_main(in: Screen) -> @location(0) vec4f {
  let q = in.ndc * vec2f(field.viewport.x / field.viewport.y / 2.2, 0.9);
  return vec4f(mix(field.ground, field.lift, exp(-dot(q, q) * 2.4)), 1);
}`

// One instance per link: a cubic that leaves and arrives level with the time axis, cut into
// segments and widened on screen. It stops at the rim of each end's ring.
export const links = /* wgsl */ `${view}
const SEGMENTS: f32 = ${SEGMENTS}.0;
struct Strip {
  @builtin(position) clip: vec4f,
  @location(0) across: f32,
  @location(1) t: f32,
  @location(2) world: vec3f,
  @location(3) @interpolate(flat) ends: vec4f,
  @location(4) @interpolate(flat) radii: vec4f,
  @location(5) @interpolate(flat) tint: vec4f,
  @location(6) @interpolate(flat) motion: vec4f,
}
fn curvePoint(a: vec3f, b: vec3f, t: f32) -> vec3f {
  let reach = (b.x - a.x) * field.curve;
  let s = 1.0 - t;
  let k0 = s * s * s; let k1 = 3.0 * s * s * t; let k2 = 3.0 * s * t * t; let k3 = t * t * t;
  return vec3f(
    k0 * a.x + k1 * (a.x + reach) + k2 * (b.x - reach) + k3 * b.x,
    (k0 + k1) * a.y + (k2 + k3) * b.y,
    (k0 + k1) * a.z + (k2 + k3) * b.z,
  );
}
fn project(p: vec3f) -> vec4f { return field.viewProjection * vec4f(p, 1); }
@vertex fn vs_main(
  @builtin(vertex_index) i: u32,
  @location(0) a: vec4f, @location(1) b: vec4f, @location(2) form: vec4f,
  @location(3) tint: vec4f, @location(4) motion: vec4f,
) -> Strip {
  let corner = CORNERS[i % 6u];
  let t = (f32(i / 6u) + corner.x * 0.5 + 0.5) / SEGMENTS;
  let p = curvePoint(a.xyz, b.xyz, t);
  let clip = project(p);
  let along = screen(project(curvePoint(a.xyz, b.xyz, min(t + 0.01, 1.0))))
    - screen(project(curvePoint(a.xyz, b.xyz, max(t - 0.01, 0.0))));
  let direction = along / max(length(along), 0.0001);
  let halfWidth = form.x * field.pixel * 0.5;
  let side = (halfWidth + 1.0) * corner.y;
  let start = project(a.xyz);
  let end = project(b.xyz);
  let span = distance(screen(start), screen(end)) * 1.15;
  let dashes = select(0.0, max(1.0, floor(span / (7.0 * field.pixel))), form.y > 0.5);
  let gap = 1.5 * field.pixel;
  return Strip(
    shift(clip, vec2f(-direction.y, direction.x) * side),
    side, t, p,
    vec4f(screen(start), screen(end)),
    vec4f(ringPixels(a.w, form.z, start.w) + gap, ringPixels(b.w, form.w, end.w) + gap, halfWidth, dashes),
    vec4f(tint.rgb, tint.a * min(form.z, form.w)),
    motion,
  );
}
@fragment fn fs_main(in: Strip) -> @location(0) vec4f {
  let at = in.clip.xy;
  if (distance(at, in.ends.xy) < in.radii.x || distance(at, in.ends.zw) < in.radii.y) { discard; }
  let dash = select(1.0, step(fract(in.t * in.radii.w), 0.55), in.radii.w > 0.0);
  let head = in.motion.x;
  let behind = head - in.t;
  let comet = select(0.0, exp(-behind * 11.0) * smoothstep(-0.012, 0.0, behind), head > 0.0 && head < 1.0);
  let heat = in.motion.y;
  let lit = clamp(heat * 0.75 + comet, 0.0, 1.0);
  let night = 1.0 - field.light;
  let rgb = in.tint.rgb * (1.0 + night * (0.45 * heat + 1.8 * comet));
  let alpha = mix(in.tint.a, 1.0, lit) * stroke(in.across, in.radii.z * 2.0 + comet * 1.4 * field.pixel) * dash;
  if (alpha < 0.004) { discard; }
  return vec4f(fade(rgb, in.world), alpha);
}`

// Each node is a disc of ground that hides what passes behind it, then a ring drawn on top.
// Styles: 0 Lake, 1 ghost, 2 lit chain node, 3 dim chain node, 4 terminal.
const node = /* wgsl */ `${view}
struct Mark {
  @builtin(position) clip: vec4f,
  @location(0) local: vec2f,
  @location(1) @interpolate(flat) size: vec2f,
  @location(2) @interpolate(flat) tint: vec4f,
  @location(3) @interpolate(flat) live: vec4f,
  @location(4) @interpolate(flat) world: vec3f,
}
fn mark(i: u32, body: vec4f, tint: vec4f, live: vec4f, reach: f32, lift: f32) -> Mark {
  let toward = normalize(field.eye - body.xyz);
  let centre = field.viewProjection * vec4f(body.xyz + toward * body.w * lift, 1);
  let radius = ringPixels(body.w, live.x, centre.w);
  let local = CORNERS[i] * (radius * reach + 2.0 * field.pixel);
  return Mark(shift(centre, local), local, vec2f(radius, 0), tint, live, body.xyz);
}
fn ringWidth(style: f32) -> f32 {
  return field.pixel * select(select(1.5, 1.8, style >= 2.0), 2.4, style == 4.0);
}
`

export const discs = /* wgsl */ `${node}
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) body: vec4f, @location(1) tint: vec4f, @location(2) live: vec4f) -> Mark {
  return mark(i % 6u, body, tint, live, 1.0, 0.0);
}
@fragment fn fs_main(in: Mark) -> @location(0) vec4f {
  let radius = in.size.x;
  if (radius <= 0.0 || length(in.local) > radius + ringWidth(in.tint.w) * 0.5) { discard; }
  let style = in.tint.w;
  let lit = select(0.04, 0.09 + 0.08 * in.live.y, style == 2.0 || style == 4.0);
  return vec4f(fade(mix(field.ground, in.tint.rgb, lit), in.world), 1);
}`

export const rings = /* wgsl */ `${node}
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) body: vec4f, @location(1) tint: vec4f, @location(2) live: vec4f) -> Mark {
  return mark(i % 6u, body, tint, live, 3.6, 1.0);
}
@fragment fn fs_main(in: Mark) -> @location(0) vec4f {
  let radius = in.size.x;
  if (radius <= 0.0) { discard; }
  let style = in.tint.w;
  let charge = in.live.y;
  let focus = in.live.z;
  let flash = max(0.0, in.live.w);
  let lit = select(0.0, 1.0, style == 2.0 || style == 4.0);
  let dim = select(0.0, 1.0, style == 3.0);
  let ghost = select(0.0, 1.0, style == 1.0);
  let width = ringWidth(style) * (1.0 + 0.5 * focus);
  let d = length(in.local);
  let base = select(1.0, 0.6, style == 1.0);
  let ring = stroke(d - radius, width) * mix(base, 1.0, focus);
  // The second ring shows while a pulse holds the node.
  let outer = stroke(d - radius * 1.45, width * 0.7) * 0.6 * smoothstep(0.4, 1.0, charge) * lit;
  let centre = stroke(d - radius * 0.36, width * 0.85) * lit;
  let outside = max(0.0, d - radius) / max(radius * 0.6, 4.0 * field.pixel);
  let halo = exp(-outside * outside * 2.2) * (0.38 * charge + 0.42 * focus + 0.5 * flash + 0.14 * ghost) * (1.0 - dim) * step(radius, d);
  let burst = stroke(d - radius * (1.0 + 2.4 * (1.0 - flash)), width * 1.4) * flash * (1.0 - field.calm);
  let alpha = max(max(ring, outer), max(centre, max(halo, burst)));
  if (alpha < 0.004) { discard; }
  let night = 1.0 - field.light;
  let ink = mix(in.tint.rgb, field.ground, 0.58 * dim);
  let glow = 1.0 + night * (0.9 * charge * lit + 0.55 * focus + 1.3 * flash);
  return vec4f(fade(ink * glow, in.world), alpha);
}`

// Small dots that travel the links. They add light at night and lay ink by day.
export const dots = /* wgsl */ `${view}
struct Dot {
  @builtin(position) clip: vec4f,
  @location(0) local: vec2f,
  @location(1) @interpolate(flat) size: f32,
  @location(2) @interpolate(flat) tint: vec4f,
  @location(3) @interpolate(flat) world: vec3f,
}
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) body: vec4f, @location(1) tint: vec4f) -> Dot {
  let size = body.w * field.pixel;
  let local = CORNERS[i % 6u] * size * 3.0;
  return Dot(shift(field.viewProjection * vec4f(body.xyz, 1), local), local, size, tint, body.xyz);
}
@fragment fn fs_main(in: Dot) -> @location(0) vec4f {
  let d = length(in.local);
  let night = 1.0 - field.light;
  let core = clamp(in.size + 0.5 - d, 0.0, 1.0);
  let glow = exp(-d * d / (in.size * in.size * 2.0)) * 0.55 * night;
  let alpha = max(core, glow) * in.tint.a;
  if (alpha < 0.004) { discard; }
  let rgb = fade(in.tint.rgb, in.world) * (1.0 + 0.9 * night);
  return vec4f(rgb * alpha, alpha * field.light);
}`

const paper = "struct Paper { light: f32 }"

export const bright = /* wgsl */ `${paper}
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var srcSampler: sampler;
@group(0) @binding(2) var<uniform> paper: Paper;

fn highlight(uv: vec2f) -> vec3f {
  let colour = textureSampleLevel(src, srcSampler, uv, 0).rgb;
  let peak = max(colour.r, max(colour.g, colour.b));
  let chroma = peak - min(colour.r, min(colour.g, colour.b));
  // Only what is lit past full strength blooms. Daylight keeps the neutral paper clear.
  let mask = mix(1.0, smoothstep(0.10, 0.40, chroma), paper.light);
  return colour * mask * smoothstep(0.9, 1.6, peak);
}

@fragment fn fs_main(@location(0) uv: vec2f) -> @location(0) vec4f {
  // Sample the four quadrants before downsampling so narrow rims survive the bloom pass.
  let texel = 1.0 / vec2f(textureDimensions(src));
  let diagonal = vec2f(texel.x, -texel.y);
  let glow = highlight(uv - texel) + highlight(uv + texel)
    + highlight(uv - diagonal) + highlight(uv + diagonal);
  return vec4f(glow * 0.25, 1);
}`

// Linear filtering pairs neighbouring taps into one read on each side of the centre.
export const blur = /* wgsl */ `
struct Kernel { stride:vec2f }
@group(0) @binding(0) var<uniform> kernel:Kernel;
@group(0) @binding(1) var src:texture_2d<f32>;
@group(0) @binding(2) var srcSampler:sampler;
@fragment fn fs_main(@location(0) uv:vec2f)->@location(0) vec4f {
  let a = 1.384615 * kernel.stride; let b = 3.230769 * kernel.stride;
  let near = textureSampleLevel(src,srcSampler,uv-a,0).rgb + textureSampleLevel(src,srcSampler,uv+a,0).rgb;
  let far = textureSampleLevel(src,srcSampler,uv-b,0).rgb + textureSampleLevel(src,srcSampler,uv+b,0).rgb;
  return vec4f(textureSampleLevel(src,srcSampler,uv,0).rgb*0.227027 + near*0.316216 + far*0.070270,1);
}`

export const finish = /* wgsl */ `${paper}
@group(0) @binding(0) var<uniform> paper:Paper;
@group(0) @binding(1) var scene:texture_2d<f32>;
@group(0) @binding(2) var glow:texture_2d<f32>;
@group(0) @binding(3) var screenSampler:sampler;
@fragment fn fs_main(@location(0) uv:vec2f)->@location(0) vec4f {
  let base=textureSampleLevel(scene,screenSampler,uv,0).rgb;
  let halo=textureSampleLevel(glow,screenSampler,uv,0).rgb;
  return vec4f(base+halo*mix(0.65,0.14,paper.light),1);
}`
