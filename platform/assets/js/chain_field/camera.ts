import {orbitRig, perspective, rigPose, viewMatrices} from "vgpu/scene"
import type {FieldCamera, Vec3} from "./model"

export const FOV = 38

export function fieldCamera(view: FieldCamera, aspect: number) {
  const rig = orbitRig({
    ...view,
    target: [0.3, 0.87, 0],
    distance: view.distance * Math.max(0.81, 1.83 / aspect),
  })
  const pose = rigPose(rig, {position: new Float32Array(3), quaternion: new Float32Array(4)})
  const projection = perspective({fov: FOV, near: 0.15, far: 160}, aspect, new Float32Array(16))
  const matrices = {view: new Float32Array(16), viewProjection: new Float32Array(16)}
  viewMatrices(pose, projection, matrices)
  const m = matrices.view
  const right: Vec3 = [m[0]!, m[4]!, m[8]!]
  const up: Vec3 = [m[1]!, m[5]!, m[9]!]
  const forward: Vec3 = [-m[2]!, -m[6]!, -m[10]!]
  const eye: Vec3 = [pose.position[0]!, pose.position[1]!, pose.position[2]!]
  return {matrix: matrices.viewProjection, eye, right, up, forward, aspect}
}

export function rayThrough(camera: ReturnType<typeof fieldCamera>, u: number, v: number): Vec3 {
  const slope = Math.tan(FOV * Math.PI / 360)
  const x = (2 * u - 1) * slope * camera.aspect
  const y = (1 - 2 * v) * slope
  const component = (i: number) => camera.forward[i]! + x * camera.right[i]! + y * camera.up[i]!
  return [component(0), component(1), component(2)]
}
