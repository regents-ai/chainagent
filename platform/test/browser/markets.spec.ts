import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {bareAddresses} from "./support/addresses"
import {unreachableScrollers} from "./support/scrollers"
import {signedIn, watch} from "./support/person"

// Markets: a market's page and its day page (MarketLive), the Market on a chain's page
// and editor, and Markets on the Streams page. sign_in.exs seeds a Polymarket market,
// its Yes price every three hours for 45 days with a 15-point rise in the last day,
// the Lake item that rise made, and the friend's public "Harbour reopening" chain tied
// to it, with two dated events and one undated. Chainagent.WalkOffline answers
// Polymarket for each market an admin adds here. Each page fits the screen, shows
// every address with its copy icon and lets a keyboard scroll every box that scrolls.

const market = "Will the north harbour reopen by December 31?"
const claim = "The north harbour reopens before the year ends."
const venue = "https://polymarket.com/market/walk-harbour"

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

async function fits(page: Page) {
  expect(await bareAddresses(page)).toEqual([])
  expect(await unreachableScrollers(page)).toEqual([])
}

test("A reader follows a chain to its market, the move it made and the day of it", async ({page, hasTouch}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/feed")
  await opened(page)
  await press(page.locator('#feed-stream-filter button[phx-value-stream="chains"]'))
  const chain = await page.locator('#feed-unified h3 a[href^="/chains/"]', {hasText: claim}).getAttribute("href")
  await page.goto(chain!)
  await opened(page)

  // The market and its latest price, with Polymarket and a link to the market there.
  const card = page.locator("#chain-market")
  await expect(card.getByRole("link", {name: market})).toHaveAttribute("href", /^\/markets\/[0-9a-f-]{36}$/)
  await expect(page.locator("#chain-market-card-price")).toContainText("58.5%")
  await expect(page.locator("#chain-market-card-venue")).toHaveAttribute("href", venue)

  // A line of the price heads the Timeline, and each dated day has its price; the
  // undated one has none.
  await expect(page.locator("#chain-price svg[role=img]")).toHaveAttribute("aria-label", /Polymarket/)
  await expect(page.locator("#chain-price-venue")).toHaveAttribute("href", venue)
  await expect(page.locator("#chain-planes .chain-plane__price")).toHaveCount(2)
  for (const price of await page.locator("#chain-planes .chain-plane__price").allInnerTexts())
    expect(price).toMatch(/^Yes\s+\d+(\.\d)?%$/)

  // The canvas draws the same prices on a quiet track, with Polymarket named.
  if (hasTouch) await press(page.locator("#chain-view-control label", {hasText: "Canvas"}))
  await expect(page.locator("#chain-canvas")).toHaveAttribute("data-ready", "true")
  await expect(page.locator("#chain-canvas-price")).toBeAttached()
  await expect(page.locator("#chain-canvas-lane-price a")).toHaveAttribute("href", venue)
  await fits(page)

  // The market's page: its price by the hour, its move and the chains tied to it.
  await press(card.getByRole("link", {name: market}))
  await expect(page).toHaveURL(/\/markets\/[0-9a-f-]{36}$/)
  await opened(page)
  await expect(page.locator("#market-price")).toContainText("58.5%")
  await expect(page.locator("#market-venue")).toHaveAttribute("href", venue)
  await expect(page.locator("#market-chart")).toBeVisible()
  await press(page.locator("#market-period-choice label", {hasText: "Quarter"}))
  await expect(page.locator("#market-period-choice input[value=quarter]")).toBeChecked()
  await expect(page.locator("#market-chains-list")).toContainText(claim)
  const move = page.locator("#market-moves-list .market-move__title").first()
  await expect(move).toHaveText(`${market} Yes moved from 43.5% to 58.5% in a day`)
  await fits(page)

  // The move is a Lake item from Polymarket; its link is the market's page for that day.
  await press(move)
  await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
  await opened(page)
  await expect(page.locator("#source-market").getByRole("link", {name: market})).toBeVisible()
  const day = await page.locator("#source-open").getAttribute("href")
  expect(day).toMatch(/\/markets\/[0-9a-f-]{36}\/\d{4}-\d{2}-\d{2}$/)

  await page.goto(new URL(day!).pathname)
  await opened(page)
  await expect(page.locator("#market-day-move")).toContainText("Yes moved from 43.5% to 58.5% in a day")
  await expect(page.locator("#market-period")).toHaveCount(0)
  await fits(page)
  await problems.expect()
})

test.describe("signed in", () => {
  test.use(signedIn)

  test("An admin sees the market read, then adds, pauses, resumes and removes one", async ({page, hasTouch}, info) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)
    const row = (name: string) =>
      page.locator("#markets li.admin-stream").filter({has: page.locator("h3", {hasText: name})})

    await page.goto("/admin/streams")
    await opened(page)
    await expect(page.locator("#markets-large-move")).toHaveText(/10\s+percentage points within 24 hours/)
    const seeded = row(market)
    await expect(seeded.locator('[id$="-state"]')).toHaveText("Active")
    await expect(seeded.locator('[id$="-price"]')).toContainText("58.5%")
    await expect(seeded.locator('[id$="-read"]')).toContainText("UTC")
    await expect(seeded.locator('[id$="-failure"]')).toHaveText("None")

    // An outcome the market doesn't have is refused beside its box; Yes is added.
    const name = `Will the canal reopen by December, ${info.project.name}?`
    await page.locator("#markets-link").fill(`https://polymarket.com/event/canal/walk-${info.project.name}`)
    await page.locator("#markets-outcome").fill("Maybe")
    await press(page.locator("#markets-form button[type=submit]"))
    await expect(page.locator("#markets-outcome-errors")).toContainText("This market’s outcomes are")
    await expect(row(name)).toHaveCount(0)
    await page.locator("#markets-outcome").fill("Yes")
    await press(page.locator("#markets-form button[type=submit]"))
    const added = row(name)
    await expect(added.locator('[id$="-state"]')).toHaveText("Active")
    await expect(page.locator("#markets-link")).toHaveValue("")

    // Paused, it offers Resume; resumed, Pause again; removed, it is gone.
    await press(added.getByRole("button", {name: "Pause"}))
    await expect(added.locator('[id$="-state"]')).toHaveText("Paused")
    await press(added.getByRole("button", {name: "Resume"}))
    await expect(added.locator('[id$="-state"]')).toHaveText("Active")
    await press(added.getByRole("button", {name: "Remove"}))
    await expect(added).toHaveCount(0)
    await expect(seeded).toBeVisible()
    await fits(page)
    await problems.expect()
  })

  test("An owner ties a chain to the market, sees it before publishing, and unties it", async ({page, hasTouch}, info) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)

    await page.goto("/app/chains")
    await opened(page)
    await press(page.locator("#chain-manual-entry summary"))
    await page.locator("#chain-new-title-field").fill(`Harbour ${info.project.name}`)
    await page.locator("#chain-new-claim").fill(`The harbour reopens, ${info.project.name}.`)
    await press(page.locator("#chain-new-form button[type=submit]"))
    await expect(page).toHaveURL(/\/app\/chains\/[0-9a-f-]{36}\/edit$/)
    await opened(page)

    // The market is tied in the editor's Edit view.
    await press(page.locator("#chain-studio-view label", {hasText: "Edit"}))
    await expect(page).toHaveURL(/\/edit\?show=edit$/)
    await expect(page.locator("label[for=market-choice]")).toHaveText("Tie to")
    await page.locator("#market-choice").selectOption({label: `${market} · Yes`})
    await press(page.locator("#market-actions button[type=submit]"))
    await expect(page.locator("#chain-edit-market").getByRole("link", {name: market})).toBeVisible()
    await expect(page.locator("label[for=market-choice]")).toHaveText("Change to")

    // What publishing shows names the market, with Polymarket.
    await press(page.locator("#chain-publish"))
    await expect(page.locator("#chain-preview-market")).toContainText(`${market} · Yes`)
    await expect(page.locator("#chain-preview-market")).toContainText("Polymarket")
    await press(page.locator("#chain-publish-cancel"))

    await press(page.locator("#chain-untie"))
    await expect(page.locator("#chain-edit-market")).toHaveCount(0)
    await expect(page.locator("label[for=market-choice]")).toHaveText("Tie to")
    await fits(page)
    await problems.expect()
  })
})
