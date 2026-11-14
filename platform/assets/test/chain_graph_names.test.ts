// Invariant: a node's name moves below the node only for a line that really runs
// through where the name would stand (chain_graph/view.ts). A line crosses a box when
// any part of it lies inside: passing through, starting or ending inside, or lying
// wholly within; one that stops short, passes by, or runs along beside it does not.
import {describe, expect, it} from "vitest"
import {crosses} from "../js/chain_graph/view"

// A name's start: 80 wide and 18 tall, with its top left corner at (100, 100).
const name = [100, 100, 180, 118] as const

describe("a line through a name", () => {
  it("crosses when it passes through, starts or ends inside, or lies within", () => {
    expect(crosses([90, 90, 200, 130], name)).toBe(true)
    expect(crosses([140, 60, 140, 160], name)).toBe(true)
    expect(crosses([60, 110, 220, 110], name)).toBe(true)
    expect(crosses([140, 110, 300, 300], name)).toBe(true)
    expect(crosses([0, 0, 120, 105], name)).toBe(true)
    expect(crosses([120, 105, 160, 112], name)).toBe(true)
  })

  it("does not cross when it stops short, passes by, or runs beside", () => {
    expect(crosses([0, 0, 95, 95], name)).toBe(false)
    expect(crosses([60, 90, 220, 90], name)).toBe(false)
    expect(crosses([190, 60, 190, 160], name)).toBe(false)
    expect(crosses([90, 140, 200, 120], name)).toBe(false)
    expect(crosses([200, 100, 260, 40], name)).toBe(false)
  })

  it("reads the same either way along the line", () => {
    for (const [x0, y0, x1, y1] of [[90, 90, 200, 130], [0, 0, 95, 95], [140, 60, 140, 160], [90, 140, 200, 120]]) {
      expect(crosses([x1!, y1!, x0!, y0!], name)).toBe(crosses([x0!, y0!, x1!, y1!], name))
    }
  })
})
