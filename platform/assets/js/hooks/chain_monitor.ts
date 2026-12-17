import {still} from "./motion/shared"
import type {Hook} from "../hook_composition"
import {monitorScene} from "../telemetry/monitor_scene"

function mount(root: HTMLDialogElement) {
  const get = <T extends HTMLElement = HTMLElement>(selector: string) => root.querySelector<T>(selector)!
  const all = (selector: string) => [...root.querySelectorAll<HTMLElement>(selector)]
  const events = new AbortController()
  const options = {signal: events.signal}
  root.removeAttribute("open")
  root.showModal()
  const demo = root.dataset.demo === "true"
  let online = true
  let timer: number | undefined
  let following = true
  let filter = "all"
  let rows = all("[data-event]").reverse()
  const scene = monitorScene(root, rows)
  let current: string | undefined
  let picked = scene.selected || undefined
  let enteredFull = false

  function status() {
    const state = !online ? "Offline" : root.dataset.stale === "true" ? "Stale" :
      timer ? "Replay" : following ? (demo ? "Demo" : "Live") : "Inspecting"
    const badge = get("[data-status]")
    badge.textContent = state
    badge.dataset.state = state
    const play = get("[data-play]")
    if (play) {
      play.querySelector("span")!.textContent = timer ? "Pause" : "Replay"
      play.setAttribute("aria-pressed", String(!!timer))
    }
  }

  function stop() {
    clearInterval(timer)
    timer = undefined
    status()
  }

  function reveal(el: HTMLElement) {
    const list = el.parentElement!
    const row = el.getBoundingClientRect(), box = list.getBoundingClientRect()
    if (row.top < box.top || row.bottom > box.bottom) list.scrollTop += row.top - box.top - box.height / 3
  }

  function inspect(id: string, index: number, row?: HTMLElement) {
    const nodes = all("[data-node]")
    const node = nodes.find(n => n.dataset.node === id) ?? nodes[0]
    const nodeId = node.dataset.node!
    for (const n of nodes) n.setAttribute("aria-pressed", String(n === node))
    reveal(node)
    scene.focus(nodeId, row?.dataset.origin, index, !!row)
    const info = get("[data-info]")
    get("[data-code]").textContent = node.querySelector("b")!.textContent
    get("[data-title]").textContent = node.title
    get("[data-title]").title = node.title
    info.textContent = row
      ? row.querySelector("b")!.textContent + " · " + row.querySelector("time")!.dateTime.slice(0,19).replace("T", " ") + " UTC"
      : node.dataset.meta!
    const details = get("[data-detail]")
    details.textContent = row?.dataset.description ?? ""
    details.title = details.textContent
    const inspector = get<HTMLAnchorElement>("[data-inspect]")
    inspector.hidden = !node.dataset.href
    inspector.href = node.dataset.href || ""
    inspector.textContent = nodeId.startsWith("att-") ? "Open chain ↗" : "Open node ↗"
    const source = get<HTMLAnchorElement>("[data-source]")
    source.hidden = !row?.dataset.sourcePath
    source.href = row?.dataset.sourcePath || ""
    source.textContent = row?.dataset.sourcePath ? row.title + " ↗" : ""
  }

  function show(index: number, pick?: string) {
    const row = rows[index]
    current = row?.dataset.event
    picked = pick
    const seek = get<HTMLInputElement>("[data-seek]")
    if (seek) {
      seek.value = String(index)
      seek.setAttribute("aria-valuetext", (index+1) + " of " + rows.length + " · " + (row?.title ?? ""))
      get("[data-position]").textContent = (index + 1) + " / " + rows.length
      all(".cm-bars i").forEach((bar, i) => {
        bar.classList.toggle("cm-past", i <= index)
        bar.classList.toggle("cm-active", i === index)
      })
      get<HTMLButtonElement>('[data-step="-1"]').disabled = index <= 0
      get<HTMLButtonElement>('[data-step="1"]').disabled = index === rows.length - 1
    }
    for (const r of rows) r.setAttribute("aria-pressed", String(!pick && r === row))
    if (row && !pick && !row.hidden) reveal(row)
    inspect(pick ?? row?.dataset.target ?? "claim", index, pick ? undefined : row)
    status()
  }

  function filterLog(next: string) {
    filter = next
    for (const tab of all("[data-filter]")) tab.setAttribute("aria-pressed", String(tab.dataset.filter === filter))
    for (const r of rows) {
      r.hidden = (filter === "agents" && r.dataset.machine !== "true") ||
        (filter === "decisions" && r.dataset.decision !== "true")
    }
    get("[data-no-events]").hidden = filter === "all" || !rows.length || rows.some(r => !r.hidden)
  }
  const index = () => rows.findIndex(r => r.dataset.event === current)
  function seekTo(i: number) {
    if (rows[i]?.hidden) filterLog("all")
    following = false
    stop()
    show(i)
  }
  function replay() {
    if (timer) return stop()
    following = false
    filterLog("all")
    if (index() >= rows.length - 1) show(0)
    if (rows.length < 2) return
    timer = window.setInterval(() => {
      const next = index() + 1
      if (next < rows.length) show(next)
      if (demo && next === rows.length) show(0)
      else if (!demo && next >= rows.length - 1) stop()
    }, 1250)
    status()
  }

  const full = get<HTMLButtonElement>("[data-full]")
  function syncFullscreen() {
    full.hidden = !document.fullscreenEnabled
    full.setAttribute("aria-label", document.fullscreenElement ? "Exit fullscreen" : "Enter fullscreen")
    enteredFull = enteredFull && !!document.fullscreenElement
  }
  syncFullscreen()
  document.addEventListener("fullscreenchange", syncFullscreen, options)
  root.addEventListener("cancel", e => { e.preventDefault(); get("[data-exit]").click() }, options)
  root.addEventListener("input", e => {
    const input = e.target as HTMLInputElement
    if (input.matches("[data-seek]")) seekTo(input.valueAsNumber)
  }, options)
  root.addEventListener("click", e => {
    const btn = (e.target as Element).closest<HTMLElement>("button, [data-map] [data-pick]")
    if (!btn) return
    const d = btn.dataset
    if (d.node || d.pick || d.event || d.jump) {
      const body = get(".cm-body")
      if (get(".cm-detail").getBoundingClientRect().top < body.getBoundingClientRect().top) {
        body.scrollTop = 0
      }
    }
    if (btn === full) {
      if (document.fullscreenElement) void document.exitFullscreen()
      else void document.documentElement.requestFullscreen().then(() => { enteredFull = true }).catch(() => { full.hidden = true })
    } else if (d.node || d.pick) {
      following = false
      stop()
      show(index(), d.node || d.pick)
    } else if (d.jump) seekTo(rows.findIndex(r => r.dataset.event === d.jump))
    else if (d.event) seekTo(rows.indexOf(btn))
    else if (d.step) seekTo(index() + Number(d.step))
    else if (d.filter) {
      if (timer) stop()
      filterLog(d.filter)
    }
    else if (btn.hasAttribute("data-play")) replay()
    else if (btn.hasAttribute("data-latest")) {
      stop()
      following = true
      filterLog("all")
      show(rows.length - 1)
    }
  }, options)
  document.addEventListener("visibilitychange", () => { if (document.hidden) stop() }, options)
  following = !picked
  if (demo && !still(root)) {
    const selected = rows.findIndex(row => row.dataset.target === picked)
    show(selected >= 0 ? selected : Math.floor(rows.length * .55))
    replay()
  } else show(rows.length - 1, picked)
  return {
    update() {
      syncFullscreen()
      rows = all("[data-event]").reverse()
      scene.update(rows)
      filterLog(filter)
      const i = index()
      show(following || i < 0 ? rows.length - 1 : i, picked)
    },
    disconnect() { online = false; stop(); scene.pause() },
    reconnect() { online = true; status(); scene.resume() },
    destroy() {
      clearInterval(timer)
      events.abort()
      scene.destroy()
      if (enteredFull && document.fullscreenElement) void document.exitFullscreen()
      root.close()
    },
  }
}

type MonitorHook = {el: HTMLDialogElement; monitor: ReturnType<typeof mount>}
export const ChainMonitor: Hook = {
  mounted(this: MonitorHook) { this.monitor = mount(this.el) },
  updated(this: MonitorHook) { this.monitor.update() },
  disconnected(this: MonitorHook) { this.monitor.disconnect() },
  reconnected(this: MonitorHook) { this.monitor.reconnect() },
  destroyed(this: MonitorHook) { this.monitor.destroy() },
}
