// The homepage demo: the chain tabs follow the arrow keys, and an importance slider
// fills its track up to the visitor's proposed value while the change travels.

type WorkbenchHook = {
  el: HTMLElement
  listeners?: AbortController
}

export const HomeWorkbench = {
  mounted(this: WorkbenchHook) {
    const demo = this.el
    this.listeners = new AbortController()
    const {signal} = this.listeners

    // The input owns the visitor's proposed weight. The thesis and the picture keep
    // showing the LiveView's last calculation until the change comes back.
    demo.addEventListener("input", event => {
      const input = event.target
      if (!(input instanceof HTMLInputElement) || !input.matches(".chain-pic__range")) return
      const output = input.form?.querySelector<HTMLOutputElement>("output")
      if (output) output.value = input.value
      const share = (input.valueAsNumber - Number(input.min)) / (Number(input.max) - Number(input.min))
      input.style.setProperty("--fill", `${100 * share}%`)
    }, {signal})

    demo.addEventListener("keydown", event => {
      if (!(event.target instanceof HTMLButtonElement) || event.target.getAttribute("role") !== "tab") return
      const tabs = Array.from(demo.querySelectorAll<HTMLButtonElement>('[role="tab"]'))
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
  },
  destroyed(this: WorkbenchHook) {
    this.listeners?.abort()
  },
}
