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

function readBrief(form: HTMLFormElement) {
  const data = new FormData(form)
  return {question: String(data.get("question")), trigger: String(data.get("trigger"))}
}

// Saves belong to this browser. Handle them as soon as the page loads, even
// while LiveView is joining. Keep unfinished typing in memory for its first patch.
const opening = new AbortController()
let pending: ReturnType<typeof readBrief> | undefined

export function installDeviceWatches() {
  const form = document.querySelector<HTMLFormElement>("#watch-brief")
  if (form) {
    const remember = () => {
      pending = readBrief(form)
      form.querySelector<HTMLButtonElement>("[data-save-brief]")!.disabled = !pending.question.trim()
    }
    if ([...form.querySelectorAll("textarea")].some((field) => field.value !== field.defaultValue)) remember()
    form.addEventListener("input", remember, {signal: opening.signal})
  }

  document.addEventListener("click", (e) => {
    const button = (e.target as Element).closest<HTMLButtonElement>(
      "button[data-watch],button[data-remove-chain],button[data-remove-question],button[data-save-brief]",
    )
    if (!button) return
    const {watch: id, removeQuestion, removeChain, saveBrief} = button.dataset
    const root = button.closest<HTMLElement>("#watching") || button
    const saved = read()
    const status = (text: string) => {
      const label = root.querySelector("#watch-status")
      if (label) label.textContent = text
      else root.title = text
    }
    const write = (message: string) => {
      try {
        localStorage.setItem(key, JSON.stringify(saved))
        if (id) button.setAttribute("aria-pressed", String(saved.ids.includes(id)))
        status(message)
        window.dispatchEvent(new Event("chainagent-watch"))
      } catch {
        status("This browser couldn’t save the watch.")
      }
    }
    if (id || removeChain) {
      const target = id || removeChain!
      const adding = !!id && !saved.ids.includes(target)
      saved.ids = adding ? [target, ...saved.ids] : saved.ids.filter((i) => i !== target)
      write(adding ? "Saved in Watching" : "Removed from this device")
    } else if (removeQuestion !== undefined) {
      saved.questions = saved.questions.filter((item) => item.q !== removeQuestion)
      write("Removed from this device")
    } else if (saveBrief !== undefined) {
      const draft = readBrief(button.form!)
      const q = draft.question.trim()
      const trigger = draft.trigger.trim()
      if (q) {
        saved.questions = [{q, trigger}, ...saved.questions.filter((item) => item.q !== q)]
        write("Saved on this device")
      }
    }
  })
}

type WatchHook = {
  el: HTMLElement
  pushEventTo: (target: HTMLElement, event: string, data: Saved | ReturnType<typeof readBrief> | Record<string, never>) => void
  dispose?: () => void
  sync?: () => void
}

function mount(this: WatchHook) {
  const root = this.el
  const id = root.dataset.watch
  const controller = new AbortController()
  const options = {signal: controller.signal}
  const sync = () => {
    const saved = read()
    if (id) root.setAttribute("aria-pressed", String(saved.ids.includes(id)))
    else this.pushEventTo(root, "device", saved)
  }
  if (!id) {
    window.addEventListener("phx:brief:selected", () => {
      if (matchMedia("(max-width: 55rem)").matches) {
        const section = root.querySelector<HTMLElement>("#brief-focus")
        section?.focus({preventScroll: true})
        section?.scrollIntoView({block: "start"})
      }
    }, options)
    document.addEventListener("visibilitychange", () => {
      if (!document.hidden && root.querySelector("#morning")) this.pushEventTo(root, "refresh_brief", {})
    }, options)
    opening.abort()
    if (pending) {
      root.querySelector<HTMLTextAreaElement>("[name=question]")!.value = pending.question
      root.querySelector<HTMLTextAreaElement>("[name=trigger]")!.value = pending.trigger
      this.pushEventTo(root, "draft", pending)
      pending = undefined
    }
  }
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
