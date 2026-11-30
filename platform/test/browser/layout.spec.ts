import {expect, test} from "./support/test"
import {ready, signedIn} from "./support/person"

// Layout rules that once broke. Each test names the page it was found on.
test.use(signedIn)

for (const path of ["/", "/board", "/buzz", "/explore", "/lake", "/feed", "/docs"]) {
  test(`only the shared navigation and footer appear on ${path}`, async ({page}) => {
    expect((await page.goto(path))?.status()).toBe(200)
    await expect(page.locator(".site-top-bar")).toHaveCount(1)
    await expect(page.locator(".site-footer")).toHaveCount(1)
    await expect(page.locator("#shell-drawer, #shell-rail, #shell-sidebar, #shell-footer, .regent-footer")).toHaveCount(0)
  })
}

test("the phone menu opens across the top and keeps the footer behind it", async ({page, isMobile}) => {
  test.skip(!isMobile, "mobile navigation")
  await page.goto("/rooms/general")
  await ready(page)
  const footer = page.locator(".site-footer")
  await footer.scrollIntoViewIfNeeded()
  const opener = page.locator("#mobile-menu-button")
  await opener.click()
  const sheet = page.locator("#shell-nav-menu:modal")
  await expect(sheet).toBeVisible()
  await expect(sheet).toHaveAttribute("data-settled")
  const box = (await sheet.boundingBox())!
  const viewport = page.viewportSize()!
  expect(box.x).toBeCloseTo(0, 0)
  expect(box.y).toBeCloseTo(0, 0)
  expect(box.width).toBeCloseTo(viewport.width, 0)
  expect(box.height).toBeLessThan(viewport.height)
  // The modal and its backdrop intercept presses across the whole viewport.
  for (const y of [box.height / 2, viewport.height - 1]) {
    expect(await sheet.evaluate((el, y) => el.contains(document.elementFromPoint(innerWidth / 2, y)), y)).toBe(true)
  }
  for (const behind of [page.locator("#route-content"), footer]) {
    await behind.locator("a[href]").first().evaluate(el => (el as HTMLElement).focus())
    expect(await sheet.evaluate(el => el.contains(document.activeElement))).toBe(true)
  }
  await sheet.getByRole("button", {name: "Close menu"}).click()
  await expect(page.locator("#shell-nav-menu")).toBeHidden()
  await expect(opener).toBeFocused()
  await footer.locator("a").first().focus()
  await expect(footer.locator("a").first()).toBeFocused()
})

// Found by the design chief on 12 Nov: on a phone the frosted glass's six looks
// wrapped, leaving Ember alone on a second row. They keep to one row, and the page
// never scrolls sideways.
test("the frosted glass's looks keep to one row", async ({page}) => {
  await page.goto("/animations/frosted-glass")
  const looks = page.getByRole("navigation", {name: "Looks"}).getByRole("link")
  await expect(looks).toHaveCount(6)
  const tops = await looks.evaluateAll(links => links.map(link => Math.round(link.getBoundingClientRect().top)))
  expect(new Set(tops).size).toBe(1)
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(page.viewportSize()!.width)
})
