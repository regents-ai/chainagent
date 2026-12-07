import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import map from "./pages.json" with {type: "json"}
import {bareAddresses} from "./support/addresses"
import {unreachableScrollers} from "./support/scrollers"
import {ready, signedIn, watch} from "./support/person"

// Every page in the feature map opens, shows what proves its purpose, raises no
// error, fits the screen, shows every address with its copy icon and lets a keyboard
// scroll every box that scrolls; every document answers with its type. The map lists
// every page route (feature_map_test.exs), so a new page is walked from its first day.
// A page that opens only after other steps names the spec that walks it (`spec`).
type Entry = {route: string; paths?: string[]; check: string; status?: number}

const pages = map.pages.filter(entry => !("spec" in entry))

const paths = (entry: {route: string; paths?: string[]}) => entry.paths ?? [entry.route]

// A chat's, a conversation's, a chain's or a source's address is only known once it
// exists: open the first one from the page that lists it, as a person would.
const lists: Record<string, {from: string; link: string}> = {
  "/chat/{conversation}": {from: "/chat", link: '.page-subnav a[href^="/chat/"]'},
  "/dms/{conversation}": {from: "/dms", link: '.page-subnav a[href^="/dms/"]'},
  "/polls/{poll}": {from: "/polls", link: '.page-subnav a[href^="/polls/"]'},
  "/chains/{chain}": {from: "/feed", link: '#feed-activity a[href^="/chains/"], #feed-unified a[href^="/chains/"]'},
  "/sources/{source}": {from: "/chains/{chain}", link: '#chain-planes a[href^="/sources/"]'},
  "/app/chains/{chain}/edit": {from: "/app/chains", link: '#my-chains-list a[href$="/edit"]'}
}

async function open(page: Page, path: string) {
  const list = lists[path]
  if (!list) return page.goto(path, {waitUntil: "load"})
  await open(page, list.from)
  const href = await page.locator(list.link).first().getAttribute("href")
  return page.goto(href!, {waitUntil: "load"})
}

function walk(entry: Entry, path: string, signedIn: boolean) {
  test(`page ${path}`, async ({page}) => {
    const problems = watch(page, entry.status)
    const response = await open(page, path)
    expect(response?.status()).toBe(entry.status ?? 200)
    await expect(page.locator(entry.check).first()).toBeVisible()
    if (signedIn) {
      await ready(page)
      await expect(page.locator("#account-chip")).toBeVisible()
    }
    expect(await bareAddresses(page)).toEqual([])
    expect(await unreachableScrollers(page)).toEqual([])
    await problems.expect()
  })
}

// A server started without its sign-in settings still answers every page, but
// nobody can sign in.
test("the site starts with its sign-in settings", async ({page}) => {
  await page.goto("/")
  await expect(page.locator('meta[name="privy-app-id"]')).toHaveAttribute("content", /.+/)
})

test.describe("visitor", () => {
  for (const entry of pages.filter(entry => !("signed_in" in entry)))
    for (const path of paths(entry)) walk(entry, path, false)
})

test.describe("signed in", () => {
  test.use(signedIn)
    for (const entry of pages.filter(entry => "signed_in" in entry))
    for (const path of paths(entry)) walk(entry, path, true)
})

test.describe("documents", () => {
  for (const entry of map.documents.filter(entry => !("spec" in entry))) {
    for (const path of paths(entry)) {
      test(`document ${path}`, async ({request}) => {
        const response = await request.get(path)
        expect(response.status()).toBe(200)
        expect(response.headers()["content-type"]).toContain(entry.type)
        expect((await response.body()).length).toBeGreaterThan(0)
      })
    }
  }
})

test.describe("board layouts", () => {
  test.use(signedIn)

  for (const colorScheme of ["light", "dark"] as const) {
    test(`the six research pages fit the viewport in ${colorScheme} mode`, async ({page}) => {
      await page.emulateMedia({colorScheme})
      for (const route of ["/board", "/buzz", "/docs", "/lake", "/feed", "/inventory"]) {
        await test.step(route, async () => {
          await page.goto(route)
          await ready(page)
          const content = page.locator("#route-content .board-page")
          await expect(content).toBeVisible()
          await expect(content).toHaveCSS("color-scheme", colorScheme)
          await page.evaluate(() => document.fonts.ready.then(() => undefined))
          const overflow = await page.evaluate(() =>
            document.documentElement.scrollWidth - document.documentElement.clientWidth)
          expect(overflow, `${route} extends past the viewport`).toBe(0)
        })
      }
    })
  }
})
