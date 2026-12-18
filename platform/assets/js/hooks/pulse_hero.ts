import {animate, createScope, type JSAnimation} from "animejs"
import {EASE_OUT, play, rest, still} from "./motion/shared"
import {mountMap} from "./semantic_map"

const period = 7000

// Pulse already renders a public miniature for every question. Reuse its
// payload in one full-size map, without a server round trip on every turn.
export function mountHero(root: HTMLElement) {
  const page = root.closest("article")!
  const events = new AbortController()
  const options = {signal: events.signal}
  const scope = createScope({root})
  const motion = matchMedia("(prefers-reduced-motion: reduce)")
  const find = (selector: string) => root.querySelector<HTMLElement>(selector)!
  const all = (selector: string) => Array.from(root.querySelectorAll<HTMLElement>(selector))
  const title = find("h1")
  const graph = find("[data-drawing]")
  const caption = find("[data-selection]")
  const dialog = find("[data-source-dialog]") as HTMLDialogElement
  const nodeDialog = find("[data-node-dialog]") as HTMLDialogElement
  const slides = () => all("[data-story]").map(b => b.dataset.story!)
  let selected = "", map: ReturnType<typeof mountMap>
  let connected = true, visible = false, paused = false, hovering = false, touching = false
  let timer: number | undefined, progress: JSAnimation | undefined
  let bar: HTMLElement | undefined

  scope.add("arrive", (direction: number) => {
    play(title, {opacity: {from: 0.1}, x: {from: 26 * direction}, duration: 470, ease: EASE_OUT})
    play([graph, caption], {opacity: {from: 0.08}, y: {from: 10}, duration: 590, ease: EASE_OUT})
  })
  scope.add("count", (target: HTMLElement) => {
    progress = animate(target, {scaleX: [0, 1], ease: "linear", duration: period})
  })

  function stop() {
    window.clearTimeout(timer)
    timer = undefined
    progress?.revert()
    progress = undefined
  }

  function schedule() {
    const toggle = find("[data-autoplay]")
    const quiet = still(root)
    const label = paused ? "Play carousel" : "Pause carousel"
    if (toggle) {
      toggle.hidden = quiet
      toggle.title = label
      toggle.setAttribute("aria-label", label)
      toggle.toggleAttribute("data-paused", paused)
    }
    const running = toggle && !quiet && !paused && connected && visible && !document.hidden &&
      !dialog.open && !nodeDialog.open && !hovering && !touching && !root.matches(":has(:focus-visible)") && root.dataset.feedPaused !== "true"
    title.setAttribute("aria-live", running ? "off" : "polite")
    if (!running) return stop()
    if (timer !== undefined) return
    if (bar) scope.methods.count(bar)
    timer = window.setTimeout(() => turn(1, true), period)
  }

  function show(id: string, direction = 0) {
    const buttons = all("[data-story]")
    const index = buttons.findIndex(b => b.dataset.story === id)
    const active = all("[data-question]").find(item => item.dataset.question === id)!
    const changed = id !== selected
    const nextBar = buttons[index]?.querySelector("i") ?? undefined
    if (changed || bar !== nextBar) stop()
    bar = nextBar
    selected = id
    root.dataset.ink = String(Math.max(0, index))
    for (const item of all("[data-question]")) item.setAttribute("aria-hidden", String(item !== active))
    for (const button of buttons) button.setAttribute("aria-current", String(button.dataset.story === id))
    for (const button of page.querySelectorAll<HTMLElement>("[data-preview-question]")) {
      const current = String(button.dataset.previewQuestion === id)
      button.setAttribute("aria-pressed", current)
      button.closest(".pulse-choice")!.setAttribute("aria-current", current)
    }
    find("[data-stats-label]").textContent = active.dataset.stats!
    const mini = document.getElementById("pulse-mini-" + id)!
    root.dataset.route = "/chains/" + id
    root.dataset.mapData = mini.dataset.mapData!
    find("[data-explore]").setAttribute("href", root.dataset.route)
    if (changed) {
      // Drop the previous turn's animations before measuring the next graph.
      scope.refresh()
      rest([graph, title, caption])
      find("[data-tip]").hidden = true
    }
    if (map) map.update()
    else map = mountMap(root)
    if (changed && direction && !still(root)) scope.methods.arrive(direction)
    schedule()
  }

  function turn(step: number, move: boolean) {
    const ids = slides()
    const at = ids.indexOf(selected)
    const next = at < 0 ? (step > 0 ? 0 : ids.length - 1) : (at + step + ids.length) % ids.length
    show(ids[next], move ? step : 0)
  }

  function update() {
    const current = all("[data-question]").find(item => item.dataset.question === selected)
    show(current?.dataset.question ?? root.dataset.hero!)
  }

  page.addEventListener("click", e => {
    const button = (e.target as Element).closest("button")
    if (!button) return
    const {turn: step, story, previewQuestion, autoplay} = button.dataset
    if (step) turn(Number(step), e.detail > 0)
    if (story || previewQuestion) {
      const id = (story || previewQuestion)!
      const direction = slides().indexOf(id) < slides().indexOf(selected) ? -1 : 1
      show(id, e.detail > 0 ? direction : 0)
      if (previewQuestion) root.scrollIntoView({block: "start"})
    }
    if (autoplay !== undefined) { paused = !paused; schedule() }
  }, options)
  root.addEventListener("keydown", e => {
    if (dialog.open || nodeDialog.open || (e.target as Element).matches("input,select") || e.defaultPrevented || e.altKey || e.ctrlKey || e.metaKey || slides().length < 2) return
    if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return
    e.preventDefault()
    turn(e.key === "ArrowRight" ? 1 : -1, false)
  }, options)
  const hover = (e: PointerEvent) => {
    if (!hovering && e.pointerType === "mouse") { hovering = true; schedule() }
  }
  root.addEventListener("pointerenter", hover, options)
  root.addEventListener("pointermove", hover, options)
  root.addEventListener("pointerleave", () => { hovering = false; schedule() }, options)
  root.addEventListener("pointerdown", () => { touching = true; schedule() }, options)
  const release = () => { if (touching) { touching = false; schedule() } }
  for (const name of ["pointerup", "pointercancel"]) window.addEventListener(name, release, options)
  dialog.addEventListener("close", schedule, options)
  nodeDialog.addEventListener("close", schedule, options)
  root.addEventListener("focusin", schedule, options)
  root.addEventListener("focusout", () => queueMicrotask(schedule), options)
  motion.addEventListener("change", schedule, options)
  document.addEventListener("visibilitychange", schedule, options)
  const preference = new MutationObserver(schedule)
  preference.observe(document.documentElement, {subtree: true, attributes: true, attributeFilter: ["data-motion"]})
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    schedule()
  })
  observer.observe(root)
  update()
  return {
    update,
    connection(on: boolean) {
      connected = on
      if (on) map.resume()
      else map.pause()
      schedule()
    },
    destroy() {
      connected = false
      stop()
      scope.revert()
      map.destroy()
      events.abort()
      observer.disconnect()
      preference.disconnect()
    },
  }
}
