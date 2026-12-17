// Only explicit device saves belong here. Account follows stay in Research.
type Question = {q: string; trigger: string}
type Saved = {ids: string[]; questions: Question[]}
const key = "chainagent.watching.v1"
function read(): Saved {
  try {
    const saved = JSON.parse(localStorage.getItem(key) || "{}")
    if (Array.isArray(saved.ids) && Array.isArray(saved.questions)) return saved
  } catch {
    /* Storage is optional in private browsing. */
  }
  return {ids: [], questions: []}
}

type WatchHook = {
  el: HTMLElement
  pushEventTo: (target: HTMLElement, event: string, data: Saved) => void
  dispose?: () => void
  sync?: () => void
}

function mount(this: WatchHook) {
  const root = this.el
  const id = root.dataset.watch
  const controller = new AbortController()
  const options = {signal: controller.signal}
  const status = (text: string) => {
    const label = root.querySelector("#watch-status")
    if (label) label.textContent = text
    else root.title = text
  }
  const sync = () => {
    const saved = read()
    if (id) root.setAttribute("aria-pressed", String(saved.ids.includes(id)))
    else this.pushEventTo(root, "device", saved)
  }
  const write = (saved: Saved, message: string) => {
    try {
      localStorage.setItem(key, JSON.stringify(saved))
      status(message)
      window.dispatchEvent(new Event("chainagent-watch"))
    } catch {
      status("This browser couldn’t save the watch.")
    }
  }
  root.addEventListener(
    "click",
    (e) => {
      const button = (e.target as Element).closest("button")
      if (!button) return
      const {removeQuestion, removeChain, saveBrief} = button.dataset
      const saved = read()
      if (id || removeChain) {
        const target = id || removeChain!
        const adding = !!id && !saved.ids.includes(target)
        saved.ids = adding ? [target, ...saved.ids] : saved.ids.filter((i) => i !== target)
        write(saved, adding ? "Saved in Watching" : "Removed from this device")
      } else if (removeQuestion !== undefined) {
        saved.questions = saved.questions.filter((item) => item.q !== removeQuestion)
        write(saved, "Removed from this device")
      } else if (saveBrief !== undefined) {
        const data = new FormData(button.form!)
        const q = String(data.get("question")).trim()
        const trigger = String(data.get("trigger")).trim()
        if (q) {
          saved.questions = [{q, trigger}, ...saved.questions.filter((item) => item.q !== q)]
          write(saved, "Saved on this device")
        }
      }
    },
    options,
  )
  window.addEventListener(
    "storage",
    (e) => {
      if (e.key === key) sync()
    },
    options,
  )
  window.addEventListener("chainagent-watch", sync, options)
  this.dispose = () => controller.abort()
  this.sync = sync
  sync()
}
export const WatchDesk = {
  mounted: mount,
  reconnected(this: WatchHook) {
    this.sync?.()
  },
  updated(this: WatchHook) {
    if (this.el.dataset.watch) this.sync?.()
  },
  destroyed(this: WatchHook) {
    this.dispose?.()
  },
}
