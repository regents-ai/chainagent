/** Native dialogs share one listener, including dialogs added by live navigation. */
export function installAgentTools() {
  document.addEventListener("click", event => {
    const target = event.target instanceof Element ? event.target : null
    const opener = target?.closest<HTMLButtonElement>("[data-agent-tools-open]")
    const dialog = opener && document.getElementById(opener.getAttribute("aria-controls") ?? "")
    if (dialog instanceof HTMLDialogElement) {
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
    const category = filter.dataset.agentToolsFilter
    for (const button of shown.querySelectorAll("[data-agent-tools-filter]")) {
      button.setAttribute("aria-pressed", String(button === filter))
    }
    for (const tool of shown.querySelectorAll<HTMLElement>("[data-tool-category]")) {
      tool.hidden = category !== "all" && tool.dataset.toolCategory !== category
    }
  })
}
