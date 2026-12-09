import type {Hook} from "../hook_composition"

interface AccountPictureHook {
  el: HTMLElement
  js(): {ignoreAttributes(el: HTMLElement, attrs: string[]): void}
}

// An account's ENS picture lies over the squares drawn from its wallet. Once
// it has arrived the squares are hidden (`data-shown`), and redraws keep that.
// If the remote avatar fails to load, the broken <img> stays hidden so the
// geometric wallet avatar remains clean with zero broken-image chrome.
export const AccountPicture: Hook = {
  mounted(this: AccountPictureHook) {
    this.js().ignoreAttributes(this.el, ["data-shown"])

    const picture = this.el.querySelector<HTMLImageElement>("img + img")
    if (!picture) return

    const show = () => {
      picture.hidden = false
      this.el.toggleAttribute("data-shown", true)
    }
    const hide = () => {
      picture.hidden = true
      this.el.toggleAttribute("data-shown", false)
    }

    if (picture.complete) {
      if (picture.naturalWidth > 0) show()
      else hide()
    } else {
      picture.addEventListener("load", show, {once: true})
      picture.addEventListener("error", hide, {once: true})
    }
  },
}
