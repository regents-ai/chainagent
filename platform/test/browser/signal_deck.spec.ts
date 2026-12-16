import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

test.use(signedIn)

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

async function assertZeroOverflow(page: Page) {
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
}

test("Signal Deck renders multi-column lanes, shapes keywords, collapses columns, and routes to a C&E Chain", async ({
  page,
  hasTouch,
}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  // Open /feed directly on the Deck tab
  await page.goto("/feed?tab=deck")
  await opened(page)
  await expect(page.locator("#feed-signal-deck")).toBeVisible()
  await expect(page.locator("#feed-signal-deck-board .deck-col").first()).toBeVisible()
  await assertZeroOverflow(page)

  // Route an item from All Signals onto this viewport's own walk chain (avoids parallel collision)
  await press(page.locator("#feed-signal-deck-preset-all"))
  const targetSelect = page.locator("#feed-signal-deck-target-chain")
  if (await targetSelect.isVisible()) {
    const chainLabel = hasTouch ? "Phone harbour plan" : "Desktop harbour plan"
    const matchingOption = await targetSelect.locator("option", {hasText: chainLabel}).first().getAttribute("value")
    if (matchingOption) {
      await targetSelect.selectOption(matchingOption)
    }
  }

  const firstDeckItem = page.locator("#feed-signal-deck-board .deck-item").first()
  await expect(firstDeckItem).toBeVisible()
  await press(firstDeckItem.locator('button[phx-value-stance="skip"]'))
  await expect(firstDeckItem.locator(".signal-router__done")).toContainText("Skipped")

  // Switch to AI Research starter deck and inspect columns (works whether already saved or preview)
  await press(page.locator("#feed-signal-deck-preset-ai_research"))
  const openaiCol = page.locator('#feed-signal-deck-board .deck-col[data-catalog-key="openai_news"]')
  const hfCol = page.locator('#feed-signal-deck-board .deck-col[data-catalog-key="hf_blog"]')
  await expect(openaiCol).toBeVisible()
  await expect(hfCol).toBeVisible()

  // Keyboard "/" focuses the first expanded lane's quick filter on desktop
  if (!hasTouch) {
    await page.keyboard.press("/")
    await expect(openaiCol.locator('.deck-col__filter input[type="search"]')).toBeFocused()
    await page.keyboard.press("Escape")
  }

  // Open keyword shaper, save highlight rule, and collapse/expand the column
  await press(openaiCol.locator('button[phx-click="deck_toggle_shaper"]'))
  const shaper = openaiCol.locator("form.deck-col__shaper")
  await expect(shaper).toBeVisible()
  await shaper.locator('input[name="highlight_keywords"]').fill("benchmark, safety")
  await press(shaper.locator('button[type="submit"]'))
  await expect(page.locator("#feed-signal-deck-notice")).toContainText(/Updated|Saved/, {
    timeout: 10000,
  })

  await press(openaiCol.locator('button[phx-click="deck_toggle_collapse"]'))
  await expect(openaiCol.locator("button.deck-col__strip")).toBeVisible()
  await press(openaiCol.locator("button.deck-col__strip"))
  await expect(openaiCol.locator("form.deck-col__filter")).toBeVisible()

  // Open /inventory and verify Starter Decks + Share/Import Deck disclosure
  await page.goto("/inventory")
  await opened(page)
  await expect(page.locator("#inventory-starter-decks")).toBeVisible()
  await expect(page.locator("#inventory-deck-crypto_onchain")).toBeVisible()
  await expect(page.locator("#inventory-deck-share")).toBeVisible()

  await assertZeroOverflow(page)
  await problems.expect()
})
