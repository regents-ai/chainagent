/** A single theme for the whole site. A saved choice overrides the dark default. */
export type Theme = "light" | "dark"

export const THEME_COOKIE = "regent_theme"
const themeMaxAge = 60 * 60 * 24 * 365
const themeColors: Record<Theme, string> = {dark: "#040608", light: "#fcfefe"}

/** The theme the visitor chose, from the cookie; none until they choose. */
export function chosenTheme(): Theme | undefined {
  const prefix = `${THEME_COOKIE}=`
  const value = document.cookie
    .split("; ")
    .find(cookie => cookie.startsWith(prefix))
    ?.slice(prefix.length)

  return value === "light" || value === "dark" ? value : undefined
}

export function showingTheme(): Theme {
  return document.documentElement.dataset.theme === "light" ? "light" : "dark"
}

/**
 * Live navigation keeps the document, so each page restates its theme: the
 * visitor's choice or the dark default.
 */
export function syncTheme(): void {
  const root = document.documentElement
  const theme = chosenTheme() ?? "dark"
  const prev = root.dataset.theme
  const changing = prev !== theme
  if (changing) root.dataset.themeSwitching = ""
  root.dataset.theme = theme
  if (changing) {
    void getComputedStyle(root).backgroundColor
    delete root.dataset.themeSwitching
  }
  document.querySelector('meta[name="color-scheme"]')?.setAttribute("content", theme)
  document.querySelector('meta[name="theme-color"]')?.setAttribute("content", themeColors[theme])
}

/** Saves the visitor's choice for every later page and shows it on this one. */
export function chooseTheme(theme: Theme): void {
  const secure = window.location.protocol === "https:" ? "; Secure" : ""
  document.cookie = `${THEME_COOKIE}=${theme}; Path=/; Max-Age=${themeMaxAge}; SameSite=Lax${secure}`
  syncTheme()
}

/**
 * Calls `listener` whenever the theme on screen changes, whoever changed it, and
 * returns the way to stop. It is never called for a restatement of the theme
 * already showing.
 */
export function watchTheme(listener: (theme: Theme) => void): () => void {
  let last = showingTheme()
  const check = () => {
    const next = showingTheme()
    if (next === last) return
    last = next
    listener(next)
  }
  const page = new MutationObserver(check)
  page.observe(document.documentElement, {attributes: true, attributeFilter: ["data-theme"]})
  return () => page.disconnect()
}
