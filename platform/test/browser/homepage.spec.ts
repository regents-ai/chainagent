import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The home page (HomeLive): the site's line and its ways on (Feed, New, Explore, the agent
// guide), then the newest public chain whole, its claim, its Spine and a still picture
// of its Graph, then the next newest as tiles, and the shared footer. The walk's
// database holds the friend's public chains (sign_in.exs), so a chain always shows;
// the page without one is checked in home_live_test.exs. These checks see it at
// desktop and phone width, signed in and out, in either theme; press a node in the
// picture and land on the chain's page with that node open; and, without WebGPU, see
// the Spine alone.
test.use({launchOptions: {args: ["--enable-unsafe-webgpu", "--enable-gpu"]}})

const graph = (page: Page) => page.locator("#home-graph")
const boxOf = (page: Page, selector: string) =>
  page.locator(selector).first().evaluate(element => element.getBoundingClientRect().toJSON() as DOMRect)

// How light the page's ground is, from 0 to 1, whatever colour form the page names it in.
const lightness = (page: Page) =>
  page.evaluate(() => {
    const colour = [document.body, document.documentElement]
      .map(element => getComputedStyle(element).backgroundColor)
      .find(colour => !/^(transparent|rgba\(0, 0, 0, 0\))$/.test(colour))!
    const paint = document.createElement("canvas").getContext("2d")!
    paint.fillStyle = colour
    paint.fillRect(0, 0, 1, 1)
    const [r, g, b] = paint.getImageData(0, 0, 1, 1).data
    return (r! + g! + b!) / 765
  })

async function open(page: Page) {
  await page.goto("/")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
}

// The page reads from the top down, one part under the next, each inside the screen,
// with the Spine beside the picture where there is room for both.
async function inOrder(page: Page) {
  const width = page.viewportSize()!.width
  const parts = ["#home-title", ".home-hero__actions", "#home-chain-claim", "#home-spine", "#home-recent", ".regent-footer"]
  const boxes = await Promise.all(parts.map(selector => boxOf(page, selector)))
  for (const [index, box] of boxes.entries()) {
    expect(box.left, `${parts[index]} inside the screen`).toBeGreaterThanOrEqual(0)
    expect(box.right, `${parts[index]} inside the screen`).toBeLessThanOrEqual(width)
    if (index > 0) expect(box.top, `${parts[index]} under ${parts[index - 1]}`).toBeGreaterThanOrEqual(boxes[index - 1]!.bottom - 1)
  }
  const [spine, picture] = [boxes[3]!, await boxOf(page, "#home-graph")]
  if (width >= 1024) expect(picture.left, "the picture beside the Spine").toBeGreaterThanOrEqual(spine.right)
  else expect(picture.top, "the picture under the Spine").toBeGreaterThanOrEqual(spine.bottom)
}

test("without scripts the page is whole: the line, its ways on, a chain and the tiles", async ({browser}) => {
  const context = await browser.newContext({javaScriptEnabled: false})
  const page = await context.newPage()
  await page.goto("/")

  await expect(page.getByRole("heading", {level: 1})).toHaveText("Cause and effect, built from sources")
  const hero = page.locator(".home-hero")
  await expect(hero.getByRole("link").first()).toHaveText("Feed")
  await expect(hero.getByRole("link", {name: "Feed"})).toHaveAttribute("href", "/feed")
  await expect(hero.getByRole("link", {name: "New"})).toHaveAttribute("href", "/app/chains")
  await expect(hero.getByRole("link", {name: "Explore"})).toHaveAttribute("href", "/explore")
  await expect(hero.getByRole("link", {name: "Agent guide"})).toHaveAttribute("href", "/agents")

  const claim = page.locator("#home-chain-claim a")
  const chain = await claim.getAttribute("href")
  expect(chain).toMatch(/^\/chains\/[0-9a-f-]{36}$/)
  const spine = page.locator("#home-spine li a")
  expect(await spine.count()).toBeGreaterThan(0)
  for (const href of await spine.evaluateAll(links => links.map(link => link.getAttribute("href"))))
    expect(href).toMatch(new RegExp(`^${chain}\\?node=[0-9a-f-]{36}$`))
  await expect(page.locator("#home-recent a.chain-tile__claim").first()).toHaveAttribute("href", /^\/chains\/[0-9a-f-]{36}$/)
  await expect(page.locator("#home-empty")).toHaveCount(0)

  await expect(page.locator(".regent-footer")).toContainText("© 2026 Regents Labs")
  await context.close()
})

for (const [who, use] of [["a visitor", {}], ["a signed-in person", signedIn]] as const) {
  test.describe(who, () => {
    test.use(use)

    for (const colorScheme of ["light", "dark"] as const) {
      test(`the page reads in order and draws its picture, ${colorScheme}`, async ({page}) => {
        await page.emulateMedia({colorScheme})
        const problems = watch(page)
        await open(page)
        // The page follows the device's theme, as every other page does.
        const ground = await lightness(page)
        expect(colorScheme === "light" ? ground > 0.5 : ground < 0.5, `the ground's lightness, ${ground}`).toBe(true)
        await graph(page).scrollIntoViewIfNeeded()
        await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "true")
        await inOrder(page)
        await problems.expect()
      })
    }
  })
}

test("a node pressed in the picture opens on the chain's page", async ({page, hasTouch}) => {
  const problems = watch(page)
  await open(page)
  const chain = await page.locator("#home-chain-claim a").getAttribute("href")
  await graph(page).scrollIntoViewIfNeeded()
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "true")

  // The Spine's first node: its link on in time falls to the right, so its name sits
  // above it, and the node stands just left of the name, level with its foot.
  const name = (await page.locator("#home-spine li a").first().textContent())!.trim()
  const label = graph(page).locator("[data-graph-node]", {has: page.locator(".chain-graph__name", {hasText: name})}).first()
  await expect(label).toBeVisible()
  const box = (await label.boundingBox())!
  const [x, y] = [box.x - 12, box.y + box.height - 4]
  await (hasTouch ? page.touchscreen.tap(x, y) : page.mouse.click(x, y))

  await expect(page).toHaveURL(new RegExp(`${chain}\\?node=[0-9a-f-]{36}$`))
  await expect(page.locator("#chain-inspector-title")).toHaveText(name)
  await problems.expect()
})

test("the page scrolls past the picture", async ({page, hasTouch}) => {
  test.skip(!hasTouch, "a finger on the picture")
  await open(page)
  await graph(page).scrollIntoViewIfNeeded()
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "true")
  await expect(graph(page).locator("canvas")).toHaveCSS("touch-action", "auto")
})

test("without WebGPU the Spine stands alone", async ({page}) => {
  await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "gpu", {get: () => undefined}))
  const problems = watch(page)
  await open(page)
  // Brought to the screen, where the picture would start, without waiting for it to show.
  await graph(page).evaluate(element => element.scrollIntoView({block: "center"}))
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "false")
  await expect(graph(page)).toBeHidden()
  await expect(page.locator("#home-spine")).toBeVisible()
  await problems.expect()
})

// The count of tools agents see, in the bar, opens their list.
test("the bar holds the name and the tools agents see", async ({page, hasTouch}) => {
  await open(page)
  const [brand, button] = await Promise.all([boxOf(page, "#home-brand"), boxOf(page, "#home-agent-tools-button")])
  expect(Math.abs(brand.top + brand.height / 2 - (button.top + button.height / 2)), "level").toBeLessThan(2)
  expect(button.right).toBeLessThanOrEqual(page.viewportSize()!.width)
  expect(button.height, "a full tap target").toBeGreaterThanOrEqual(44)
  const press = page.locator("#home-agent-tools-button")
  await (hasTouch ? press.tap() : press.click())
  await expect(page.getByRole("dialog", {name: /^Agents see \d+ WebMCP Tools$/})).toBeVisible()
})
