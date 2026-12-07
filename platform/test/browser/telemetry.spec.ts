import {mkdirSync} from "node:fs"
import {join} from "node:path"
import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

const shotDir = process.env.TELEMETRY_SHOT_DIR

async function maybeShot(page: Page, name: string, locator?: Locator) {
  if (!shotDir) return
  mkdirSync(shotDir, {recursive: true})
  const target = join(shotDir, `${name}.png`)
  if (locator) {
    await locator.screenshot({path: target})
  } else {
    await page.screenshot({path: target})
  }
}

async function assertCanvasPainted(canvas: Locator) {
  await expect(canvas).toBeVisible()
  const stats = await canvas.evaluate(el => {
    const c = el as HTMLCanvasElement
    const ctx = c.getContext("2d")
    if (!ctx || c.width === 0 || c.height === 0) return {width: c.width, height: c.height, nonDark: 0}
    const data = ctx.getImageData(0, 0, c.width, c.height).data
    let nonDark = 0
    for (let i = 0; i < data.length; i += 16) {
      if ((data[i] ?? 0) + (data[i + 1] ?? 0) + (data[i + 2] ?? 0) > 48) nonDark++
    }
    return {width: c.width, height: c.height, nonDark}
  })
  expect(stats.width).toBeGreaterThan(200)
  expect(stats.height).toBeGreaterThan(150)
  expect(stats.nonDark).toBeGreaterThan(20)
}

async function assertZeroOverflow(page: Page) {
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
}

test("Feed pipeline telemetry renders Bezier & Radial views and locks findings", async ({page, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/feed")
  await opened(page)

  const stage = page.locator("#feed-telemetry")
  await expect(stage).toBeVisible()
  await expect(stage).toHaveAttribute("data-kind", "pipeline")
  await expect(stage).toHaveAttribute("data-mode", "bezier")
  await page.waitForTimeout(350)
  await assertCanvasPainted(stage.locator("canvas"))
  await assertZeroOverflow(page)
  await maybeShot(page, `feed-bezier-${info.project.name}`, stage)

  // Click first finding in the synchronized left rail and verify target lock card opens.
  const firstFinding = stage.locator("[data-tele-finding]").first()
  await expect(firstFinding).toBeVisible()
  await press(firstFinding)
  await expect(firstFinding).toHaveAttribute("data-active", "true")
  await expect(stage.locator(".tele-stage__lock-card")).toBeVisible()
  await maybeShot(page, `feed-locked-${info.project.name}`, stage)

  // Morph smoothly into Radial hub-and-spoke layout.
  await press(stage.getByRole("button", {name: "Radial"}))
  await expect(stage).toHaveAttribute("data-mode", "radial")
  await page.waitForTimeout(500)
  await assertCanvasPainted(stage.locator("canvas"))
  await maybeShot(page, `feed-radial-${info.project.name}`, stage)

  // Toggle Live -> Paused and Hide -> Show cleanly.
  const pauseBtn = stage.locator('[data-tele-action="pause"]')
  await press(pauseBtn)
  await expect(stage).toHaveAttribute("data-paused", "true")
  await press(pauseBtn)
  await expect(stage).toHaveAttribute("data-paused", "false")

  const collapseBtn = stage.locator('[data-tele-action="collapse"]')
  await press(collapseBtn)
  await expect(stage).toHaveAttribute("data-collapsed", "true")
  await press(collapseBtn)
  await expect(stage).toHaveAttribute("data-collapsed", "false")

  await problems.expect()
})

test("Lake telemetry renders 3D LiDAR terrain and switches to Flow Bezier", async ({page, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/lake")
  await opened(page)
  await press(page.locator("#lake-size label", {hasText: "Day"}))
  await page.waitForTimeout(400)

  const stage = page.locator("#lake-telemetry")
  await expect(stage).toBeVisible()
  await expect(stage).toHaveAttribute("data-kind", "lake")
  await expect(stage).toHaveAttribute("data-mode", "lidar")
  await assertCanvasPainted(stage.locator("canvas"))
  await assertZeroOverflow(page)
  await maybeShot(page, `lake-lidar-${info.project.name}`, stage)

  // Switch seamlessly into Flow Bezier mode right inside the Lake HUD.
  await press(stage.getByRole("button", {name: "Flow Bezier"}))
  await expect(stage).toHaveAttribute("data-mode", "bezier")
  await expect(stage.locator("[data-tele-heading]")).toContainText("PACKET.FLOW")
  await page.waitForTimeout(350)
  await assertCanvasPainted(stage.locator("canvas"))
  await maybeShot(page, `lake-flow-${info.project.name}`, stage)

  // Return to LiDAR Scan and reset orbit cleanly.
  await press(stage.getByRole("button", {name: "Lidar Scan"}))
  await expect(stage).toHaveAttribute("data-mode", "lidar")
  await press(stage.getByRole("button", {name: "Reset"}))
  await assertZeroOverflow(page)

  await problems.expect()
})

test("Chain recon graph layers causal hops and syncs with node inspector", async ({page, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/feed")
  await opened(page)
  await press(page.locator('#feed-stream-filter button[phx-value-stream="chains"]'))
  const href = await page
    .locator('#feed-unified h3 a[href^="/chains/"]')
    .first()
    .getAttribute("href")
  expect(href).toBeTruthy()

  await page.goto(href!)
  await opened(page)

  const stage = page.locator("#chain-telemetry")
  await expect(stage).toBeVisible()
  await expect(stage).toHaveAttribute("data-kind", "chain")
  await page.waitForTimeout(350)
  await expect(stage.locator("[data-recon-card]").first()).toBeVisible()
  await expect(stage.locator("svg[data-recon-curves]")).toBeVisible()
  await expect(stage.locator("svg[data-recon-curves] path.recon-curve").first()).toBeAttached()
  await assertZeroOverflow(page)
  await maybeShot(page, `chain-recon-${info.project.name}`, stage)

  // Clicking a node in the Discovered rail patches ?node= and opens #chain-inspector.
  const firstDiscovered = stage.locator("a[data-tele-node]").first()
  await expect(firstDiscovered).toBeVisible()
  await press(firstDiscovered)
  await expect(page).toHaveURL(/\?node=/)
  await expect(page.locator("#chain-inspector")).toBeVisible()
  await page.waitForTimeout(300)
  await maybeShot(page, `chain-locked-${info.project.name}`, stage)

  await press(stage.getByRole("button", {name: "Fit"}))
  await assertZeroOverflow(page)

  await problems.expect()
})
