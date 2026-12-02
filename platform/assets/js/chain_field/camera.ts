import {orbitRig, perspective, rigPose, viewMatrices} from "vgpu/scene"
import type {Vec3} from "./model"

export const FOV = 30
// The server's still is drawn in a 760 × 320 view box. A narrower box keeps the same
// horizontal view, as the still does when it fits the width, so the whole time axis stays in.
export const STILL_ASPECT = 760 / 320

export type FieldCamera = {
  matrix: Float32Array
  focal: number
  eye: Vec3
  right: Vec3
  up: Vec3
}

// Half the vertical field of view, as a tangent.
const reach = (aspect: number) => Math.tan(FOV * Math.PI / 360) * Math.max(1, STILL_ASPECT / aspect)

/** How far a camera turned to (yaw, pitch) must stand from the centre to hold every point in frame. */
export function fitDistance(points: readonly Vec3[], yaw: number, pitch: number, aspect: number): number {
  const tan = reach(aspect)
  const sy = Math.sin(yaw), cy = Math.cos(yaw), sp = Math.sin(pitch), cp = Math.cos(pitch)
  let distance = 0
  for (const [x, y, z] of points) {
    const toward = cp * sy * x + sp * y + cp * cy * z
    const across = Math.abs(cy * x - sy * z) / (tan * aspect)
    const upward = Math.abs(cp * y - sp * (sy * x + cy * z)) / tan
    distance = Math.max(distance, toward + Math.max(across, upward))
  }
  return distance
}

// Orbits the scene's centre.
export function fieldCamera(view: {yaw: number; pitch: number; distance: number}, aspect: number): FieldCamera {
  const half = Math.atan(reach(aspect))
  const rig = orbitRig({yaw: view.yaw, pitch: view.pitch, distance: view.distance, target: [0, 0, 0]})
  const pose = rigPose(rig, {position: new Float32Array(3), quaternion: new Float32Array(4)})
  const projection = perspective({fov: half * 360 / Math.PI, near: 0.5, far: 60}, aspect, new Float32Array(16))
  const matrices = {view: new Float32Array(16), viewProjection: new Float32Array(16)}
  viewMatrices(pose, projection, matrices)
  const m = matrices.view
  return {
    matrix: matrices.viewProjection,
    focal: 1 / Math.tan(half),
    eye: [pose.position[0]!, pose.position[1]!, pose.position[2]!],
    right: [m[0]!, m[4]!, m[8]!],
    up: [m[1]!, m[5]!, m[9]!],
  }
}
