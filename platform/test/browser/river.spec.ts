import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The River (ChainagentWeb.Components.River) on the Feed and on Yours, read only, so
// it never meets yours.spec.ts steering the same keeps. sign_in.exs has the friend's
// public "Harbour strike" and "Harbour queue" place the Lake's items today, and the
// walk's person keep items for their own chains.
//
// The view switch's four views fit a 375-wide phone. A visitor switches the Feed to
// the River: each item is a row, the chains on are columns beside it, each card level
// with its item's row and joined to it, and the same address opens the same chains on
// the Canvas. Only the chains scroll sideways; the item column stays put. On a phone
// the rows stand alone, naming their chains as chips that open the chain. The person
// opens a row's keeps on Yours with Steer, and closes it. Times are read in New York.
test.use({timezoneId: "America/New_York"})

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
const press = (target: Locator, hasTouch: boolean) => (hasTouch ? target.tap() : target.click())

test("the view switch fits a 375-wide phone", async ({page}) => {
  await page.setViewportSize({width: 375, height: 812})
  const problems = watch(page)
  await page.goto("/feed")
  await opened(page)

  const labels = page.locator("#feed-switch label")
  await expect(labels).toHaveText(["List", "Edition", "Canvas", "River"])
  const box = (await page.locator("#feed-switch").boundingBox())!
  expect(box.x).toBeGreaterThanOrEqual(0)
  expect(box.x + box.width).toBeLessThanOrEqual(375)
  for (const label of await labels.all()) {
    const each = (await label.boundingBox())!
    expect(each.x + each.width).toBeLessThanOrEqual(375)
    expect(each.height).toBeGreaterThanOrEqual(24)
  }
  await problems.expect()
})

test("the Feed's River lines each item up with the chains that placed it", async ({page, hasTouch}) => {
  const problems = watch(page)
  await page.goto("/feed")
  await opened(page)
  await press(page.locator("#feed-switch label", {hasText: "River"}), hasTouch)
  await expect(page).toHaveURL(/\/feed\?view=river$/)

  const river = page.locator("#feed-river")
  const rows = river.locator("li.river-row")
  await expect(rows.first()).toBeVisible()

  if (hasTouch) {
    // A phone: the rows alone, each naming its chains, each chip opening its chain.
    await expect(river.locator("section.river-chain").first()).toBeHidden()
    const chip = river.locator("a.river-chip").first()
    await expect(chip).toBeVisible()
    const href = await chip.getAttribute("href")
    await problems.expect()
    await press(chip, hasTouch)
    await expect(page).toHaveURL(new RegExp(`${href}$`))
    return
  }

  const columns = river.locator("section.river-chain")
  await expect(columns.first()).toBeVisible()
  const count = await columns.count()
  expect(count).toBeGreaterThan(0)
  expect(count).toBeLessThanOrEqual(3)

  // Each card sits level with its item's row.
  const chain = columns.first()
  const card = chain.locator("li.river-card").first()
  const source = (await card.getAttribute("id"))!.split("-").slice(-5).join("-")
  const row = (await river.locator(`#feed-river-row-${source}`).boundingBox())!
  const at = (await card.boundingBox())!
  expect(at.y).toBeGreaterThanOrEqual(row.y - 1)
  expect(at.y + at.height).toBeLessThanOrEqual(row.y + row.height + 1)

  // Layers: one chain off, kept in the address, and the Canvas opens the same chains.
  await press(river.locator("#feed-river-layers-toggle"), hasTouch)
  const panel = page.locator("#feed-river-layers")
  await expect(panel).toBeVisible()
  const first = page.locator("#feed-river-layers-panel button.canvas-layer").first()
  const name = (await first.locator(".canvas-layer__name").textContent())!.trim()
  await press(first, hasTouch)
  await expect(page).toHaveURL(/\/feed\?view=river&layers=/)
  await expect(columns.filter({hasText: name})).toHaveCount(0)
  await page.keyboard.press("Escape")
  await expect(panel).toBeHidden()

  const shown = await columns.locator(".river-chain__name").allTextContents()
  await press(page.locator("#feed-switch label", {hasText: "Canvas"}), hasTouch)
  await expect(page).toHaveURL(/\/feed\?view=canvas&layers=/)
  const lanes = page.locator("#feed-canvas .canvas__lane-title")
  await expect(lanes).toHaveText(shown.map(each => each.trim()))
  await press(page.locator("#feed-switch label", {hasText: "River"}), hasTouch)
  await expect(page).toHaveURL(/\/feed\?view=river&layers=/)
  await expect(columns.locator(".river-chain__name")).toHaveText(shown)

  // The chains scroll sideways under the item column, which stays put.
  await page.setViewportSize({width: 900, height: 900})
  const frame = river.locator(".river__chains")
  const before = (await rows.first().boundingBox())!.x
  await frame.evaluate(element => element.scrollBy({left: 400}))
  await expect.poll(() => frame.evaluate(element => element.scrollLeft)).toBeGreaterThan(0)
  expect((await rows.first().boundingBox())!.x).toBeCloseTo(before, 0)
  await problems.expect()
})

test.describe("signed in", () => {
  test.use(signedIn)

  test("A person opens a row's keeps on Yours' River with Steer, and closes it", async ({page, hasTouch}) => {
    const problems = watch(page)
    await page.goto("/yours?view=river")
    await opened(page)

    const river = page.locator("#yours-river")
    const row = river.locator("li.river-row").first()
    await expect(row).toBeVisible()
    await expect(row.locator(".yours-item__reason").first()).toBeVisible()

    const steer = row.locator(".river-row__steer")
    const keeps = row.locator(".river-row__keeps")
    await expect(steer).toHaveAttribute("aria-expanded", "false")
    await expect(keeps).toBeHidden()
    await press(steer, hasTouch)
    await expect(steer).toHaveAttribute("aria-expanded", "true")
    await expect(keeps.locator(".yours-item__actions").first()).toBeVisible()
    await press(steer, hasTouch)
    await expect(keeps).toBeHidden()

    if (!hasTouch) await expect(river.locator("section.river-chain").first()).toBeVisible()
    await problems.expect()
  })
})
