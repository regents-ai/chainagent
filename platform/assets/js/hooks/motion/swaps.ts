/**
 * A word the server swaps in place on a row already on the page, such as the
 * label Jev gives a Lake item or a keep's Approved or Removed, fades in rather
 * than blinking. The list carries `phx-hook="MotionSwap"` and a DOM id; each
 * row has a DOM id and its state in `data-swap`. When a row's state changes,
 * the parts the list names in `data-part` fade in, or the whole row when it
 * names none. A row that arrives or leaves is simply there or gone, and with
 * less motion asked for nothing moves.
 */
import {createScope, type Scope} from "animejs"
import {BASE, EASE_OUT, play, still} from "./shared"
import type {Hook} from "../../hook_composition"

type SwapHook = {el: HTMLElement; scope?: Scope; states?: Map<string, string | undefined>}

// The list's rows, each with a DOM id and its state.
const rows = (list: HTMLElement) => [...list.querySelectorAll<HTMLElement>("[id][data-swap]")]

// Each row's state, by its id.
const byId = (shown: HTMLElement[]) => new Map(shown.map(row => [row.id, row.dataset.swap]))

export const MotionSwap: Hook = {
  mounted(this: SwapHook) {
    const scope = createScope({root: this.el})
    this.states = byId(rows(this.el))

    this.scope = scope.add(() => {
      scope.add("fade", (parts: Element[]) => {
        play(parts, {opacity: {from: 0}, duration: BASE, ease: EASE_OUT})
      })
    })
  },

  updated(this: SwapHook) {
    const was = this.states ?? new Map()
    const shown = rows(this.el)
    this.states = byId(shown)
    if (still(this.el)) return

    const part = this.el.dataset.part
    const parts = shown
      .filter(row => was.has(row.id) && was.get(row.id) !== row.dataset.swap)
      .flatMap(row => (part ? [...row.querySelectorAll(part)] : [row]))
    if (parts.length > 0) this.scope?.methods.fade(parts)
  },

  destroyed(this: SwapHook) {
    this.scope?.revert()
  },
}
