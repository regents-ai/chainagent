import {prepareShader} from "@vgpu/wgsl/prepare"
import {describe, expect, it} from "vitest"
import {STILL_TIME, nextTime} from "../js/chain_field/model"
import * as shaders from "../js/chain_field/shaders"

describe("the evidence network", () => {
  it("prepares every scene and bloom pass with a reflected fragment entry point", () => {
    const passes = Object.entries(shaders).filter(([, source]) => typeof source === "string") as [string, string][]
    expect(passes.map(([name]) => name).sort()).toEqual(["backdrop", "blur", "bright", "discs", "dots", "finish", "links", "rings"])
    for (const [name, source] of passes) {
      const prepared = prepareShader(source, `chain_field_${name}.wgsl`)
      expect(prepared.version).toBe(2)
      expect(prepared.reflection.entryPoints.map(entry => entry.stage)).toContain("fragment")
    }
  })

  it("freezes reduced motion at a composed instant and bounds the first step after a suspension", () => {
    for (const elapsed of [0, 0.016, 10, 800]) expect(nextTime(0, elapsed, true)).toBe(STILL_TIME)
    expect(nextTime(5, -3, false)).toBe(5)
    expect(nextTime(5, 0.016, false)).toBeCloseTo(5.016)
    expect(nextTime(5, 800, false)).toBeLessThan(5.1)
  })
})
