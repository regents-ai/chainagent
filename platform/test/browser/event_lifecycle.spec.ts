import {mkdirSync} from "node:fs"
import {join} from "node:path"
import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {ready, signedIn, watch} from "./support/person"

const shotsDir = process.env.LIFECYCLE_SHOTS_DIR

async function snap(page: Page, name: string) {
  if (!shotsDir) return
  mkdirSync(shotsDir, {recursive: true})
  await page.screenshot({path: join(shotsDir, `${name}.png`), fullPage: false})
}

test.describe("Event close-out, resolution scorecard, and Pulse home rotation", () => {
  test.use(signedIn)

  test("resolving a prediction chain closes it out, keeps it visible on Pulse, and leads / with an open question", async ({
    page,
  }) => {
    const problems = watch(page)
    await page.setViewportSize({width: 1440, height: 900})
    await page.emulateMedia({colorScheme: "light"})

    // 1. Create a public prediction chain from /app/chains Manual form.
    await page.goto("/app/chains")
    await ready(page)
    await page.locator("#chain-manual-entry summary").click()
    await page.locator("#chain-new-title-field").fill("Doomsday Opening Check")
    await page
      .locator("#chain-new-claim")
      .fill("Will Avengers: Doomsday earn at least $400 million domestically?")
    await page.locator("#chain-new-form").getByLabel("Mode").selectOption("prediction")
    await page.locator("#chain-new-form button[type=submit]").click()
    await expect(page).toHaveURL(/\/app\/chains\/[0-9a-f-]{36}\/edit$/)
    const chainId = new URL(page.url()).pathname.split("/")[3]!

    // Add dated evidence and publish.
    await page.locator("#chain-manual summary").click()
    await page.locator("#evidence-title").fill("Sunday box office estimate comes in well under $400M")
    await page.locator("#evidence-url").fill("https://news.example.com/doomsday-check")
    await page.locator("#evidence-date").fill("2026-12-20")
    await page.locator("#evidence-actions button[type=submit]").click()
    await expect(page.locator("#evidence-title")).toHaveValue("")

    await page.locator("#chain-studio-view label", {hasText: "Edit"}).click()
    await page.locator("#chain-publish").click()
    await page.locator("#chain-publish-confirm").click()
    await expect(page.locator("#chain-visibility-state")).toHaveText("Published")

    // 2. Open /chains/:id and record the final public result (No).
    await page.goto(`/chains/${chainId}`)
    await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
    await ready(page)
    const resolveDetails = page.locator(`#fc-resolve-${chainId}`)
    await expect(resolveDetails).toBeVisible()
    await resolveDetails.locator("summary").click()
    await expect(resolveDetails).toHaveAttribute("open", "")
    await resolveDetails.locator('select[name="outcome"]').selectOption("no")
    await resolveDetails.locator('input[name="known_at"]').fill("2026-12-20T18:00:00")
    await resolveDetails
      .locator('input[name="url"]')
      .fill("https://news.example.com/doomsday-check")
    await resolveDetails.locator('button[type="submit"]').click()

    await expect(page.locator("#forecasts")).toContainText("Resolved No")
    await expect(page.locator("#fc-scorecard")).toBeVisible()
    await page.locator("#fc-scorecard").scrollIntoViewIfNeeded()
    await snap(page, "01_light_resolved_chain_scorecard")

    // 3. Visit / (Pulse): an open question must lead the hero while the resolved question stays visible in Closed & resolved.
    await page.goto("/")
    await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
    const hero = page.locator("#pulse-hero-map")
    await expect(hero).toBeVisible()
    const leadId = await hero.getAttribute("data-hero")
    expect(leadId).not.toBe(chainId)

    const closedBox = page.locator("#pulse-closed-questions")
    await expect(closedBox).toBeVisible()
    await expect(closedBox.locator(`#choice-${chainId}`)).toContainText("Resolved No")
    await expect(closedBox.locator(`#choice-${chainId}`)).toContainText("View source scorecard")
    await closedBox.scrollIntoViewIfNeeded()
    await snap(page, "02_light_pulse_closed_and_open_rotation")

    // Previewing the resolved question in the hero shows its resolved header & locked tree.
    await closedBox.locator(`#choice-${chainId} button[data-preview-question]`).click()
    await expect(page.locator("[data-stats-label]")).toContainText("Resolved No")
    await snap(page, "03_light_pulse_hero_resolved_preview")

    await problems.expect()
  })
})
