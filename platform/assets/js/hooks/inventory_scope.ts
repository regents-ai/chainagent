import {createTimer} from "animejs"
import {still} from "./motion/shared"
import {streamView} from "../telemetry/inventory_flow"
import {color, number, riders, type Data} from "../telemetry/inventory_scene"
import {clamp} from "../telemetry/palette"

export function mountInventory(root: HTMLElement) {
  const find = <T extends Element = HTMLElement>(key: string) => root.querySelector<T>(`[data-${key}]`)!
  const scene = find<SVGSVGElement>("scene")
  const choose = find<HTMLSelectElement>("choose")
  const source = find<HTMLAnchorElement>("source")
  const controls = new AbortController()
  const options = {signal: controls.signal}
  const camera = {yaw: 0.52, pitch: 1}
  const motion = matchMedia("(prefers-reduced-motion: reduce)")
  let paused = still(root),
    visible = false,
    online = true
  let loaded: Data, data: Data
  let record = -1,
    lane = -1,
    following = true
  let elapsed = 0,
    newArrival = false,
    last = 0
  let serialized: string | undefined
  let draw: ReturnType<typeof riders> | undefined
  const graph = () => data.mode === "riders"
  const current = () => data.events[record]
  const channel = () => data.inputs.findIndex((input) => input.key === current()?.input)
  const render = () => draw?.(elapsed, record, lane)
  const streams = streamView(root, refresh, controls.signal)
  const buttons = root.querySelectorAll<HTMLButtonElement>("[data-step]")

  function status() {
    const stale = !!root.querySelector(".iv-warning")
    const collection = data.mode === "pulls" ? "My pulls" : "Public Lake"
    const title = graph() ? "Published Take" : collection
    find("status").textContent = !online ? "Offline" : stale ? "Stale" : title
    find("stats").textContent = graph()
      ? `${data.inputs.length} inputs · ${data.events.length} records`
      : loaded.events.length
        ? `Latest ${loaded.events.length} · ${newArrival ? "New" : paused ? "Paused" : "Replay"}`
        : "No arrivals"
    find("play").textContent = paused ? "Play" : "Pause"
    find("follow").setAttribute("aria-pressed", String(following))
  }

  function inspect() {
    const item = current()
    const input = data.inputs[lane]
    const count = data.events.length
    const empty = graph()
      ? count ? "No evidence attributed to this input." : "No evidence recorded for this Take."
      : loaded.events.length
        ? "No arrivals match this view. Reset the view to see all sources."
        : data.mode === "pulls"
          ? "Pull a saved feed to see your items here."
          : "No arrivals in the last 72 hours."
    find("number").textContent = graph()
      ? input
        ? "Input " + number(lane)
        : "Unassigned"
      : data.mode === "pulls"
        ? "Only you"
        : "Arrival"
    find("position").textContent = item ? `${record + 1} / ${count}` : "—"
    find("kind").textContent = graph()
      ? item?.delta === 1
        ? "↑ Supports"
        : item?.delta === -1
          ? "↓ Challenges"
          : "— No effect"
      : item?.publisher || "Waiting"
    find("title").textContent = item?.title || empty
    find("detail").textContent = item
      ? [item.detail, item.label].filter(Boolean).join(" · ") || "No summary supplied."
      : input?.description || ""
    find("title").parentElement!.scrollTop = 0
    find("time").textContent = item
      ? new Date(item.at).toISOString().slice(5, 19).replace("T", " ") + " UTC"
      : ""
    find("time").setAttribute("datetime", item?.at || "")
    source.hidden = !item?.url
    if (item?.url) source.href = item.url
    else source.removeAttribute("href")
    choose.value = String(graph() ? lane : record)
    root.style.setProperty("--iv-accent", lane >= 0 ? color(lane) : "var(--rd-gold)")
    for (const button of buttons)
      button.disabled =
        count === 0 ||
        (record >= 0 &&
          (record + Number(button.dataset.step) < 0 || record + Number(button.dataset.step) >= count))
    status()
    render()
  }

  function select(i: number, follow = false) {
    following = follow
    record = i
    lane = channel()
    inspect()
  }

  function pick(i: number, follow = false) {
    const key = data.inputs[i]?.key ?? null
    following = follow
    lane = i
    record = data.events.map((item) => item.input).lastIndexOf(key)
    inspect()
  }

  function rebuild() {
    if (!graph()) {
      draw = streams.draw(data.events)
      render()
      return
    }
    const width = Math.max(300, scene.clientWidth),
      height = scene.clientHeight
    if (!height) return
    scene.setAttribute("viewBox", `0 0 ${width} ${height}`)
    scene.replaceChildren()
    draw = riders(scene, data, width, height, camera)
    render()
  }

  function update() {
    if (serialized === root.dataset.scope) {
      status()
      return
    }
    serialized = root.dataset.scope!
    const next = JSON.parse(serialized) as Data
    const reset = data?.mode !== next.mode || data?.take !== next.take
    loaded = next
    loaded.events.sort((a, b) => Date.parse(a.at) - Date.parse(b.at))
    if (reset) {
      elapsed = 0
      following = true
      newArrival = false
      camera.yaw = 0.52
      camera.pitch = 1
      streams.reset()
    }
    show(!reset)
  }

  function refresh() {
    elapsed = 0
    newArrival = false
    show(false)
  }

  function show(incoming: boolean) {
    const selected = data && current()?.id
    const previous = data?.events
    data = loaded.mode === "riders" ? loaded : {...loaded, events: streams.filter(loaded)}
    const latest = data.events.at(-1)
    if (incoming && !graph() && latest && !previous.some((e) => e.id === latest.id)) {
      newArrival = true
      elapsed = 0
    }
    choose.replaceChildren()
    if (graph()) {
      data.inputs.forEach((input, i) => choose.add(new Option(number(i) + "  " + input.name, String(i))))
      if (data.events.some((e) => !e.input)) choose.add(new Option("Other evidence", "-1"))
    } else {
      for (let i = data.events.length - 1; i >= 0; i--) choose.add(new Option(data.events[i].title, String(i)))
      if (!data.events.length) choose.add(new Option("No arrivals", "-1"))
    }
    choose.disabled = !choose.options.length || (!graph() && !data.events.length)
    draw = undefined
    const saved = data.events.findIndex((item) => item.id === selected)
    if (!following && saved >= 0) select(saved)
    else if (!following && graph() && lane >= 0) pick(lane)
    else if (graph() && data.events.length === 0) pick(0, true)
    else select(data.events.length - 1, true)
    rebuild()
  }

  function tick() {
    const time = performance.now()
    const dt = Math.min((time - last) / 1000, 0.1)
    last = time
    elapsed += dt
    if (newArrival && elapsed >= 3) {
      newArrival = false
      status()
    }
    const n = data.events.length
    if (following && n && !graph()) {
      const active = Math.floor((n - 1 + elapsed / 3) % n)
      if (record !== active) {
        select(active, true)
        return
      }
    }
    render()
  }
  const timer = createTimer({loop: true, duration: 60000, autoplay: false, frameRate: 30, onUpdate: tick})
  function sync() {
    if (visible && !paused && !document.hidden) timer.resume()
    else timer.pause()
    status()
  }
  const visibility = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    sync()
  })
  const resize = new ResizeObserver(rebuild)
  document.addEventListener("visibilitychange", sync, options)
  motion.addEventListener(
    "change",
    () => {
      paused = still(root)
      sync()
    },
    options,
  )
  choose.addEventListener(
    "change",
    () => (graph() ? pick(Number(choose.value)) : select(Number(choose.value))),
    options,
  )
  function holdSource() {
    following = false
    status()
  }
  source.addEventListener("focus", holdSource, options)
  source.addEventListener("pointerenter", holdSource, options)
  root.addEventListener(
    "click",
    (e) => {
      const button = (e.target as Element).closest("button")
      if (!button) return
      const d = button.dataset
      if (d.play !== undefined) {
        paused = !paused
        sync()
      }
      if (d.reset !== undefined) {
        if (graph()) {
          camera.yaw = 0.52
          camera.pitch = 1
          rebuild()
        } else {
          streams.reset()
          refresh()
        }
      }
      if (d.site !== undefined || d.outlet !== undefined) {
        const matches = (i: number) => streams.matches(d, data.events[i])
        const start = !following && matches(record) ? record : data.events.length
        for (let step = 1; step <= data.events.length; step++) {
          const i = (start + data.events.length - step) % data.events.length
          if (matches(i)) {
            select(i)
            break
          }
        }
      }
      if (d.follow !== undefined) {
        elapsed = 0
        if (data.events.length) select(data.events.length - 1, true)
      }
      if (d.step) select(record < 0 ? data.events.length - 1 : record + Number(d.step))
    },
    options,
  )

  let drag: {x: number; y: number; yaw: number; pitch: number; target: Element; moved: boolean} | undefined
  scene.addEventListener(
    "pointerdown",
    (e) => {
      if (e.button !== 0 || !e.isPrimary) return
      drag = {x: e.clientX, y: e.clientY, ...camera, target: e.target as Element, moved: false}
      scene.setPointerCapture(e.pointerId)
    },
    options,
  )
  scene.addEventListener(
    "pointermove",
    (e) => {
      if (!drag || !e.isPrimary) return
      const dx = e.clientX - drag.x,
        dy = e.clientY - drag.y
      if (Math.hypot(dx, dy) < 5 && !drag.moved) return
      drag.moved = true
      camera.yaw = clamp(drag.yaw + dx / 220, -1, 1)
      camera.pitch = clamp(drag.pitch + dy / 330, 0.65, 1.05)
      rebuild()
    },
    options,
  )
  scene.addEventListener(
    "pointerup",
    (e) => {
      if (!drag || !e.isPrimary) return
      const {target, moved} = drag
      drag = undefined
      if (moved) return
      const dot = target.closest<SVGElement>("[data-record]")
      const track = target.closest<SVGElement>("[data-input]")
      if (dot) select(Number(dot.dataset.record))
      else if (track) pick(Number(track.dataset.input))
    },
    options,
  )
  scene.addEventListener(
    "pointercancel",
    () => {
      drag = undefined
    },
    options,
  )
  update()
  resize.observe(scene)
  resize.observe(find("channels"))
  visibility.observe(root)
  return {
    update,
    connection(value: boolean) {
      online = value
      status()
    },
    destroy() {
      controls.abort()
      timer.cancel()
      resize.disconnect()
      visibility.disconnect()
    },
  }
}
