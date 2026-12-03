/**
 * The lookup's microphone (`ChainagentWeb.Components.Lookup.lookup_form`). Where
 * the browser can listen, the microphone shows beside the words. A press listens
 * and writes what it hears into the field as it comes, so the page has the words
 * too, and looks them up when the person stops speaking. A second press stops
 * listening and leaves the words in the field. A browser that cannot listen keeps
 * the microphone hidden; one whose microphone the person refused says so in one
 * short line under the field.
 */
import type {Hook} from "../hook_composition"

// The part of the browser's speech recognition the lookup uses.
type Heard = {results: ArrayLike<ArrayLike<{transcript: string}>>}

type Ear = {
  lang: string
  interimResults: boolean
  continuous: boolean
  onresult: ((event: Heard) => void) | null
  onerror: ((event: {error: string}) => void) | null
  onend: (() => void) | null
  start(): void
  stop(): void
  abort(): void
}

type EarClass = new () => Ear

const earClass = () => {
  const speech = window as unknown as {SpeechRecognition?: EarClass; webkitSpeechRecognition?: EarClass}
  return speech.SpeechRecognition ?? speech.webkitSpeechRecognition
}

const REFUSED = new Set(["not-allowed", "service-not-allowed"])

type VoiceHook = {el: HTMLFormElement; cleanup?: () => void}

export const LookupVoice: Hook = {
  mounted(this: VoiceHook) {
    const form = this.el
    const voice = form.querySelector<HTMLButtonElement>("#lookup-voice")
    const field = form.querySelector<HTMLInputElement>("#lookup-words")
    const said = form.querySelector<HTMLElement>("#lookup-voice-said")
    const Listening = earClass()
    if (voice === null || field === null || said === null || Listening === undefined) return

    voice.hidden = false
    // The one listening now, and how to stop it keeping the words.
    let current: {ear: Ear; stop: () => void} | null = null

    const listen = () => {
      const ear = new Listening()
      let heard = ""
      let stopped = false
      ear.lang = document.documentElement.lang || navigator.language
      ear.interimResults = true
      ear.continuous = false

      ear.onresult = event => {
        heard = Array.from(event.results, result => result[0]?.transcript ?? "").join("").trim()
        field.value = heard
        field.dispatchEvent(new Event("input", {bubbles: true}))
      }
      ear.onerror = event => {
        stopped = true
        if (REFUSED.has(event.error)) said.textContent = "Microphone blocked."
      }
      ear.onend = () => {
        if (current?.ear === ear) current = null
        voice.setAttribute("aria-pressed", "false")
        if (!stopped && heard !== "") form.requestSubmit()
      }

      said.textContent = ""
      current = {ear, stop: () => { stopped = true; ear.stop() }}
      voice.setAttribute("aria-pressed", "true")
      ear.start()
    }

    const press = () => (current ? current.stop() : listen())

    voice.addEventListener("click", press)
    this.cleanup = () => {
      voice.removeEventListener("click", press)
      current?.ear.abort()
    }
  },

  destroyed(this: VoiceHook) {
    this.cleanup?.()
  },
}
