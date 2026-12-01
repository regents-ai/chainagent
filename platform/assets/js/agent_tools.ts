function applyFilter(dialog: HTMLDialogElement) {
  const active = dialog.querySelector<HTMLButtonElement>('[data-agent-tools-filter][aria-pressed="true"]')
  const category = active?.dataset.agentToolsFilter ?? "all"
  const search = dialog.querySelector<HTMLInputElement>("[data-agent-tools-search]")
  const query = (search?.value ?? "").trim().toLowerCase()
  const items = dialog.querySelectorAll<HTMLElement>("[data-tool-category]")
  let shown = 0

  for (const tool of items) {
    const categoryOk = category === "all" || tool.dataset.toolCategory === category
    const text = tool.dataset.toolSearch ?? tool.textContent?.toLowerCase() ?? ""
    const queryOk = query === "" || text.includes(query)
    const match = categoryOk && queryOk
    tool.hidden = !match
    if (match) shown += 1
  }

  const count = dialog.querySelector<HTMLElement>("[data-agent-tools-count]")
  if (count) count.textContent = `${shown} of ${items.length} tools`

  const empty = dialog.querySelector<HTMLElement>("[data-agent-tools-empty]")
  if (empty) empty.hidden = shown > 0
}

/** Native dialogs share one listener, including dialogs added by live navigation. */
export function installAgentTools() {
  document.addEventListener("click", event => {
    const target = event.target instanceof Element ? event.target : null
    const opener = target?.closest<HTMLButtonElement>("[data-agent-tools-open]")
    const dialog = opener && document.getElementById(opener.getAttribute("aria-controls") ?? "")
    if (dialog instanceof HTMLDialogElement) {
      const search = dialog.querySelector<HTMLInputElement>("[data-agent-tools-search]")
      if (search && search.value !== "") {
        search.value = ""
        applyFilter(dialog)
      }
      dialog.showModal()
      return
    }

    const shown = target?.closest<HTMLDialogElement>("dialog[data-agent-tools]")
    if (!shown) return
    if (target === shown || target?.closest("[data-agent-tools-close]")) {
      shown.close()
      return
    }

    const filter = target?.closest<HTMLButtonElement>("[data-agent-tools-filter]")
    if (!filter) return
    for (const button of shown.querySelectorAll("[data-agent-tools-filter]")) {
      button.setAttribute("aria-pressed", String(button === filter))
    }
    applyFilter(shown)
  })

  document.addEventListener("input", event => {
    const target = event.target instanceof HTMLInputElement ? event.target : null
    if (!target?.matches("[data-agent-tools-search]")) return
    const dialog = target.closest<HTMLDialogElement>("dialog[data-agent-tools]")
    if (dialog) applyFilter(dialog)
  })
}
