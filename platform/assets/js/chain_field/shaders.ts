import {MIN_RADIUS} from "./model"

// One room of days. Every pass reads the same field: the camera, the theme's inks, the
// floor and the planes' spacing, and where the sweep has reached.
const view = /* wgsl */ `
struct Field {
  viewProjection: mat4x4f,
  eye: vec3f,
  focal: f32,
  right: vec3f,
  light: f32,
  up: vec3f,
  pixel: f32,
  ground: vec3f,
  cursor: f32,
  lift: vec3f,
  scanning: f32,
  lit: vec3f,
  fogNear: f32,
  viewport: vec2f,
  fogFar: f32,
  floorY: f32,
  floor: vec4f,
  days: vec4f,
  slab: vec4f,
}
@group(0) @binding(0) var<uniform> field: Field;
const CORNERS = array<vec2f, 6>(vec2f(-1,-1), vec2f(1,-1), vec2f(1,1), vec2f(-1,-1), vec2f(1,1), vec2f(-1,1));
fn forward() -> vec3f { return cross(field.up, field.right); }
// The far end of the room recedes into the stage.
fn fade(rgb: vec3f, p: vec3f) -> vec3f {
  let depth = dot(p - field.eye, forward());
  return mix(rgb, field.ground, mix(0.42, 0.3, field.light) * smoothstep(field.fogNear, field.fogFar, depth));
}
// Add energy only to the chromatic channels, so red and green stay apart in the bloom.
fn emit(ink: vec3f, energy: f32) -> vec3f {
  let base = min(ink.r, min(ink.g, ink.b));
  return ink + (ink - base) * energy;
}
// A pulse of light: a vivid, lighter core of its ink, never white.
fn glint(ink: vec3f) -> vec3f {
  return mix(mix(emit(ink, 0.5), vec3f(1.0), 0.3), emit(ink, 2.4) * 0.85, field.light);
}
fn screen(clip: vec4f) -> vec2f {
  return vec2f(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5) * field.viewport;
}
// Pixel offsets from a projected point, back in clip space.
fn shift(clip: vec4f, pixels: vec2f) -> vec4f {
  return clip + vec4f(pixels.x * 2.0 / field.viewport.x, -pixels.y * 2.0 / field.viewport.y, 0, 0) * clip.w;
}
fn stroke(distance: f32, width: f32) -> f32 {
  return clamp(width * 0.5 + 0.5 - abs(distance), 0.0, 1.0);
}
`

// The stage, and the floor the planes stand on: one line at each plane's foot, a soft
// shadow where it meets the floor, and the sweep's line crossing it.
export const backdrop = /* wgsl */ `${view}
struct Screen { @builtin(position) p: vec4f, @location(0) ndc: vec2f }
@vertex fn vs_main(@builtin(vertex_index) i: u32) -> Screen {
  let p = array<vec2f, 3>(vec2f(-1,-1), vec2f(3,-1), vec2f(-1,3))[i];
  return Screen(vec4f(p, 1, 1), p);
}
@fragment fn fs_main(in: Screen) -> @location(0) vec4f {
  let q = in.ndc * vec2f(field.viewport.x / field.viewport.y / 2.2, 0.9);
  let stage = mix(field.ground, field.lift, 0.75 * exp(-dot(q, q) * 1.8));
  let ray = forward()
    + field.right * in.ndc.x * field.viewport.x / (field.viewport.y * field.focal)
    + field.up * in.ndc.y / field.focal;
  let travel = (field.floorY - field.eye.y) / min(ray.y, -0.00001);
  let hit = field.eye + ray * travel;
  let p = hit.xz;
  let bounds = field.floor;
  let edge = min(p - bounds.xy, bounds.zw - p);
  let reach = min(edge.x, edge.y);
  let reachPx = reach / max(fwidth(reach), 0.00001);
  let inside = clamp(reachPx + 0.5, 0.0, 1.0) * select(0.0, 1.0, ray.y < -0.0001);
  let spacing = field.days.y;
  let day = clamp(round((p.x - field.days.x) / spacing), 0.0, field.days.z - 1.0);
  let foot = p.x - (field.days.x + day * spacing);
  let footPx = abs(foot) / max(fwidth(p.x), 0.00001);
  let front = abs(p.y - field.slab.z) / max(fwidth(p.y), 0.00001);
  let rule = max(stroke(footPx, 1.0), 0.6 * stroke(front, 1.0) * step(field.days.x - 0.2, p.x));
  let under = smoothstep(field.slab.y - 0.25, field.slab.y + 0.1, p.y) * (1.0 - smoothstep(field.slab.z - 0.05, field.slab.z + 0.45, p.y));
  let shadow = exp(-foot * foot / 0.035) * under;
  let night = 1.0 - field.light;
  let border = stroke(reachPx - 1.0, 1.0);
  let deck = mix(mix(stage, field.lit, 0.08), mix(field.lift, vec3f(1.0), 0.35), field.light) * (1.0 - mix(0.45, 0.13, field.light) * shadow);
  let line = mix(field.lit * 0.85, mix(field.ground, field.lit, 0.5), field.light);
  var rgb = mix(deck, line, max(rule, 0.7 * border) * mix(0.55, 0.4, field.light));
  let sweep = p.x - field.cursor;
  let scan = (stroke(abs(sweep) / max(fwidth(p.x), 0.00001), 1.6) + 0.35 * exp(-sweep * sweep / 0.09)) * field.scanning;
  rgb = mix(rgb, emit(field.lit, 1.4 * night), clamp(scan, 0.0, 1.0));
  let far = smoothstep(field.fogNear, field.fogFar, travel);
  rgb = mix(rgb, stage, mix(0.5, 0.35, field.light) * far);
  return vec4f(mix(stage, rgb, inside), 1);
}`

// The solid day planes. Only the three faces turned toward the eye are submitted, and
// they write depth, so a plane hides whatever stands behind it.
export const plates = /* wgsl */ `${view}
struct Plate {
  @builtin(position) clip: vec4f,
  @location(0) uv: vec2f,
  @location(1) world: vec3f,
  @location(2) @interpolate(flat) face: u32,
  @location(3) @interpolate(flat) look: vec2f,
}
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) bounds: vec4f, @location(1) station: vec4f) -> Plate {
  let uv = CORNERS[i % 6u] * 0.5 + 0.5;
  let face = i / 6u;
  let half = station.y;
  let side = select(-1.0, 1.0, field.eye.x >= station.x);
  let nearX = station.x + side * half;
  let across = mix(nearX, station.x - side * half, uv.x);
  let height = mix(bounds.x, bounds.y, uv.y);
  let depth = mix(bounds.z, bounds.w, uv.x);
  var p = vec3f(nearX, height, depth);
  if (face == 1u) {
    let y = select(bounds.x, bounds.y, field.eye.y > (bounds.x + bounds.y) * 0.5);
    p = vec3f(across, y, mix(bounds.z, bounds.w, uv.y));
  }
  if (face == 2u) {
    let z = select(bounds.z, bounds.w, field.eye.z > (bounds.z + bounds.w) * 0.5);
    p = vec3f(across, height, z);
  }
  return Plate(field.viewProjection * vec4f(p, 1), uv, p, face, station.zw);
}
@fragment fn fs_main(in: Plate) -> @location(0) vec4f {
  let flash = in.look.x;
  let today = in.look.y;
  let night = 1.0 - field.light;
  let edgePx = min(in.uv, 1.0 - in.uv) / max(fwidth(in.uv), vec2f(0.00001));
  let width = 1.0 + 0.9 * today + 0.6 * flash;
  let rim = 1.0 - smoothstep(width - 0.5, width + 0.6, min(edgePx.x, edgePx.y));
  let slate = mix(field.lift, field.lit, 0.07 + 0.06 * in.uv.y);
  // By day a pale cool-grey slab, a little darker toward its foot.
  let paper = mix(field.lift, field.lit, 0.05) * (0.86 + 0.09 * in.uv.y);
  let body = mix(slate, paper, field.light);
  let line = mix(emit(field.lit, (0.25 + 0.75 * today) * night), mix(vec3f(0.32, 0.36, 0.45), field.lit, 0.35 + 0.65 * today), field.light);
  var rgb = mix(body, line, rim * (0.55 + 0.45 * today));
  if (in.face != 0u) {
    rgb = mix(body, mix(line, vec3f(1.0), 0.5 * field.light), 0.6 + 0.3 * today);
  }
  rgb = mix(rgb, emit(field.lit, 1.6 * night), flash * (rim + select(0.0, 0.7, in.face != 0u)));
  rgb = mix(rgb, field.lit, 0.07 * flash);
  return vec4f(fade(rgb, in.world), 1);
}`

// Lines of light. Every link, strand and packet is a straight run between two points,
// widened in screen pixels so it stays crisp at any size. Styles: 0 a link, 1 a fibre
// strand, 2 a packet; ten more draws it dashed, for evidence switched off. At night light
// adds to what is beneath it, except a packet, a pulse and a line marked to cover, which
// hide what they cross so light never sums to white.
export const lines = /* wgsl */ `${view}
struct Line {
  @builtin(position) clip: vec4f,
  @location(0) @interpolate(linear) across: f32,
  @location(1) @interpolate(linear) along: f32,
  @location(2) world: vec3f,
  @location(3) @interpolate(flat) span: vec4f,
  @location(4) @interpolate(flat) tint: vec4f,
  @location(5) @interpolate(flat) motion: vec4f,
}
@vertex fn vs_main(
  @builtin(vertex_index) i: u32,
  @location(0) a: vec4f, @location(1) b: vec4f, @location(2) tint: vec4f, @location(3) motion: vec4f,
) -> Line {
  let corner = CORNERS[i];
  let start = field.viewProjection * vec4f(a.xyz, 1);
  let end = field.viewProjection * vec4f(b.xyz, 1);
  let run = screen(end) - screen(start);
  let size = max(length(run), 0.001);
  let direction = run / size;
  let normal = vec2f(-direction.y, direction.x);
  let style = b.w % 10.0;
  let half = a.w * field.pixel * 0.5;
  let reach = half * select(3.2, 1.0, style == 1.0) + 2.5 * field.pixel;
  let t = corner.x * 0.5 + 0.5;
  let cap = corner.x * reach;
  let clip = shift(mix(start, end, t), normal * corner.y * reach + direction * cap);
  return Line(
    clip, corner.y * reach, t * size + cap, mix(a.xyz, b.xyz, t),
    vec4f(size, half, style, select(0.0, 1.0, b.w >= 10.0)), tint, motion,
  );
}
@fragment fn fs_main(in: Line) -> @location(0) vec4f {
  let px = field.pixel;
  let extent = in.span.x;
  let half = in.span.y;
  let style = in.span.z;
  let beyond = max(max(-in.along, in.along - extent), 0.0);
  let d = length(vec2f(in.across, beyond));
  let night = 1.0 - field.light;
  let ink = in.tint.rgb;
  let strength = in.tint.a;
  let heat = in.motion.y;
  let glows = in.motion.z;
  let dash = select(1.0, step(fract(in.along / (8.0 * px)), 0.55), in.span.w > 0.5);
  var rgb = vec3f(0.0);
  var alpha = 0.0;
  var covers = max(field.light, in.motion.w);
  if (style == 1.0) {
    // A fibre: a fine bright core inside a soft sheath of its ink.
    let sheath = clamp(half + 0.5 * px - d, 0.0, px) / px * (1.0 - 0.45 * smoothstep(0.0, half, d));
    let core = clamp(min(0.75 * px, half) + 0.5 * px - d, 0.0, px) / px * dash;
    let jacket = mix(ink, field.ground, 0.15) * mix(0.55, 1.0, field.light);
    rgb = mix(jacket, emit(ink, night * (0.6 + 0.5 * heat)), core);
    alpha = max(sheath * mix(0.32, 0.22, field.light) * (0.7 + 0.3 * heat), core) * strength;
  } else if (style == 2.0) {
    // A packet of light: a bright capsule in a soft aura of its ink, brightest at its
    // leading end.
    let lead = clamp(in.along / max(extent, 1.0), 0.0, 1.0);
    let body = clamp(half + 0.5 * px - d, 0.0, px) / px;
    let aura = exp(-d * d / (half * half * 2.5 + px * px)) * 0.42;
    let tint = mix(emit(ink, 0.5 * night), mix(ink, vec3f(1.0), 0.3), field.light);
    rgb = mix(tint, glint(ink), body * (0.55 + 0.45 * lead));
    alpha = max(body, aura) * strength;
    covers = 1.0;
  } else {
    // A link: a thin line with a soft aura, and the travelling pulse as a short capsule.
    let core = clamp(half + 0.5 * px - d, 0.0, px) / px * dash;
    let aura = exp(-d * d / pow(half * 2.6 + 1.4 * px, 2.0)) * dash * glows;
    var pulse = 0.0;
    if (in.motion.x >= 0.0) {
      let ahead = in.along - in.motion.x * extent;
      pulse = select(1.0 - smoothstep(8.0 * px, 15.0 * px, -ahead), 1.0 - smoothstep(0.0, 2.5 * px, ahead), ahead > 0.0);
    }
    let capsule = pulse * clamp(half + 1.6 * px + 0.5 * px - d, 0.0, px) / px;
    rgb = mix(emit(ink, night * (0.3 + 0.6 * heat) * glows), ink * 0.9, field.light);
    rgb = mix(rgb, glint(ink), capsule);
    alpha = max(core * strength * (0.8 + 0.2 * heat), aura * mix(0.5, 0.2, field.light) * strength * (0.5 + 0.5 * heat));
    alpha = max(alpha, max(capsule, pulse * aura * 0.9));
    covers = max(covers, capsule);
  }
  alpha = clamp(alpha, 0.0, 1.0);
  if (alpha < 0.004) { discard; }
  let shown = fade(rgb, in.world);
  return vec4f(shown * alpha, alpha * covers);
}`

// Nodes are small spheres drawn on a square that faces the eye. Each keeps the depth of
// its own surface, so one resting on a plane's face is never cut by that plane.
// Styles: event, stream switched off, conclusion, stream tip, chain output, event switched off.
const bead = /* wgsl */ `${view}
struct Bead {
  @builtin(position) clip: vec4f,
  @location(0) local: vec2f,
  @location(1) @interpolate(flat) size: vec2f,
  @location(2) @interpolate(flat) tint: vec4f,
  @location(3) @interpolate(flat) live: vec4f,
  @location(4) @interpolate(flat) centre: vec3f,
}
fn off(style: f32) -> bool { return style == 1.0 || style == 5.0; }
// A node's radius on screen in pixels: never smaller than ${MIN_RADIUS} page pixels, and
// none for a node that is not there yet.
fn beadPixels(r: f32, presence: f32, w: f32) -> f32 {
  return select(0.0, max(${MIN_RADIUS}.0 * field.pixel, r * field.focal * field.viewport.y * 0.5 / w) * presence, r > 0.0);
}
fn bead(i: u32, body: vec4f, tint: vec4f, live: vec4f, reach: f32, front: bool) -> Bead {
  let centre = field.viewProjection * vec4f(body.xyz, 1);
  let radius = beadPixels(body.w, live.x, centre.w);
  let world = radius * centre.w * 2.0 / (field.focal * field.viewport.y);
  var at = centre;
  if (front) { at = field.viewProjection * vec4f(body.xyz + normalize(field.eye - body.xyz) * world, 1); }
  let local = CORNERS[i] * (radius * reach + 2.0 * field.pixel);
  return Bead(shift(at, local), local, vec2f(radius, world), tint, live, body.xyz);
}
`

export const spheres = /* wgsl */ `${bead}
struct Surface { @location(0) colour: vec4f, @builtin(frag_depth) depth: f32 }
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) body: vec4f, @location(1) tint: vec4f, @location(2) live: vec4f) -> Bead {
  return bead(i, body, tint, live, 1.0, false);
}
@fragment fn fs_main(in: Bead) -> Surface {
  let radius = in.size.x;
  let d = length(in.local);
  if (radius <= 0.0 || d > radius + 0.5 * field.pixel) { discard; }
  let cover = clamp((radius - d) / field.pixel + 0.5, 0.0, 1.0);
  let q = in.local / max(radius, 0.0001);
  let z = sqrt(max(0.0, 1.0 - min(dot(q, q), 1.0)));
  let toward = normalize(field.eye - in.centre);
  let surface = in.centre + (field.right * q.x - field.up * q.y + toward * z) * in.size.y;
  let at = field.viewProjection * vec4f(surface, 1);
  let style = in.tint.w;
  let ink = in.tint.rgb;
  let charge = in.live.y;
  let focus = in.live.z;
  let flash = max(0.0, in.live.w);
  let night = 1.0 - field.light;
  let n = vec3f(q.x, -q.y, z);
  let sun = normalize(vec3f(-0.45, 0.7, 0.55));
  let diffuse = max(0.0, dot(n, sun));
  let gleam = pow(max(0.0, dot(n, normalize(sun + vec3f(0.0, 0.0, 1.0)))), 28.0);
  let edge = 1.0 - z;
  // A stream's tip glows more quietly than an event, so the tips at today stay apart.
  let quiet = select(1.0, 0.55, style == 3.0);
  let energy = (0.45 + 0.9 * charge + 0.5 * focus + 0.9 * flash) * quiet;
  let dark = mix(emit(ink, energy) * (0.5 + 0.5 * z), vec3f(1.0), 0.4 * pow(z, 5.0) * (0.35 + charge) * quiet * quiet);
  let day = mix(ink * (0.74 + 0.3 * diffuse), ink * 0.6, edge * edge * 0.6) + vec3f(0.6 * gleam);
  var rgb = mix(dark, day, field.light);
  let rho = length(q);
  if (style == 2.0 || style == 4.0) {
    // An output reads as a lens: a fine ring of ground inside its sphere.
    rgb = mix(rgb, mix(field.ground, ink, 0.25), stroke((rho - 0.56) * radius / field.pixel, 1.3));
  }
  if (off(style)) {
    // Switched off: a hollow bead whose ink stays on a dashed rim, still there to press.
    let around = atan2(q.y, q.x) / 6.2831853 + 0.5;
    let dashes = max(6.0, floor(6.2831853 * radius / (6.0 * field.pixel)));
    let rim = smoothstep(0.62, 0.74, rho) * step(fract(around * dashes), 0.62);
    let hollow = mix(field.ground, ink, 0.14 + 0.12 * focus);
    rgb = mix(hollow, mix(emit(ink, night * (0.4 + 0.5 * focus)), ink * 0.9, field.light), rim);
  }
  return Surface(vec4f(fade(rgb, in.centre), cover), at.z / at.w);
}`

// The light around each node: its glow, the ring of a chosen node, the burst of an edit
// and the conclusion's second ring. It never covers the sphere itself.
export const halos = /* wgsl */ `${bead}
@vertex fn vs_main(@builtin(vertex_index) i: u32, @location(0) body: vec4f, @location(1) tint: vec4f, @location(2) live: vec4f) -> Bead {
  return bead(i, body, tint, live, 3.4, true);
}
@fragment fn fs_main(in: Bead) -> @location(0) vec4f {
  let radius = in.size.x;
  if (radius <= 0.0) { discard; }
  let px = field.pixel;
  let d = length(in.local);
  let style = in.tint.w;
  let charge = in.live.y;
  let focus = in.live.z;
  let flash = max(0.0, in.live.w);
  let lit = select(1.0, 0.0, off(style));
  let terminal = select(0.0, 1.0, style == 2.0);
  let outside = max(0.0, d - radius) / max(radius * 0.85, 5.0 * px);
  let quiet = select(1.0, 0.15, style == 3.0);
  let glow = exp(-outside * outside * 2.2) * step(radius, d)
    * (lit * (0.32 + 0.5 * charge + 0.35 * terminal) * quiet + 0.45 * focus + 0.6 * flash);
  let chosen = stroke((d - radius - 3.5 * px) / px, 1.4) * focus;
  let burst = stroke((d - radius * (1.0 + 2.2 * (1.0 - flash))) / px, 1.8) * flash;
  let second = stroke((d - radius * 1.5) / px, 1.2) * terminal * lit * (0.55 + 0.45 * charge);
  let alpha = clamp(max(glow * mix(1.0, 0.42, field.light), max(chosen, max(burst, second))), 0.0, 1.0);
  if (alpha < 0.004) { discard; }
  let night = 1.0 - field.light;
  let rgb = mix(emit(in.tint.rgb, night * (0.6 + 0.8 * charge + 0.6 * flash)), in.tint.rgb, field.light);
  return vec4f(fade(rgb, in.centre) * alpha, alpha * field.light);
}`

// The theme, and how strongly the picture blooms at the size it is drawn.
const paper = "struct Paper { light: f32, bloom: f32 }"

export const bright = /* wgsl */ `${paper}
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var srcSampler: sampler;
@group(0) @binding(2) var<uniform> paper: Paper;

fn highlight(uv: vec2f) -> vec3f {
  let colour = textureSampleLevel(src, srcSampler, uv, 0).rgb;
  let peak = max(colour.r, max(colour.g, colour.b));
  let chroma = peak - min(colour.r, min(colour.g, colour.b));
  // Only what is lit past full strength blooms. Daylight keeps the pale paper clear.
  let mask = mix(1.0, smoothstep(0.10, 0.40, chroma), paper.light);
  return colour * mask * smoothstep(0.85, 1.5, peak);
}

@fragment fn fs_main(@location(0) uv: vec2f) -> @location(0) vec4f {
  // Sample the four quadrants before downsampling so narrow lines survive the bloom pass.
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
  let lit=base+halo*mix(0.75,0.12,paper.light)*sqrt(paper.bloom);
  // At night light past full strength keeps its hue, so where it sums it never clips to white.
  let kept=lit/max(1.0,max(lit.r,max(lit.g,lit.b)));
  return vec4f(mix(kept,lit,paper.light),1);
}`
