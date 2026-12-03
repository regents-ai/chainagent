// The homepage Workbench: the composer clears and the list shows the new row once the
// server has added it, an importance slider shows its proposed value while the change
// travels, the chain tabs follow the arrow keys, and the row just pressed is marked.

type WorkbenchHook = {
  el: HTMLElement
  handleEvent(event: string, callback: (payload: {id: string}) => void): unknown
  listeners?: AbortController
}

export const HomeWorkbench = {
  mounted(this: WorkbenchHook) {
    const workbench = this.el
    this.listeners = new AbortController()
    const {signal} = this.listeners

    this.handleEvent("home:evidence-added", ({id}) => {
      const list = document.getElementById(`home-wb-node-${id}`)?.closest<HTMLOListElement>(".home-wb__list")
      if (!list) return
      workbench.querySelector<HTMLInputElement>("#home-wb-input")!.value = ""
      if (list.scrollHeight > list.clientHeight) list.scrollTop = list.scrollHeight
    })

    // The input owns the visitor's proposed weight. The conclusion and the picture keep
    // showing the LiveView's last calculation until the change comes back.
    workbench.addEventListener("input", event => {
      const input = event.target
      if (!(input instanceof HTMLInputElement) || !input.matches(".home-wb__range")) return
      const output = input.form?.querySelector<HTMLOutputElement>("output")
      if (output) output.value = input.value
      const share = (input.valueAsNumber - Number(input.min)) / (Number(input.max) - Number(input.min))
      input.style.setProperty("--fill", `${100 * share}%`)
    }, {signal})

    workbench.addEventListener("keydown", event => {
      if (!(event.target instanceof HTMLButtonElement) || event.target.getAttribute("role") !== "tab") return
      const tabs = Array.from(workbench.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
      const index = tabs.indexOf(event.target)
      const next = {
        Home: 0, End: tabs.length - 1,
        ArrowLeft: (index + tabs.length - 1) % tabs.length, ArrowRight: (index + 1) % tabs.length,
      }[event.key]
      if (next === undefined) return
      event.preventDefault()
      tabs[next]!.focus()
      tabs[next]!.click()
    }, {signal})

    workbench.addEventListener("click", event => {
      const row = event.target instanceof Element && event.target.closest(".home-wb__row-btn")?.closest<HTMLElement>("[data-node-id]")
      if (!row) return
      const previous = workbench.querySelector<HTMLElement>('[data-just-toggled="true"]')
      if (previous) previous.dataset.justToggled = "false"
      row.dataset.justToggled = "true"
    }, {signal})
  },
  destroyed(this: WorkbenchHook) {
    this.listeners?.abort()
  },
}
