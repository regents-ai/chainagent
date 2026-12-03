/**
 * The lookup's deck of cards (`ChainagentWeb.Components.Lookup.deck`). The top
 * card follows a finger or a mouse sideways, 1:1 with a slight tilt, and shows
 * the word it would be kept as once it leans far enough. Thrown, or pulled far
 * enough, the way it leans, it presses that way's button under the deck (For or
 * Supports, Against or Disputes) at once and flies off at the speed it was thrown;
 * otherwise, flung back toward the middle included, it springs back. A button
 * pressed with a pointer sends the top card off its way too, and the arrow keys on
 * the focused deck press the buttons with nothing moving.
 *
 * The buttons do everything themselves: a person on a keyboard, or an agent, uses
 * them alone. A press is never held, deferred or swallowed; only the click that
 * ends a drag is, because a drag is not a press. With less motion asked for, a
 * card still follows the finger, and a choice takes it away at once.
 */
import {animate, createScope, spring, utils, type Scope} from "animejs"
import {GESTURE, dismisses, velocity, type Sample} from "./motion/gestures"
import {BASE, EASE_OUT, byPointer, still} from "./motion/shared"
import type {Hook} from "../hook_composition"

// Degrees of tilt for each pixel the card moves, and the most it tilts.
const TILT = 0.06
const MOST_TILT = 14
// How far a card leans before it shows the word it would be kept as.
const LEAN_PX = 24

type Way = -1 | 1

const WAYS: Record<Way, string> = {[-1]: "left", 1: "right"}

type DeckHook = {el: HTMLElement; scope?: Scope; cleanup?: () => void}

const tilt = (x: number) => Math.max(-MOST_TILT, Math.min(MOST_TILT, x * TILT))

// How far a card has moved sideways from where it rests, mid-flight included.
const shift = (card: HTMLElement) => new DOMMatrix(getComputedStyle(card).transform).m41

function lean(card: HTMLElement, x: number) {
  utils.set(card, {x, rotate: tilt(x)})
  if (Math.abs(x) < LEAN_PX) delete card.dataset.leaning
  else card.dataset.leaning = x > 0 ? "right" : "left"
}

function rest(card: HTMLElement) {
  card.style.removeProperty("transform")
  delete card.dataset.leaning
}

// The click a drag ends with is not a press.
function swallowClick(doc: Document) {
  const swallow = (event: Event) => {
    event.preventDefault()
    event.stopPropagation()
  }
  doc.addEventListener("click", swallow, {capture: true, once: true})
  setTimeout(() => doc.removeEventListener("click", swallow, {capture: true}), 0)
}

export const LookupDeck: Hook = {
  mounted(this: DeckHook) {
    const deck = this.el
    const doc = deck.ownerDocument
    const scope = createScope({root: deck})

    const top = () =>
      deck.querySelector<HTMLElement>(".lookup-card[data-depth='0']:not(.lookup-card--leaving, [data-thrown])")
    const choice = (way: string) => deck.querySelector<HTMLButtonElement>(`[data-throw='${way}']`)

    this.scope = scope.add(() => {
      // Off past the view's edge, leaving at the speed it was thrown and fading
      // as it goes.
      scope.add("fly", (card: HTMLElement, way: Way, from: number, speed: number) => {
        const to = way * doc.documentElement.clientWidth
        const leave = spring(GESTURE.release)
        if (to !== from) leave.velocity = (speed * 1000) / (to - from)
        animate(card, {x: [from, to], rotate: [tilt(from), way * MOST_TILT], opacity: [1, 0], ease: leave})
      })

      // Not thrown far enough: back to the middle.
      scope.add("settle", (card: HTMLElement, from: number) => {
        delete card.dataset.leaning
        animate(card, {
          x: [from, 0],
          rotate: [tilt(from), 0],
          ...GESTURE.snapBack,
          onComplete: () => rest(card),
        })
      })

      // Neither and Skip take the card away where it is.
      scope.add("fade", (card: HTMLElement) => {
        animate(card, {opacity: [1, 0], y: [0, 16], duration: BASE, ease: EASE_OUT})
      })
    })

    // A card leaving: at once with less motion asked for, else as `motion` says.
    const leave = (card: HTMLElement, motion: () => void) => {
      card.dataset.thrown = ""
      if (still(card)) utils.set(card, {opacity: 0})
      else motion()
    }

    // The finger has let go at `from`, moving at `speed` px/ms: a throw presses
    // its way's button, and anything else, or a button the page has turned off,
    // sends the card back.
    const release = (card: HTMLElement, from: number, speed: number, heldMs: number) => {
      const way = dismisses({
        offset: from,
        speed,
        heldMs,
        threshold: card.offsetWidth * GESTURE.sheetDismissFraction,
        leaves: 0,
      })
      // Kept only as the word it shows: a card pulled one way and flung back is a
      // change of mind, never the other choice.
      const press = way !== 0 && card.dataset.leaning === WAYS[way] ? choice(WAYS[way]) : null
      if (way === 0 || press === null || press.matches(":disabled")) {
        if (still(card)) rest(card)
        else scope.methods.settle(card, from)
        return
      }
      leave(card, () => scope.methods.fly(card, way, from, speed))
      press.click()
    }

    const grab = (event: PointerEvent) => {
      if (!event.isPrimary || event.button !== 0 || !(event.target instanceof Element)) return
      if (event.target.closest("a, button")) return
      const card = top()
      if (card === null || !card.contains(event.target)) return

      const startX = event.clientX
      const startY = event.clientY
      const downAt = event.timeStamp
      const samples: Sample[] = []
      let base = 0
      let dragging = false

      const move = (e: PointerEvent) => {
        if (e.pointerId !== event.pointerId) return
        const travel = e.clientX - startX
        if (!dragging) {
          if (Math.abs(travel) < GESTURE.slopPx) return
          // A move mostly up or down is the page scrolling.
          if (Math.abs(e.clientY - startY) > Math.abs(travel)) return stop()
          dragging = true
          // A card still going back from the last release is the finger's from here.
          base = shift(card)
          utils.remove(card)
          card.setPointerCapture(e.pointerId)
          doc.getSelection()?.removeAllRanges()
          doc.documentElement.toggleAttribute("data-dragging", true)
        }
        const at = base + travel
        samples.push({t: e.timeStamp, at})
        lean(card, at)
      }

      const up = (e: PointerEvent) => {
        if (e.pointerId !== event.pointerId) return
        stop()
        if (!dragging) return
        const at = shift(card)
        samples.push({t: e.timeStamp, at})
        release(card, at, velocity(samples), e.timeStamp - downAt)
        // After the throw's own press, which goes to the page.
        swallowClick(doc)
      }

      // The browser took the pointer, for a scroll or a pinch: the card goes back.
      const cancel = (e: PointerEvent) => {
        if (e.pointerId !== event.pointerId) return
        stop()
        if (dragging) release(card, shift(card), 0, 0)
      }

      function stop() {
        doc.documentElement.removeAttribute("data-dragging")
        doc.removeEventListener("pointermove", move)
        doc.removeEventListener("pointerup", up)
        doc.removeEventListener("pointercancel", cancel)
      }

      doc.addEventListener("pointermove", move)
      doc.addEventListener("pointerup", up)
      doc.addEventListener("pointercancel", cancel)
    }

    // A button pressed with a pointer sends the top card its way; the press
    // itself goes on to the page untouched.
    const pressed = (event: MouseEvent) => {
      if (!byPointer(event) || !(event.target instanceof Element)) return
      const way = event.target.closest<HTMLElement>("[data-throw]")?.dataset.throw
      const card = top()
      if (way === undefined || card === null) return
      if (way === "right" || way === "left") {
        const thrown: Way = way === "right" ? 1 : -1
        leave(card, () => scope.methods.fly(card, thrown, shift(card), 0))
      } else leave(card, () => scope.methods.fade(card))
    }

    // On the focused deck, the arrow keys press the way they point.
    const key = (event: KeyboardEvent) => {
      if (!(event.target instanceof Element) || !event.target.matches(".lookup-deck__stage")) return
      const way = event.key === "ArrowRight" ? "right" : event.key === "ArrowLeft" ? "left" : null
      const press = way && choice(way)
      if (!press) return
      event.preventDefault()
      press.click()
    }

    deck.addEventListener("pointerdown", grab)
    deck.addEventListener("click", pressed)
    deck.addEventListener("keydown", key)
    this.cleanup = () => {
      deck.removeEventListener("pointerdown", grab)
      deck.removeEventListener("click", pressed)
      deck.removeEventListener("keydown", key)
    }
  },

  destroyed(this: DeckHook) {
    this.cleanup?.()
    this.scope?.revert()
  },
}
