/**
 * Draws the guided tour's light with WebGPU through vgpu on a clear canvas
 * over the dimmed page (tour/shader.ts).
 */
import {prepareShader} from "@vgpu/wgsl/prepare"
import {effect, frame, surface} from "vgpu"

import type {IslandRenderer} from "../canvas_island"
import {asLight, type Rgb} from "../theme_switch/light"
import {pageDevice} from "../value_cards/shared_device"
import type {Box} from "./place"
import {tourWgsl} from "./shader"

export type TourPicture = {
  width: number
  height: number
  hole: Box | undefined
  radius: number
  run: number
  colours: {page: Rgb; ring: Rgb}
}

export type TourRenderer = IslandRenderer & {
  show(picture: TourPicture): void
}

export async function createTourRenderer(
  canvas: HTMLCanvasElement,
  size: readonly [number, number],
  onDeviceLost: () => void,
): Promise<TourRenderer> {
  let disposed = false
  const onLost = () => {
    if (!disposed) onDeviceLost()
  }
  const shared = await pageDevice.join(onLost)
  const gpu = shared.gpu

  try {
    const stage = surface(gpu, canvas, {autoResize: false, alphaMode: "premultiplied", label: "tour"})
    stage.resize([size[0], size[1]])
    const shader = effect(gpu, prepareShader(tourWgsl, "tour.wgsl"), {label: "tour.light"})
    await shader.compile(stage)

    let picture: TourPicture | undefined
    let lit: {colours: TourPicture["colours"]; light: Rgb} | undefined

    return {
      show(next) {
        picture = next
      },
      resize(width, height) {
        stage.resize([width, height])
      },
      step() {
        return false
      },
      present() {
        if (!picture) return
        const [width, height] = stage.size
        const scale = width / picture.width
        const {hole, radius, run, colours} = picture
        if (lit?.colours !== colours) lit = {colours, light: asLight(colours.ring, colours.page)}
        shader.set({
          params: {
            size: [width, height],
            scale,
            run,
            hole: hole
              ? [(hole.x + hole.w / 2) * scale, (hole.y + hole.h / 2) * scale, (hole.w / 2) * scale, (hole.h / 2) * scale]
              : [0, 0, 0, 0],
            light: [lit.light[0], lit.light[1], lit.light[2], 1],
            radius: radius * scale,
          },
        })
        frame(gpu, current => current.pass({target: stage, clear: [0, 0, 0, 0]}, shader))
      },
      settled() {
        return gpu.settled()
      },
      dispose() {
        if (disposed) return
        disposed = true
        shader.dispose()
        stage.dispose()
        pageDevice.leave(shared, onLost)
      },
    }
  } catch (error) {
    disposed = true
    pageDevice.leave(shared, onLost)
    throw error
  }
}
