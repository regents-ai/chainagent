import type {Place} from "./semantic_map"

export function draftInspector(root: HTMLElement, signal: AbortSignal) {
  const find = <T extends HTMLElement = HTMLElement>(key: string) => root.querySelector<T>(`[data-${key}]`)!
  const editor = find<HTMLFormElement>("editor")
  const label = editor.querySelector<HTMLInputElement>("[name=label]")!
  const detail = editor.querySelector<HTMLTextAreaElement>("[name=text]")!
  const toggle = find<HTMLButtonElement>("toggle-step")
  const branch = root.querySelector<HTMLButtonElement>("[data-change=branch]")!
  const tools = root.querySelector<HTMLElement>(".draft-tools")!
  const reading = find("reading")
  let selected: Place
  function close() {
    editor.hidden = true
    tools.hidden = false
  }
  root.addEventListener("click", e => {
    const button = (e.target as Element).closest("button")
    if (!button) return
    if (button.hasAttribute("data-cancel")) close()
    const action = button.dataset.change
    if (!action) return
    const edit = action === "edit"
    editor.querySelector<HTMLInputElement>("[name=step_id]")!.value = selected.id
    editor.querySelector<HTMLInputElement>("[name=operation]")!.value = action
    find("prompt").textContent = edit ? "Step title" : "New consequence of step " + (selected.index + 1)
    find("apply").textContent = edit ? "Update step" : "Add branch"
    label.value = edit ? selected.title : ""
    detail.value = edit ? selected.detail || "" : ""
    editor.hidden = false
    tools.hidden = true
    label.focus()
  }, {signal})
  editor.addEventListener("keydown", e => {
    if (e.key === "Escape") { e.stopPropagation(); close(); branch.focus() }
  }, {signal})
  return (point: Place, index?: number) => {
    if (point !== selected) close()
    selected = point
    const ref = index === undefined ? undefined : point.sources?.[index]
    find("back-to-step").hidden = !ref
    tools.hidden = Boolean(ref) || !editor.hidden
    find("position").textContent = point.kind + (point.off ? " · Excluded" : "")
    toggle.setAttribute("phx-value-id", point.id)
    toggle.textContent = point.blocked ? "Parent excluded" : point.off ? "Restore" : "Exclude"
    toggle.disabled = Boolean(point.blocked)
    branch.disabled = Boolean(point.off)
    reading.replaceChildren()
    const title = document.createElement(ref?.href ? "a" : "strong")
    if (ref?.href) {
      title.setAttribute("href", ref.href)
      title.setAttribute("target", "_blank")
      title.setAttribute("rel", "noopener noreferrer")
    }
    title.textContent = ref ? ref.by + " · " + ref.title + (ref.href ? " ↗" : "") : point.title
    reading.append(title)
    const words = ref ? ref.detail : point.detail
    if (words && words.replace(/\.$/, "") !== title.textContent.replace(/\.$/, "")) {
      const body = document.createElement("p")
      body.textContent = words
      reading.append(body)
    }
  }
}
