import "../css/app.css"
import "../vendor/regent_ui/confirm.mjs"
import "../vendor/regent_ui/discussion.mjs"
import "../vendor/regent_ui/pill_select.mjs"
import "../vendor/regent_ui/tip.mjs"
import {ParticleChart} from "../vendor/regent_ui/particle_charts.mjs"

import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/chainagent"

import type {Hook} from "./hook_composition"
import {
  browserCsrfToken,
  holdAdoptionWhileLeaving,
  holdSocketDuringCookieRotation,
  installAccountAuthLazyLoader,
  installCrossTabCsrf,
  retireRefusedSession,
  type PinnedSocket,
} from "./auth_lazy"
import {brandForShellApp} from "./shell_state"
import {arriveAt, installShellPanels} from "./shell_panels"
import {AccountPicture} from "./hooks/account_picture"
import {Canvas} from "./hooks/canvas"
import {ChartSignals} from "./hooks/chart_signals"
import {Datascape} from "./hooks/datascape"
import {HolographicCard} from "./hooks/holographic_card"
import {HomeJourney} from "./hooks/home_journey"
import {HomeWorkbench} from "./hooks/home_workbench"
import {InfoDialog} from "./hooks/info_dialog"
import {LookupDeck} from "./hooks/lookup_deck"
import {LookupVoice} from "./hooks/lookup_voice"
import {MotionChart} from "./hooks/motion/chart"
import {MotionCrumbs} from "./hooks/motion/crumbs"
import {MotionActivity, MotionCount, MotionList, MotionRefusal} from "./hooks/motion/moments"
import {MotionCascade, MotionTabs} from "./hooks/motion/reveals"
import {MotionPanels} from "./hooks/motion/slides"
import {MotionSwap} from "./hooks/motion/swaps"
import {MotionTravel} from "./hooks/motion/travel"
import {OnchainSteps} from "./hooks/onchain_steps"
import {MenuAgents} from "./hooks/menu_agents"
import {PublicName} from "./hooks/public_name"
import {ProductsMenu} from "./hooks/products_menu"
import {ChainMonitor} from "./hooks/chain_monitor"
import {installDeviceWatches, WatchDesk} from "./hooks/watch_desk"
import {TelemetryStage} from "./hooks/telemetry_stage"
import {ThemeSwitch} from "./hooks/theme_switch"
import {Tour} from "./hooks/tour"
import {Conversation} from "./hooks/conversation"
import {VerifiedConnections} from "./hooks/verified_connections"
import {mountMotion} from "./motion"
import {installAgentMessage} from "./agent_message"
import {installAgentTools} from "./agent_tools"
import {installTabNotifications} from "./tab_notifications"
import {installCopyButtons} from "./copy_buttons"
import {reconnectAfterMs, rejoinAfterMs} from "./reconnect"
import {installVisitLog} from "./visit_log"
import {syncTheme} from "./theme"

// First, so an error anywhere below is reported too.
installVisitLog()

type ShellHook = Hook & {
  el: HTMLElement
  cleanup?: () => void
  syncPanels?: () => void
  destination?: string
}

// The native dialog keeps focus inside the mobile sheet and handles Escape.
const navSheet = () => document.querySelector<HTMLDialogElement>("#shell-nav-menu")
document.addEventListener("click", event => {
  if (!(event.target instanceof Element)) return
  if (event.target.closest("#mobile-menu-button")) {
    event.preventDefault()
    navSheet()?.showModal()
  } else if (event.target.closest("#shell-nav-menu a")) {
    navSheet()?.close()
  }
})
window.matchMedia("(min-width: 64rem)").addEventListener("change", event => {
  if (event.matches) navSheet()?.close()
})
window.addEventListener("phx:navigate", () => navSheet()?.close())

// Live navigation keeps the document, so each page restates its theme
// (theme.ts); every theme switch follows what it shows.
window.addEventListener("phx:page-loading-stop", syncTheme)
window.addEventListener("popstate", syncTheme)
window.addEventListener("pageshow", syncTheme)

// Only a browser with its own agent loads the site's tools.
const toolStatus = document.documentElement.dataset
if (typeof document.modelContext?.registerTool === "function") {
  void import("./public_tools")
    .then(({installPublicTools}) => installPublicTools((tool, options) => document.modelContext.registerTool(tool, options)))
    .catch(() => { toolStatus.webmcpStatus = "error" })
} else toolStatus.webmcpStatus = "unsupported"

// The element the address's #fragment names, such as the Account page's pairing box.
const hashTarget = () => {
  const id = decodeURIComponent(window.location.hash.slice(1))
  return id ? document.getElementById(id) : null
}

const shellBehavior: Hook = {
  mounted(this: ShellHook) {
    const shell = this.el
    const root = document.documentElement

    root.dataset.brand = brandForShellApp(shell.dataset.app)
    this.destination = shell.dataset.destination

    const onKeydown = (event: KeyboardEvent) => {
      // An open account or apps menu takes Escape itself, before any section behind it.
      // Otherwise Escape closes the last open section a person can see, inside the open
      // window when one is open; a window with none open inside closes itself.
      if (event.key === "Escape" && !shell.querySelector(":popover-open")) {
        const layer = [...shell.querySelectorAll<HTMLDialogElement>("dialog:modal")].at(-1) ?? shell
        const openDetails = [...layer.querySelectorAll<HTMLDetailsElement>("details[open]")]
          .filter(details => details.checkVisibility())
          .at(-1)

        if (openDetails) {
          openDetails.removeAttribute("open")
          openDetails.querySelector<HTMLElement>("summary")?.focus()
          event.preventDefault()
          return
        }
      }

      if (
        event.key === "/" &&
        !event.metaKey &&
        !event.ctrlKey &&
        !event.altKey &&
        !(event.target instanceof HTMLInputElement) &&
        !(event.target instanceof HTMLTextAreaElement) &&
        !(event.target instanceof HTMLSelectElement) &&
        !(event.target instanceof HTMLElement && event.target.isContentEditable)
      ) {
        const deck = shell.querySelector<HTMLElement>("#feed-signal-deck")
        if (deck) {
          const target = event.target instanceof Element ? event.target : null
          const col = target?.closest<HTMLElement>(".deck-col") ?? deck.querySelector<HTMLElement>(".deck-col:not(.deck-col--collapsed)")
          const filter = col?.querySelector<HTMLInputElement>(".deck-col__filter input[type='search']")
          if (filter) {
            event.preventDefault()
            filter.focus()
            filter.select()
          }
        }
      }
    }

    const onHistoryNavigation = () => {
      window.scrollTo({top: 0})
    }

    // LiveView records a new address only once its page is drawn, so what a
    // #fragment names is reached here, after the page has started at its top.
    const onNavigate = () => {
      const named = hashTarget()
      if (named) arriveAt(named)
    }

    shell.addEventListener("keydown", onKeydown)
    window.addEventListener("popstate", onHistoryNavigation)
    window.addEventListener("phx:navigate", onNavigate)
    const panels = installShellPanels(shell)
    this.syncPanels = panels.sync
    // A page opened at a #fragment starts at what it names, otherwise at its top.
    const opened = hashTarget()
    if (opened) arriveAt(opened)
    else window.scrollTo({top: 0})
    shell.dataset.behaviorReady = "true"

    this.cleanup = () => {
      panels.cleanup()
      shell.removeEventListener("keydown", onKeydown)
      window.removeEventListener("popstate", onHistoryNavigation)
      window.removeEventListener("phx:navigate", onNavigate)
    }
  },

  updated(this: ShellHook) {
    document.documentElement.dataset.brand = brandForShellApp(this.el.dataset.app)
    const shouldScroll = this.destination !== this.el.dataset.destination
    this.destination = this.el.dataset.destination
    this.syncPanels?.()
    this.el.dataset.behaviorReady = "true"
    // A new page starts at its top, with focus on its heading, so a screen
    // reader announces where the person has arrived.
    if (shouldScroll) {
      window.scrollTo({top: 0})
      this.el.querySelector<HTMLElement>("#route-content h1")?.focus({preventScroll: true})
    }
  },

  destroyed(this: ShellHook) {
    this.cleanup?.()
  },
}

// Load the paper simulation controls only when a Take has a valuation history.
type ChartHook = {el: HTMLElement; series?: string; cleanup?: () => void}

async function updateChart(this: ChartHook) {
  const series = this.el.dataset.chart
  if (series === this.series) return
  this.cleanup?.()
  this.series = series
  let active = true
  this.cleanup = () => { active = false }
  try {
    const {mountChart} = await import("./hooks/autotake_chart")
    if (active && this.el.isConnected) this.cleanup = mountChart(this.el)
  } catch {
    if (active) {
      const legend = this.el.querySelector("[data-legend]")
      if (legend) legend.textContent = "The interactive chart could not load. Refresh to try again."
    }
  }
}

const AutotakeChart = {
  mounted: updateChart,
  updated: updateChart,
  destroyed(this: ChartHook) {
    this.series = undefined
    this.cleanup?.()
  },
}

type MapHook = {
  el: HTMLElement
  map?: ReturnType<typeof import("./hooks/semantic_map").mountMap>
}

type HeroHook = {
  el: HTMLElement
  hero?: ReturnType<typeof import("./hooks/pulse_hero").mountHero>
}

const PulseHero = {
  async mounted(this: HeroHook) {
    const {mountHero} = await import("./hooks/pulse_hero")
    if (this.el.isConnected) this.hero = mountHero(this.el)
  },
  updated(this: HeroHook) { this.hero?.update() },
  disconnected(this: HeroHook) { this.hero?.connection(false) },
  reconnected(this: HeroHook) { this.hero?.connection(true) },
  destroyed(this: HeroHook) { this.hero?.destroy() },
}

const SemanticMap = {
  async mounted(this: MapHook) {
    const {mountMap} = await import("./hooks/semantic_map")
    if (this.el.isConnected) this.map = mountMap(this.el)
  },
  updated(this: MapHook) { this.map?.update() },
  disconnected(this: MapHook) { this.map?.pause() },
  reconnected(this: MapHook) { this.map?.resume() },
  destroyed(this: MapHook) { this.map?.destroy() },
}

type DriverHook = {
  el: HTMLElement
  pushEventTo(target: HTMLElement, event: string, payload: object): void
  plot?: ReturnType<typeof import("./hooks/driver_plot").mountDrivers>
}
const DriverPlot = {
  async mounted(this: DriverHook) {
    const {mountDrivers} = await import("./hooks/driver_plot")
    if (this.el.isConnected) this.plot = mountDrivers(this.el, (event, payload) => this.pushEventTo(this.el, event, payload))
  },
  updated(this: DriverHook) { this.plot?.update() },
  destroyed(this: DriverHook) { this.plot?.destroy() },
}

type ScopeHook = {
  el: HTMLElement
  scope?: ReturnType<typeof import("./hooks/inventory_scope").mountInventory>
}

const InventoryScope = {
  async mounted(this: ScopeHook) {
    const {mountInventory} = await import("./hooks/inventory_scope")
    if (this.el.isConnected) this.scope = mountInventory(this.el)
  },
  updated(this: ScopeHook) { this.scope?.update() },
  disconnected(this: ScopeHook) { this.scope?.connection(false) },
  reconnected(this: ScopeHook) { this.scope?.connection(true); this.scope?.update() },
  destroyed(this: ScopeHook) { this.scope?.destroy() },
}

// Design composes presentation behavior here; the Ash-owned behavior remains first.
const showcaseHooks = window.location.pathname.startsWith("/showcase")
  ? (await import("./showcase")).hooks : {}
const labHooks = window.location.pathname === "/animations"
  ? (await import("./motion_lab")).hooks : {}
// Every lab page shares one live session, so each lab page can be reached from any of them.
const [buttonHooks, labPageHooks] = window.location.pathname.startsWith("/animations")
  ? (await Promise.all([import("./site_buttons_lab"), import("./lab_pages")])).map(lab => lab.hooks)
  : [{}, {}]
const hooks = {
  ...showcaseHooks,
  ...labHooks,
  ...buttonHooks,
  ...labPageHooks,
  ...colocatedHooks,
  AccountPicture,
  AutotakeChart,
  Canvas,
  ChartSignals,
  Datascape,
  HolographicCard,
  HomeJourney,
  HomeWorkbench,
  InfoDialog,
  LookupDeck,
  LookupVoice,
  MotionActivity,
  MotionCascade,
  MotionChart,
  ParticleChart,
  MotionCount,
  MotionCrumbs,
  MotionList,
  MotionPanels,
  ProductsMenu,
  MotionRefusal,
  MotionSwap,
  MotionTabs,
  MotionTravel,
  OnchainSteps,
  MenuAgents,
  PublicName,
  Conversation,
  ShellBehavior: shellBehavior,
  ChainMonitor,
  SemanticMap,
  PulseHero,
  WatchDesk,
  DeviceWatch: WatchDesk,
  InventoryScope,
  DriverPlot,
  TelemetryStage,
  ThemeSwitch,
  Tour,
  VerifiedConnections,
}
if (!browserCsrfToken()) throw new Error("Missing CSRF token")

// Sign in and refresh renew the session and rotate its CSRF state, so every
// connection and reconnection reads the token the browser holds now. The
// browser's time zone name lets pages show times in the reader's own zone
// (ChainagentWeb.TimeZone); nothing about it is stored.
const liveSocket = new LiveSocket("/live", Socket, {
  params: () => ({
    _csrf_token: browserCsrfToken(),
    time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
  }),
  reconnectAfterMs,
  rejoinAfterMs,
  hooks,
  dom: {
    // Every dialog is opened by the page's own script and the server never renders
    // `open`, so a dialog open in the browser stays open through each patch. The
    // first patch after joining counts too: a press made before the page joined
    // keeps its dialog open.
    onBeforeElUpdated(from: Element, to: Element) {
      if (from instanceof HTMLDialogElement && from.open) to.setAttribute("open", "")
    },
  },
})

// Installed before the first connect, so even the page's opening attempt is
// subject to the barrier. `types.d.ts` describes only the LiveSocket surface
// this application calls, so the transport entry point is named at the cast.
holdSocketDuringCookieRotation(liveSocket.getSocket() as PinnedSocket)
holdAdoptionWhileLeaving()
// Started before the first connect, so a page rendered for a refused cookie
// holds its socket until that cookie is retired.
void retireRefusedSession()
installDeviceWatches()
liveSocket.connect()
installAccountAuthLazyLoader()
installCrossTabCsrf()
installCopyButtons()
installAgentMessage()
installAgentTools()
installTabNotifications()
mountMotion(document)
window.liveSocket = liveSocket
