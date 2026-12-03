import {prepareShader} from "@vgpu/wgsl/prepare"
import {describe, expect, it} from "vitest"
import {momentOf} from "../js/chain_field/director"
import {TRAVEL, chipAt, chipOffset, nextTime, packetsAt} from "../js/chain_field/model"
import * as shaders from "../js/chain_field/shaders"

describe("the evidence network", () => {
  it("prepares every scene and bloom pass with a reflected fragment entry point", () => {
    const passes = Object.entries(shaders).filter(([, source]) => typeof source === "string") as [string, string][]
    expect(passes.map(([name]) => name).sort()).toEqual(["backdrop", "blur", "bright", "finish", "halos", "lines", "plates", "spheres"])
    for (const [name, source] of passes) {
      const prepared = prepareShader(source, `chain_field_${name}.wgsl`)
      expect(prepared.version).toBe(2)
      expect(prepared.reflection.entryPoints.map(entry => entry.stage)).toContain("fragment")
    }
  })

  it("bounds the first step after a suspension", () => {
    expect(nextTime(5, -3)).toBe(5)
    expect(nextTime(5, 0.016)).toBeCloseTo(5.016)
    expect(nextTime(5, 800)).toBeLessThan(5.1)
  })

  it("plays the opening once, then repeats the quiet cycle", () => {
    expect(momentOf(0)).toBe(0)
    expect(momentOf(3)).toBe(3)
    for (const seconds of [20, 61.5, 3600]) {
      expect(momentOf(seconds + 5)).toBeCloseTo(momentOf(seconds))
      expect(momentOf(seconds)).toBeGreaterThan(5)
      expect(momentOf(seconds)).toBeLessThan(11)
    }
  })

  it("keeps packets on their strand, and each chip on one packet from start to today", () => {
    for (const clock of [0, 1.3, 7.9, 42]) {
      const packets = packetsAt(clock, 0.7)
      expect(packets.length).toBeGreaterThan(0)
      for (const at of packets) {
        expect(at).toBeGreaterThanOrEqual(0)
        expect(at).toBeLessThan(1)
      }
    }
    const offset = chipOffset(1)
    for (let clock = 0; clock < 60; clock += 0.37) {
      const ride = chipAt(clock, offset, 4)
      if (!ride) continue
      expect(packetsAt(clock, offset).some(at => Math.abs(at - ride.at) < 1e-9)).toBe(true)
    }
  })

  it("shows the feed's items in order, one per ride, then starts again", () => {
    const offset = chipOffset(0)
    const items: number[] = []
    for (let clock = 0; clock < 80; clock += 0.25) {
      const ride = chipAt(clock, offset, 4)
      if (ride && items.at(-1) !== ride.item) items.push(ride.item)
    }
    const start = items.indexOf(0)
    expect(items.slice(start, start + 6)).toEqual([0, 1, 2, 3, 0, 1])
    expect(chipAt(TRAVEL * 1.25 - offset + TRAVEL + 0.1, offset, 4)).toBeUndefined()
  })
})
