import {FOV} from "./camera"
import {CHAMFER, DEPTH, HEIGHT, WIDTH} from "./model"

const view = /* wgsl */ `
struct Field {
  viewProjection: mat4x4f,
  eye: vec3f,
  time: f32,
  right: vec3f,
  light: f32,
  up: vec3f,
  aspect: f32,
  ground: vec3f,
  flow: f32,
  plus: vec3f,
  flashIndex: f32,
  minus: vec3f,
  flashTime: f32,
  hoveredLane: f32,
  hoveredIndex: f32,
  hoveredChain: f32,
  selectedChain: f32,
}
@group(0) @binding(0) var<uniform> field: Field;
const FOCAL: f32 = ${(1 / Math.tan(FOV * Math.PI / 360)).toFixed(8)};
const QUAD = array<vec2f, 6>(
  vec2f(0,-1),vec2f(1,-1),vec2f(1,1),vec2f(0,-1),vec2f(1,1),vec2f(0,1)
);
fn fog(rgb: vec3f, lane: f32) -> vec3f {
  return mix(rgb, field.ground, min(0.83, lane * 0.14));
}
fn arrival(index: f32) -> f32 {
  let pulse = fract(field.time * field.flow + index * 0.27);
  return exp(-pulse * 14.0);
}
`

export const backdrop = /* wgsl */ `${view}
struct Screen { @builtin(position) p: vec4f, @location(0) ndc: vec2f }
@vertex fn vs_main(@builtin(vertex_index) i: u32) -> Screen {
  let p = array<vec2f,3>(vec2f(-1,-1),vec2f(3,-1),vec2f(-1,3))[i];
  return Screen(vec4f(p,0.999,1),p);
}
@fragment fn fs_main(in: Screen) -> @location(0) vec4f {
  let ray = cross(field.up,field.right) + (field.right * in.ndc.x * field.aspect + field.up * in.ndc.y) / FOCAL;
  let dist = (field.eye.y + 1.93) / max(-ray.y,0.0001);
  let plane = field.eye.xz + dist * ray.xz;
  let lines = abs(fract(plane * 0.5 + 0.5) - 0.5) / max(fwidth(plane * 0.5),vec2f(0.0001));
  let grid = 1.0 - smoothstep(0.0,1.0,min(lines.x,lines.y));
  let dotMark = 1.0 - smoothstep(0.4,1.9,max(lines.x,lines.y));
  let fade = exp(-length(plane * vec2f(0.065,0.11))) * smoothstep(0.0,0.15,-ray.y);
  let r = length((plane - vec2f(1.0,0.0)) * vec2f(0.85,1.0));
  let ring = 1.0 - smoothstep(0.2,1.4,abs(r-5.9)/max(fwidth(r),0.0001));
  let mark = vec3f(0.44,0.46,0.47);
  let ink = (0.15*grid + 0.33*dotMark + 0.12*ring) * fade;
  let wash = 0.034 * exp(-0.035*r*r) * (1.0-field.light);
  return vec4f(mix(field.ground,mark,ink) + wash * vec3f(0.28,0.74,0.80),1);
}`

// Each monolith is one machined octagonal housing. Its foot, recessed shaft, seal and lid
// are rings of one watertight mesh, so every perspective reveals real side and top faces.
const rings = [
  [-HEIGHT,0.85], [-0.79,1], [-0.67,1], [-0.61,0.8], [-0.55,0.91],
  [0.51,0.91], [0.59,1], [0.73,1], [HEIGHT,0.82],
]
export const HOUSING_VERTICES = ((rings.length - 1) * 6 + 3) * 8
export const housing = /* wgsl */ `${view}
const PROFILE = array<vec2f,${rings.length}>(${rings.map(([h,s]) => `vec2f(${h},${s})`).join(",")});
const W = ${WIDTH}; const D = ${DEPTH}; const C = ${CHAMFER};
const RIM = array<vec2f,8>(vec2f(-W+C,-D),vec2f(W-C,-D),vec2f(W,-D+C),vec2f(W,D-C),vec2f(W-C,D),vec2f(-W+C,D),vec2f(-W,D-C),vec2f(-W,-D+C));
struct Shell {
  @builtin(position) clip: vec4f, @location(0) local: vec3f, @location(1) normal: vec3f,
  @location(2) uv: vec2f, @location(3) colour: vec4f, @location(4) params: vec4f,
}
@vertex fn vs_main(@builtin(vertex_index) i:u32,@location(0) body:vec4f,@location(1) tint:vec4f,@location(2) info:vec4f) -> Shell {
  let sideVertices = ${(rings.length - 1) * 6 * 8}u;
  var p:vec3f; var n:vec3f; var uv:vec2f;
  if (i < sideVertices) {
    let face = (i/6u)%8u;
    let lower = PROFILE[i/48u]; let upper = PROFILE[i/48u+1u];
    let q = QUAD[i%6u] * vec2f(1,0.5) + vec2f(0,0.5);
    let a = RIM[face]; let b = RIM[(face+1u)%8u];
    let base = mix(a,b,q.x); let band = mix(lower,upper,q.y);
    p = vec3f(base.x * band.y, band.x, base.y * band.y);
    let across = vec3f(b.x-a.x,0,b.y-a.y);
    let rise = vec3f(base.x*(upper.y-lower.y),upper.x-lower.x,base.y*(upper.y-lower.y));
    n = normalize(cross(rise,across)); uv = q;
  } else {
    let lid = i-sideVertices; let sector = lid/3u; let corner = lid%3u;
    let base = select(RIM[(sector+corner-1u)%8u]*0.82,vec2f(0),corner==0u);
    p = vec3f(base.x,${HEIGHT},base.y); n=vec3f(0,1,0); uv=vec2f(0.5);
  }
  return Shell(field.viewProjection*vec4f(body.xyz+p*body.w,1),p,n,uv,tint,info);
}
@fragment fn fs_main(in:Shell)->@location(0) vec4f {
  let side = 1.0-step(0.98,in.normal.y);
  let edgeDist = min(in.uv,1.0-in.uv)/max(fwidth(in.uv),vec2f(0.00001));
  let rim = (1.0-smoothstep(0.25,1.3,min(edgeDist.x,edgeDist.y))) * side;
  let impulse = select(0.0, max(0.0,1.0-field.flashTime*1.5),abs(in.params.y-field.flashIndex)<0.25 && in.params.x==0.0);
  let focus = select(0.0,0.13,in.params.x == field.selectedChain)
            + select(0.0,0.42,in.params.x == field.hoveredChain)
            + select(0.0,0.65,in.params.x == field.hoveredLane && in.params.y == field.hoveredIndex);
  let flash = min(1.0,impulse + focus);
  let powered = in.colour.a;
  let energy = (0.25 + 0.58*arrival(in.params.y))*powered + flash;
  let light = 0.46 + 0.54*max(0.0,dot(in.normal,normalize(vec3f(-0.4,0.85,0.52))));
  let metal = mix(vec3f(0.16,0.19,0.20),vec3f(0.45,0.48,0.50),field.light);
  let lines = abs(fract(in.local.y * 12.0)-0.5);
  let grooves = smoothstep(0.28,0.47,lines) * (1.0-smoothstep(0.38,0.5,abs(in.local.y)));
  let seal = smoothstep(0.58,0.61,in.local.y)*(1.0-smoothstep(0.65,0.7,in.local.y));
  let r = length(in.local.xz);
  let lidRing = 1.0-smoothstep(0.004,0.012+fwidth(r),min(abs(r-0.28),abs(r-0.36)));
  let mark = (1.0-smoothstep(0.028,0.048,abs(in.local.z))) * step(abs(in.local.x),0.16);
  let plusMark = max(mark,(1.0-smoothstep(0.028,0.048,abs(in.local.x)))*step(abs(in.local.z),0.16));
  let etch = (lidRing+select(mark,plusMark,in.params.z>0.0))*(1.0-side);
  let casing = mix(metal,in.colour.rgb,0.24*powered) * light * (1.0-0.25*grooves);
  let colour = mix(casing,in.colour.rgb,max(rim*0.77,clamp(seal*side+etch,0.0,1.0))) + in.colour.rgb*(seal*side+rim*0.3)*energy*(1.0-field.light);
  let verdict = select(field.minus,field.plus,in.params.z > 0.0);
  let aura = in.params.w * ((1.0-side)*(0.30+0.65*etch) + 0.5*seal*side);
  let synthesis = verdict * (1.1 + 0.42*arrival(in.params.y) + impulse);
  let lit = mix(mix(colour,in.colour.rgb,0.48*flash),synthesis,clamp(aura,0.0,1.0));
  let dimmed = mix(mix(lit,field.ground,0.42*(1.0-powered)),lit,min(1.0,focus));
  return vec4f(fog(dimmed,in.params.x),1);
}`

// Each instance is a short section of a conductor. Packet heads and their tapering tails
// share a clock with the arrival flash on the destination housing.
export const conduits = /* wgsl */ `${view}
struct Ribbon { @builtin(position) clip:vec4f, @location(0) uv:vec2f, @location(1) tint:vec3f, @location(2) info:vec4f }
fn packet(t:f32,info:vec4f)->f32 {
  let convergence = info.w == 2.0;
  let clock=field.time*field.flow+info.y*0.27+select(info.z,0.0,convergence);
  let tail=fract(clock-t);
  let intensity=select(1.0,info.z,convergence);
  return select(intensity*exp(-tail*mix(19.0,30.0,min(1.0,info.w))),0.0,info.w==3.0);
}
@vertex fn vs_main(@builtin(vertex_index) i:u32,@location(0) start:vec4f,@location(1) end:vec4f,@location(2) colour:vec4f,@location(3) info:vec4f)->Ribbon {
  let q=QUAD[i]; let center=mix(start.xyz,end.xyz,q.x);
  let normal=normalize(cross(end.xyz-start.xyz,field.eye-center));
  let t=mix(start.w,end.w,q.x);
  let width=colour.w*(1.0+select(2.4,0.45,info.w==1.0)*packet(t,info));
  let world=center+normal*q.y*width;
  return Ribbon(field.viewProjection*vec4f(world,1),vec2f(t,q.y),colour.rgb,info);
}
@fragment fn fs_main(in:Ribbon)->@location(0) vec4f {
  let light=packet(in.uv.x,in.info);
  let crossSection=sqrt(max(0.0,1.0-in.uv.y*in.uv.y));
  let running=mix(0.38,0.64,min(in.info.w,1.0))+light*0.98;
  let colour=mix(field.ground,in.tint,clamp(running*crossSection,0.0,1.0))+in.tint*light*(1.0-field.light)*0.45;
  let head=light*crossSection*select(1.0,0.25,in.info.w==1.0);
  let lit=colour+head*mix(in.tint+vec3f(0.35),-0.38*in.tint,field.light);
  let focus = select(1.0,1.10,in.info.x==field.selectedChain) + select(0.0,0.5,in.info.x==field.hoveredChain);
  let conduit = select(1.0,1.0+light*0.9,in.info.w==2.0);
  let opacity = select(1.0,0.35,in.info.w==3.0);
  return vec4f(fog(lit*focus*conduit,in.info.x),opacity*smoothstep(0.0,0.33,crossSection));
}`

export const emissions = /* wgsl */ `${view}
struct Glyph { @builtin(position) clip:vec4f, @location(0) uv:vec2f, @location(1) life:f32, @location(2) sign:f32, @location(3) ring:f32 }
@vertex fn vs_main(@builtin(vertex_index) i:u32,@location(0) origin:vec4f,@location(1) flight:vec4f,@location(2) timing:vec4f)->Glyph {
  let uv = QUAD[i]*vec2f(2,1)-vec2f(1,0);
  let age = select(fract(field.time*0.32+timing.x),clamp((field.time-timing.y)*0.85,0.0,1.0),timing.y>=0.0);
  let center = origin.xyz + flight.xyz*age + vec3f(0,0.15*age*age,0);
  let radius = select(timing.z*(0.92+age*0.16),timing.z*(0.65+age*2.2),timing.w>0.5);
  let world=center+(field.right*uv.x+field.up*uv.y)*radius;
  return Glyph(field.viewProjection*vec4f(world,1),uv,age,origin.w,timing.w);
}
fn sdBox(p:vec2f,b:vec2f)->f32 {
  let q=abs(p)-b; return length(max(q,vec2f(0)))+min(max(q.x,q.y),0.0);
}
fn sdMinus(p:vec2f)->f32 { return sdBox(p,vec2f(0.78,0.22)); }
fn sdPlus(p:vec2f)->f32 { return min(sdBox(p,vec2f(0.78,0.21)),sdBox(p,vec2f(0.21,0.78))); }
@fragment fn fs_main(in:Glyph)->@location(0) vec4f {
  let signDist=select(sdMinus(in.uv),sdPlus(in.uv),in.sign>0.0);
  let d=select(signDist,abs(length(in.uv)-0.84)-0.032,in.ring>0.5);
  let aa=max(fwidth(d)*0.7,0.02);
  let alpha=(1.0-smoothstep(-aa,aa,d))*(1.0-smoothstep(0.75,1.0,in.life))*select(1.0,0.4,in.ring>0.5);
  if(alpha<0.01){discard;}
  let red=field.minus*mix(2.0,1.18,field.light);
  let green=field.plus*(1.0+0.35*(1.0-field.light));
  return vec4f(select(red,green,in.sign>0.0),alpha);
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
  // A silver packet can bloom at night. Daylight keeps the neutral paper clear.
  let mask = mix(1.0, smoothstep(0.10, 0.40, chroma), paper.light);
  return colour * mask * smoothstep(0.35, 0.86, peak);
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
