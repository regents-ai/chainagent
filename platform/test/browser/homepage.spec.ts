import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The home page (HomeLive): the plain-English Take workbench (home_demo.spec.ts),
// then the newest public Cause & Effect Chain whole with its Spine and canvas,
// recent public C&E Chains as tiles, the personal agent quickstart, and the shared footer.
const picture = (page: Page) => page.locator("#home-canvas")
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
  const parts = ["#home-title", "#home-workbench", "#home-chain-claim", "#home-spine", "#home-recent", ".site-footer"]
  const boxes = await Promise.all(parts.map(selector => boxOf(page, selector)))
  for (const [index, box] of boxes.entries()) {
    expect(box.left, `${parts[index]} inside the screen`).toBeGreaterThanOrEqual(0)
    expect(box.right, `${parts[index]} inside the screen`).toBeLessThanOrEqual(width)
    if (index > 0) expect(box.top, `${parts[index]} under ${parts[index - 1]}`).toBeGreaterThanOrEqual(boxes[index - 1]!.bottom - 1)
  }
  const [spine, drawn] = [boxes[3]!, await boxOf(page, "#home-canvas")]
  if (width >= 1024) expect(drawn.left, "the picture beside the Spine").toBeGreaterThanOrEqual(spine.right)
  else expect(drawn.top, "the picture under the Spine").toBeGreaterThanOrEqual(spine.bottom)
}

test("without scripts the page is whole: the workbench, a public chain, and the footer", async ({browser}) => {
  const context = await browser.newContext({javaScriptEnabled: false})
  const page = await context.newPage()
  await page.goto("/")

  await expect(page.getByRole("heading", {level: 1})).toHaveText("Turn any Take into a Cause & Effect Chain.")
  await expect(page.locator("#home-workbench-steps li")).toHaveCount(4)
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("BTC")
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("PLTR")
  await expect(page.locator("#home-workbench-predictions li").first()).toBeVisible()
  await expect(page.locator("#home-workbench-feeds li").first()).toBeVisible()

  const claim = page.locator("#home-chain-claim a")
  const chain = await claim.getAttribute("href")
  expect(chain).toMatch(/^\/chains\/[0-9a-f-]{36}$/)
  const spine = page.locator("#home-spine li a")
  expect(await spine.count()).toBeGreaterThan(0)
  for (const href of await spine.evaluateAll(links => links.map(link => link.getAttribute("href"))))
    expect(href).toMatch(new RegExp(`^${chain}\\?node=[0-9a-f-]{36}$`))
  await expect(page.locator("#home-recent a.chain-tile__claim").first()).toHaveAttribute("href", /^\/chains\/[0-9a-f-]{36}$/)
  await expect(page.locator("#home-empty")).toHaveCount(0)

  await expect(page.locator(".site-footer")).toContainText("© 2026 Regents Labs")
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
        const ground = await lightness(page)
        expect(colorScheme === "light" ? ground > 0.5 : ground < 0.5, `the ground's lightness, ${ground}`).toBe(true)
        await picture(page).scrollIntoViewIfNeeded()
        await expect(picture(page)).toHaveAttribute("data-ready", "true")
        await inOrder(page)
        await problems.expect()
      })
    }
  })
}

test("a card pressed in the picture opens on the chain's page", async ({page, hasTouch}) => {
  test.setTimeout(90_000)
  const problems = watch(page)
  let name = ""

  await expect(async () => {
    await open(page)
    const chain = await page.locator("#home-chain-claim a").getAttribute("href")
    await picture(page).scrollIntoViewIfNeeded()
    await expect(picture(page)).toHaveAttribute("data-ready", "true")

    name = (await page.locator("#home-spine li a").first().textContent())!.trim()
    const card = picture(page).locator("a.canvas-card__link", {hasText: name}).first()
    await (hasTouch ? card.tap() : card.click())

    await expect(page).toHaveURL(new RegExp(`${chain}\\?node=[0-9a-f-]{36}$`))
  }).toPass({timeout: 60_000})

  await expect(page.locator("#chain-inspector-title")).toHaveText(name)
  await problems.expect()
})

test("the page scrolls past the picture", async ({page, hasTouch}) => {
  test.skip(!hasTouch, "a finger on the picture")
  await open(page)
  await picture(page).scrollIntoViewIfNeeded()
  await expect(picture(page)).toHaveAttribute("data-ready", "true")
  await expect(picture(page).locator(".canvas__stage")).toHaveCSS("touch-action", "auto")
})

// The brand, agent tools and Sign in stay visible, aligned, and tappable in the bar.
test("the bar holds the name, tools agents see, and Sign in", async ({page, hasTouch}) => {
  await open(page)
  const [brand, button, signIn] = await Promise.all([
    boxOf(page, "#home-brand"),
    boxOf(page, "#home-agent-tools-button"),
    boxOf(page, "#account-control [data-account-target='sign-in']"),
  ])
  expect(Math.abs(brand.top + brand.height / 2 - (button.top + button.height / 2)), "tools level").toBeLessThan(3)
  expect(Math.abs(brand.top + brand.height / 2 - (signIn.top + signIn.height / 2)), "sign-in level").toBeLessThan(3)
  expect(button.left, "tools clear of the brand").toBeGreaterThanOrEqual(brand.right)
  expect(button.right).toBeLessThanOrEqual(page.viewportSize()!.width)
  expect(signIn.right).toBeLessThanOrEqual(page.viewportSize()!.width)
  expect(button.height, "tools tap target").toBeGreaterThanOrEqual(hasTouch ? 40 : 32)
  expect(signIn.height, "sign-in tap target").toBeGreaterThanOrEqual(hasTouch ? 40 : 32)
  const press = page.locator("#home-agent-tools-button")
  await (hasTouch ? press.tap() : press.click())
  await expect(page.getByRole("dialog", {name: /^Agents see \d+ WebMCP Tools$/})).toBeVisible()
})

test.describe("quickstart", () => {
  test.use({permissions: ["clipboard-read", "clipboard-write"]})

  test("each mode copies the displayed command and keeps the page inside the screen", async ({page}) => {
    await open(page)
    expect(await page.locator("#home-title").textContent()).toBe("Turn any Take into a Cause & Effect Chain.")
    const origin = new URL((await page.locator('link[rel="canonical"]').getAttribute("href"))!).origin
    const modes = page.getByRole("group", {name: "Agent quickstart"})
    for (const [mode, pattern] of [
      ["MCP", new RegExp(`^${origin.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}/mcp/research$`)],
      ["HTTP", new RegExp(`^curl -fsS '${origin.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}/api/v1/takes/scaffold\\?take=.*'$`)],
      ["Skill", new RegExp(`^${origin.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}/\\.well-known/agent-skills/chainagent-use/SKILL\\.md$`)],
    ] as const) {
      const choice = modes.getByRole("button", {name: mode, exact: true})
      await choice.click()
      await expect(choice).toHaveAttribute("aria-pressed", "true")
      const command = (await page.locator("#home-install-command").textContent())!.trim()
      expect(command).toMatch(pattern)
      await page.locator("#home-install-copy").click()
      await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(command)
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(page.viewportSize()!.width)
    }
  })
})
