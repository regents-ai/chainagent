import {type Locator, type Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The walk's person starts a chain and looks up words by voice: the microphone
// writes what it hears into the field and looks the words up once the person
// stops speaking. The lookup's two events and one market (Chainagent.WalkOffline)
// come as one deck. The first event is pulled right and flung back, which keeps
// nothing, then thrown right and kept For, the second kept
// Against with its button, and the market kept Supports. The Timeline shows all
// three; one opens in the inspector, where its title is changed, and the address
// keeps the view through back and reload.
test.use(signedIn)

const events = ["Canal pilots walk out over night shifts", "Port stops loading at four berths"]

// The browser's speech recognition, stood in for: a press starts it, and the check
// speaks and falls silent through the one listening (`window.ear`).
type Ear = {onresult: (event: unknown) => void; onend: () => void}

function stubSpeech(page: Page) {
  return page.addInitScript(() => {
    class StandIn {
      lang = ""
      interimResults = false
      continuous = false
      onresult: ((event: unknown) => void) | null = null
      onerror: ((event: unknown) => void) | null = null
      onend: (() => void) | null = null
      start() {
        Object.assign(window, {ear: this})
      }
      stop() {
        this.onend?.()
      }
      abort() {}
    }
    Object.assign(window, {SpeechRecognition: StandIn, webkitSpeechRecognition: StandIn})
  })
}

const hears = (page: Page, words: string) =>
  page.evaluate(said => (window as unknown as {ear: Ear}).ear.onresult({results: [[{transcript: said}]]}), words)

const silence = (page: Page) => page.evaluate(() => (window as unknown as {ear: Ear}).ear.onend())

// A card pulled sideways by a finger on a phone, or the mouse on a desktop: out to
// each of `reach` in turn, as parts of its width from its middle, then let go.
async function pullCard(page: Page, card: Locator, hasTouch: boolean, reach: number[]) {
  const box = (await card.boundingBox())!
  const x = box.x + box.width / 2
  const y = box.y + box.height / 2
  const steps = 12
  const path = reach.flatMap((part, leg) => {
    const from = x + box.width * (reach[leg - 1] ?? 0)
    const to = x + box.width * part
    return Array.from({length: steps}, (_, step) => from + ((to - from) * (step + 1)) / steps)
  })

  if (hasTouch) {
    const touch = await page.context().newCDPSession(page)
    await touch.send("Input.dispatchTouchEvent", {type: "touchStart", touchPoints: [{x, y}]})
    for (const at of path) await touch.send("Input.dispatchTouchEvent", {type: "touchMove", touchPoints: [{x: at, y}]})
    await touch.send("Input.dispatchTouchEvent", {type: "touchEnd", touchPoints: []})
    await touch.detach()
  } else {
    await page.mouse.move(x, y)
    await page.mouse.down()
    for (const at of path) await page.mouse.move(at, y)
    await page.mouse.up()
  }
}

test("An owner looks up by voice, keeps cards by throwing and pressing, and edits one", async ({page, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)
  await stubSpeech(page)

  await page.goto("/app/chains")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await press(page.locator("#chain-manual-entry summary"))
  await page.locator("#chain-new-title-field").fill(`Canal ${info.project.name}`)
  await page.locator("#chain-new-claim").fill(`The canal reopened, ${info.project.name}.`)
  await press(page.locator("#chain-new-form button[type=submit]"))
  await expect(page).toHaveURL(/\/app\/chains\/[0-9a-f-]{36}\/edit$/)
  await expect(page.locator('#chain-studio-view input[value="add"]')).toBeChecked()
  await expect(page.locator("#lookup-idle")).toBeVisible()

  // The microphone listens, writes what it hears as it comes, and looks the words
  // up once the person stops.
  const voice = page.locator("#lookup-voice")
  const words = `canal reopening ${info.project.name}`
  await press(voice)
  await expect(voice).toHaveAttribute("aria-pressed", "true")
  await hears(page, "canal")
  await expect(page.locator("#lookup-words")).toHaveValue("canal")
  await hears(page, words)
  await silence(page)
  await expect(voice).toHaveAttribute("aria-pressed", "false")
  await expect(page.locator("#lookup-words")).toHaveValue(words)

  // Two events, then the market, one at a time.
  const deck = page.locator("#lookup-deck")
  const top = deck.locator('.lookup-card[data-depth="0"]:not(.lookup-card--leaving)')
  const said = page.locator("#lookup-said")
  const stage = (await deck.locator(".lookup-deck__stage").boundingBox())!
  await expect(top).toContainText(events[0])
  await expect(top.locator("a")).toHaveAttribute("rel", "noopener noreferrer")
  await expect(page.locator("#lookup-count")).toHaveText(/1\s+of\s+3/)

  // Pulled right and flung back to the middle: a change of mind, so nothing is
  // kept and the card stays on top.
  await pullCard(page, top, hasTouch, [0.3, 0])
  await expect(top).not.toHaveAttribute("style", /transform/)
  await expect(top).toContainText(events[0])
  await expect(said).toHaveText("")
  await expect(page.locator("#lookup-count")).toHaveText(/1\s+of\s+3/)

  // Thrown right: kept For.
  await pullCard(page, top, hasTouch, [0.6])
  await expect(said).toHaveText("Added as For")
  await expect(top).toContainText(events[1])
  await expect(page.locator("#lookup-count")).toHaveText(/2\s+of\s+3/)

  // Pressed: kept Against.
  await press(page.locator("#lookup-against"))
  await expect(said).toHaveText("Added as Against")
  const market = `Will the canal reopen by December, lookup-${info.project.name}?`
  await expect(top).toContainText(market)
  await expect(page.locator("#lookup-for")).toHaveCount(0)
  await press(page.locator("#lookup-supports"))
  await expect(said).toHaveText("Added as Supports")
  await expect(page.locator("#lookup-done")).toBeVisible()
  // Cards, loading and done all take the deck's one height.
  expect((await deck.locator(".lookup-deck__stage").boundingBox())!.height).toBe(stage.height)

  // All three on the Timeline.
  await press(page.locator("#chain-studio-view label", {hasText: "Timeline"}))
  await expect(page).toHaveURL(/\/edit\?show=timeline$/)
  const timeline = page.locator("#chain-edit-planes")
  for (const title of [...events, market]) await expect(timeline.locator(".chain-node", {hasText: title})).toBeVisible()

  // One opens in the inspector, its form ready; a new title shows on the timeline.
  await press(timeline.locator("a.chain-node__title", {hasText: events[1]}))
  await expect(page).toHaveURL(/\/edit\?show=timeline&node=[0-9a-f-]{36}$/)
  const node = new URL(page.url()).searchParams.get("node")
  const inspector = page.locator("#chain-studio-inspector")
  await expect(inspector).toBeInViewport()
  await expect(page.locator("#chain-studio-inspector-title")).toHaveText(events[1])
  const renamed = "Port stops loading at five berths"
  await page.locator(`#node-${node}-title`).fill(renamed)
  await press(page.locator(`#node-${node}-actions button[type=submit]`))
  await expect(page.locator("#chain-studio-inspector-title")).toHaveText(renamed)
  await expect(timeline.locator(".chain-node", {hasText: renamed})).toBeVisible()

  // A reload lands on the same view and node; back goes to the timeline alone, then Add.
  await page.reload()
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await expect(page.locator("#chain-studio-inspector-title")).toHaveText(renamed)
  await page.goBack()
  await expect(page).toHaveURL(/\/edit\?show=timeline$/)
  await expect(inspector).toHaveCount(0)
  await page.goBack()
  await expect(page).toHaveURL(/\/edit$/)
  await expect(page.locator("#lookup-form")).toBeVisible()
  await page.goForward()
  await press(timeline.locator("a.chain-node__title", {hasText: renamed}))
  await press(page.locator("#chain-studio-inspector-close"))
  await expect(page).toHaveURL(/\/edit\?show=timeline$/)
  await expect(inspector).toHaveCount(0)
  await problems.expect()
})
