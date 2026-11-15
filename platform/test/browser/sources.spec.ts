import {expect, onThisMachine, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// Every link a chain cites is a source with a page of its own. sign_in.exs seeds the
// friend's public "Harbour ledger", whose evidence cites a report the site read
// (Rain stopped), a link it has not read yet (Harbour ledger) and one whose page is
// gone (Ledger archive); the person cites the rain report in their private "Rain
// diary"; and each width has an uncited notice, brought into the Lake by the person,
// that the site couldn't read at first.
//
// A visitor pastes a link into Explore's search in another spelling and finds the
// chain citing it, opens that chain, sees each source's state in its Timeline and
// follows them to their pages. The person sees their private chain on the rain
// report's page, apart from the public ones, and asks for their notice to be read
// again, which the page shows read without being reloaded.
test.use(signedIn)

const opened = async (page: import("@playwright/test").Page) =>
  expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

test("A visitor looks a link up and follows a chain's sources to their pages", async ({browser, baseURL, extraHTTPHeaders, hasTouch}) => {
  const visitor = await browser.newContext({baseURL, extraHTTPHeaders, storageState: {cookies: [], origins: []}})
  try {
    const outside = await onThisMachine(visitor, baseURL!)
    const page = await visitor.newPage()
    const press = (target: ReturnType<typeof page.locator>) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)

    await page.goto("/explore")
    await opened(page)
    const search = page.locator("#explore-link")

    // Any spelling of a cited link finds the public chains citing it, and only those.
    await search.fill("HTTPS://NEWS.example.com/walk-rain/?utm_source=walk")
    const found = page.locator("#explore-found-chains a.chain-tile__claim")
    await expect(found.filter({hasText: "The harbour kept its own ledger."})).toBeVisible()
    await expect(found.filter({hasText: "The drought raised grain prices."})).toBeVisible()
    await expect(page.locator("#explore-found")).not.toContainText("The rain stopped in May.")
    await expect(page.locator("#explore-found-source .chain-source__state")).toHaveAttribute("data-fetch-state", "retrieved")
    await expect(page.locator("#explore-chains")).toHaveCount(0)

    // A link nobody cited offers to start a chain from it; an empty box brings the newest back.
    await search.fill("https://example.org/never-cited")
    await expect(page.locator("#explore-found-empty")).toBeVisible()
    await expect(page.locator("#explore-found-start")).toBeVisible()
    await search.fill("")
    await expect(page.locator("#explore-chains")).toBeVisible()
    await expect(page.locator("#explore-found")).toHaveCount(0)

    // The chain's Timeline shows each source's state.
    await search.fill("https://news.example.com/walk-ledger-gone")
    await press(page.locator("#explore-found-chains a.chain-tile__claim", {hasText: "The harbour kept its own ledger."}))
    await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}$/)
    const source = (title: string) =>
      page.locator("#chain-planes .chain-source").filter({has: page.locator(".chain-source__title", {hasText: title})})
    for (const [title, state] of [
      ["Rain stopped", "retrieved"],
      ["Harbour ledger", "link_supplied"],
      ["Ledger archive", "unavailable"],
    ]) {
      await expect(source(title).locator(".chain-source__state")).toHaveAttribute("data-fetch-state", state)
    }

    // A source the site couldn't read says why; a visitor isn't offered to ask again.
    await press(source("Ledger archive").locator(".chain-source__title"))
    await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
    await expect(page.locator("#source-page h1")).toHaveText("Ledger archive")
    await expect(page.locator("#source-state")).toHaveAttribute("data-fetch-state", "unavailable")
    await expect(page.locator("#source-reason")).toBeVisible()
    await expect(page.locator("#source-retry")).toHaveCount(0)
    await expect(page.locator("#source-chains-list a.chain-tile__claim")).toHaveText(["The harbour kept its own ledger."])
    await page.goBack()

    // One read: its excerpt, and every public chain citing it with the node that cites it.
    await press(source("Rain stopped").locator(".chain-source__title"))
    await expect(page.locator("#source-page h1")).toHaveText("Rain stopped")
    await expect(page.locator("#source-state")).toHaveAttribute("data-fetch-state", "retrieved")
    await expect(page.locator("#source-excerpt")).toBeVisible()
    await expect(page.locator("#source-open")).toHaveAttribute("href", "https://news.example.com/walk-rain")
    await expect(page.locator("#source-chains-list .chain-cited a")).toHaveText(["Ledger published", "Rain stopped"])
    await expect(page.locator("#source-private")).toHaveCount(0)
    await expect(page.locator("#source-page")).not.toContainText("The rain stopped in May.")

    await problems.expect()
    expect(outside, "the visitor's requests that left the machine").toEqual([])
  } finally {
    await visitor.close()
  }
})

test("A person sees their private chain on a source's page, and asks for one to be read again", async ({page, hasTouch}, info) => {
  const press = (target: ReturnType<typeof page.locator>) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)
  const look = async (link: string) => {
    await page.goto("/explore")
    await opened(page)
    await page.locator("#explore-link").fill(link)
    await press(page.locator("#explore-found-source a"))
    await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
    await opened(page)
  }

  // Their own private chain is listed apart, marked private, and never among the public ones.
  await look("https://news.example.com/walk-rain")
  await expect(page.locator("#source-private-list a.chain-tile__claim")).toHaveText(["The rain stopped in May."])
  await expect(page.locator("#source-private-list")).toContainText("Private")
  await expect(page.locator("#source-chains-list")).not.toContainText("The rain stopped in May.")

  // Asked again, the notice is read, and the page shows it without a reload.
  await look(`https://news.example.com/walk-back-${info.project.name}`)
  await expect(page.locator("#source-state")).toHaveAttribute("data-fetch-state", "unavailable")
  await expect(page.locator("#source-chains-empty")).toBeVisible()
  await press(page.locator("#source-retry"))
  await expect(page.locator("#source-state")).toHaveAttribute("data-fetch-state", "retrieved")
  await expect(page.locator("#source-excerpt")).toBeVisible()
  await expect(page.locator("#source-retry")).toHaveCount(0)
  await expect(page.locator("#source-retry-said p")).toHaveCount(0)

  await problems.expect()
})
