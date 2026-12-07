/**
 * The guided tour's light, drawn by one fullscreen shader on a clear canvas
 * over the dimmed page (tour/renderer.ts).
 */
export const tourWgsl = /* wgsl */ `
struct Params {
  size: vec2f,
  scale: f32,
  run: f32,
  hole: vec4f,
  light: vec4f,
  radius: f32,
}

@group(0) @binding(0) var<uniform> params: Params;

const PI = 3.14159265;

fn outside(p: vec2f, half: vec2f, corner: f32) -> f32 {
  let q = abs(p) - half + corner;
  return length(max(q, vec2f(0.0))) + min(max(q.x, q.y), 0.0) - corner;
}

fn round_ring(p: vec2f, half: vec2f) -> f32 {
  let size = half * 2.0;
  let q = clamp(p + half, vec2f(0.0), size);
  let gaps = vec4f(abs(p.y + half.y), abs(p.x - half.x), abs(p.y - half.y), abs(p.x + half.x));
  let nearest = min(min(gaps.x, gaps.y), min(gaps.z, gaps.w));
  var along = 0.0;
  if (nearest == gaps.x) {
    along = q.x;
  } else if (nearest == gaps.y) {
    along = size.x + q.y;
  } else if (nearest == gaps.z) {
    along = size.x + size.y + (size.x - q.x);
  } else {
    along = 2.0 * size.x + size.y + (size.y - q.y);
  }
  return along / max(2.0 * (size.x + size.y), 1.0);
}

@fragment fn fs_main(@builtin(position) position: vec4f) -> @location(0) vec4f {
  let s = params.scale;
  let half = params.hole.zw;
  if (half.x < 1.0 || half.y < 1.0) {
    return vec4f(0.0);
  }
  let p = position.xy - params.hole.xy;
  let d = outside(p, half, params.radius);
  if (d < 0.0) {
    return vec4f(0.0);
  }

  let gap = abs(fract(round_ring(p, half) - params.run + 0.5) - 0.5);
  let spark = exp(-(gap * gap) / 0.003) * sin(PI * params.run);

  let ring = 1.0 - smoothstep(2.0 * s, 3.5 * s, d);
  let glow = exp(-d / (5.0 * s));
  let a = clamp(0.22 * glow + spark * (0.65 * glow + 0.35 * ring), 0.0, 1.0);

  let room = min(min(position.x, params.size.x - position.x), min(position.y, params.size.y - position.y));
  return vec4f(params.light.rgb * a, a) * smoothstep(0.0, 3.0 * s, room);
}
`
