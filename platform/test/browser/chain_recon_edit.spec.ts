import {mkdirSync} from "node:fs"
import {join} from "node:path"
import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

test.use(signedIn)

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
const shotDir = process.env.TELEMETRY_SHOT_DIR

async function maybeShot(page: Page, name: string, locator?: Locator) {
  if (!shotDir) return
  mkdirSync(shotDir, {recursive: true})
  const target = join(shotDir, `${name}.png`)
  if (locator) await locator.screenshot({path: target})
  else await page.screenshot({path: target})
}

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

async function assertZeroOverflow(page: Page) {
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
}

test("Chain recon supports View/Edit modes, keyboard nav, hop creation, voice agent, drag-link, delete line, archive, and Node Library", async ({
  page,
  hasTouch,
}, info) => {
  // Desktop-centric mouse long-press drag + keyboard arrow test runs cleanly on desktop;
  // on touch devices we still verify View/Edit, zoom +/-, hop creation, voice, archive & Library.
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)
  await stubSpeech(page)

  // Save the stock Cryptography C&E Chain from Studio to get a live multi-hop chain on /chains/:id
  await page.goto("/app/chains")
  await opened(page)
  await press(page.locator("#studio-workbench-starter-crypto_break"))
  await press(page.locator("#studio-workbench-save-chain"))
  await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}$/, {timeout: 15000})
  await opened(page)

  const stage = page.locator("#chain-telemetry")
  await expect(stage).toBeVisible()
  await expect(stage).toHaveAttribute("data-editable", "true")
  await expect(stage).toHaveAttribute("data-edit-mode", "view")
  await expect(stage.locator("[data-recon-card]").first()).toBeVisible()
  await expect(stage.locator("svg[data-recon-curves]")).toBeVisible()
  await expect(stage.locator("svg[data-recon-curves] path.recon-curve").first()).toBeAttached()
  await assertZeroOverflow(page)
  await maybeShot(page, `recon-view-${info.project.name}`, stage)

  // Switch to Edit mode
  await press(stage.locator('[data-tele-action="edit-mode"][data-tele-value="edit"]'))
  await expect(stage).toHaveAttribute("data-edit-mode", "edit")
  await expect(stage.locator("#chain-telemetry-edit-bar")).toBeVisible()
  await expect(stage.locator('[data-tele-action="zoom-in"]')).toBeVisible()
  await expect(stage.locator('[data-tele-action="zoom-out"]')).toBeVisible()
  await page.waitForTimeout(260)
  await maybeShot(page, `recon-edit-${info.project.name}`, stage)

  // Verify Edit mode disables drag-to-pan on empty viewport, while Arrow keys pan and +/- zoom
  const viewport = stage.locator("#chain-telemetry-viewport")
  await press(stage.locator('[data-tele-action="fit"]'))
  await page.waitForTimeout(260)
  const initialPanX = await stage.getAttribute("data-pan-x")
  const initialPanY = await stage.getAttribute("data-pan-y")
  const initialZoom = await stage.getAttribute("data-zoom")

  if (!hasTouch) {
    const vpBox = (await viewport.boundingBox())!
    await page.mouse.move(vpBox.x + 14, vpBox.y + vpBox.height - 18)
    await page.mouse.down()
    await page.mouse.move(vpBox.x + 114, vpBox.y + vpBox.height - 68, {steps: 6})
    await page.mouse.up()
    await page.waitForTimeout(80)
    await expect(stage).toHaveAttribute("data-pan-x", initialPanX!)
    await expect(stage).toHaveAttribute("data-pan-y", initialPanY!)

    // Arrow keys pan viewport
    await viewport.focus()
    await page.keyboard.press("ArrowRight")
    await page.waitForTimeout(260)
    const pannedX = await stage.getAttribute("data-pan-x")
    expect(Number(pannedX)).not.toBe(Number(initialPanX))
  }

  // +/- zoom controls
  await press(stage.locator('[data-tele-action="zoom-in"]'))
  await page.waitForTimeout(260)
  const zoomedIn = Number(await stage.getAttribute("data-zoom"))
  expect(zoomedIn).toBeGreaterThan(Number(initialZoom))
  await press(stage.locator('[data-tele-action="zoom-out"]'))
  await page.waitForTimeout(260)
  await press(stage.locator('[data-tele-action="fit"]'))
  await page.waitForTimeout(260)

  // 1. Clicking a hop slice opens the inline composer and creates a new node
  const hopNodeTitle = `Quantum simulator leaks ${info.project.name}`
  const voiceNodeTitle = `Post quantum wallet upgrades ${info.project.name}`
  const hopTrigger = stage.locator('[data-recon-hop-trigger="4"]').first()
  await press(hopTrigger)
  const hopPop = stage.locator('[data-tele-popover="hop"]')
  await expect(hopPop).toBeVisible()
  await page.waitForTimeout(220)
  await maybeShot(page, `recon-hop-composer-${info.project.name}`, stage)
  await hopPop.locator('input[name="title"]').fill(hopNodeTitle)
  await press(hopPop.locator('button[type="submit"]'))
  await expect(stage.locator("#chain-telemetry-notice")).toContainText(hopNodeTitle)
  await expect(stage.locator("[data-recon-card]", {hasText: hopNodeTitle})).toBeVisible()

  // 2. Voice control prompts agent to create a node
  const voiceBtn = stage.locator('[data-tele-action="voice-node"]')
  await press(voiceBtn)
  await expect(voiceBtn).toHaveAttribute("aria-pressed", "true")
  await hears(page, `Add a node about ${voiceNodeTitle}`)
  await silence(page)
  await expect(voiceBtn).toHaveAttribute("aria-pressed", "false")
  await expect(stage.locator("#chain-telemetry-notice")).toContainText("Agent created")
  await expect(stage.locator("[data-recon-card]", {hasText: voiceNodeTitle})).toBeVisible()

  // 3. Long-clicking a node and dragging to another node creates a line and asks for line type
  if (!hasTouch) {
    await press(stage.locator('[data-tele-action="fit"]'))
    await page.waitForTimeout(260)
    const fromCard = stage.locator("[data-recon-card]", {hasText: hopNodeTitle}).first()
    const toCard = stage.locator("[data-recon-card]", {hasText: voiceNodeTitle}).first()
    const fromBox = (await fromCard.boundingBox())!
    const toBox = (await toCard.boundingBox())!

    await page.mouse.move(fromBox.x + fromBox.width * 0.5, fromBox.y + fromBox.height * 0.5)
    await page.mouse.down()
    await page.waitForTimeout(320)
    await page.mouse.move(toBox.x + toBox.width * 0.5, toBox.y + toBox.height * 0.5, {steps: 10})
    await page.mouse.up()

    const linkPop = stage.locator('[data-tele-popover="link"]')
    await expect(linkPop).toBeVisible()
    await page.waitForTimeout(220)
    await maybeShot(page, `recon-link-picker-${info.project.name}`, stage)
    await press(linkPop.locator('[data-relation="supports"]'))
    await expect(stage.locator("#chain-telemetry-notice")).toContainText("Line added.")

    // 4. Clicking an editable line opens Delete line popover and deletes the line
    const hitEdge = stage.locator("svg[data-recon-curves] path[data-recon-edge]").first()
    await expect(hitEdge).toBeAttached()
    const edgePt = await hitEdge.evaluate(el => {
      const p = el as SVGPathElement
      const pt = p.getPointAtLength(p.getTotalLength() * 0.5)
      const ctm = p.getScreenCTM()!
      return {x: pt.x * ctm.a + pt.y * ctm.c + ctm.e, y: pt.x * ctm.b + pt.y * ctm.d + ctm.f}
    })
    await page.mouse.click(edgePt.x, edgePt.y)
    const edgePop = stage.locator('[data-tele-popover="edge"]')
    await expect(edgePop).toBeVisible()
    await page.waitForTimeout(220)
    await maybeShot(page, `recon-edge-delete-${info.project.name}`, stage)
    await press(edgePop.locator('[data-tele-action="delete-edge"]'))
    await expect(stage.locator("#chain-telemetry-notice")).toContainText("Line deleted.")
  }

  // 5. Archiving a node removes it from active chain and places it in the user's Node Library
  const archiveRowBtn = stage
    .locator(`.tele-stage__rail-archive[aria-label="Archive ${hopNodeTitle} to Node Library"]`)
    .first()
  await press(archiveRowBtn)
  await expect(stage.locator("#chain-telemetry-notice")).toContainText("Node Library")
  await expect(stage.locator("[data-recon-card]", {hasText: hopNodeTitle})).toHaveCount(0)

  // 6. Open Node Library tab: verify archived node AND stocked common example nodes, then restore both
  await press(stage.locator('[data-tele-action="rail-tab"][data-tele-value="library"]'))
  await expect(stage).toHaveAttribute("data-rail-tab", "library")
  await expect(stage.locator('[data-lib-source="archived"]', {hasText: hopNodeTitle}).first()).toBeVisible()
  await expect(stage.locator('[data-lib-source="stock"]', {hasText: "Softer inflation lets Fed cut rates"})).toBeVisible()
  await maybeShot(page, `recon-library-${info.project.name}`, stage)

  // Restore archived node back onto the chain
  await press(
    stage
      .locator('[data-lib-source="archived"]', {hasText: hopNodeTitle})
      .first()
      .locator('[data-tele-action="lib-restore"]'),
  )
  await expect(stage.locator("#chain-telemetry-notice")).toContainText("Node Library")
  await expect(stage.locator("[data-recon-card]", {hasText: hopNodeTitle})).toBeVisible()

  // Add a stocked common example node too
  await press(
    stage
      .locator('[data-lib-source="stock"]', {hasText: "Softer inflation lets Fed cut rates"})
      .locator('[data-tele-action="lib-restore"]'),
  )
  await expect(
    stage.locator("[data-recon-card]", {hasText: "Softer inflation lets Fed cut rates"}),
  ).toBeVisible()

  // Also capture a dark-theme screenshot in Edit mode for visual QA
  if (shotDir && !hasTouch) {
    await page.evaluate(() => {
      document.documentElement.dataset.theme = "dark"
      document.documentElement.style.colorScheme = "dark"
    })
    await page.waitForTimeout(160)
    await maybeShot(page, `recon-edit-dark-${info.project.name}`, stage)
  }

  await assertZeroOverflow(page)
  await problems.expect()
})
