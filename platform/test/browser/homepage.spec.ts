import {mkdirSync} from "node:fs"
import {join} from "node:path"
import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

const shotsDir = process.env.HERO_SHOTS_DIR
async function maybeShot(page: Page, name: string) {
  if (!shotsDir) return
  mkdirSync(shotsDir, {recursive: true})
  await page.screenshot({path: join(shotsDir, `${name}.png`), fullPage: false})
}

// The home page (HomeLive): the site's line, Feed + New Claim actions on the left,
// Agent-native (WebMCP | MCP | CLI modals, GitHub, Agent guide) on the right, the
// journey and demo (home_demo.spec.ts), then the newest public chain whole, its claim,
// its Spine and a still picture of its canvas, then the next newest as tiles, and the
// shared footer. The walk's database holds the friend's public chains (sign_in.exs),
// so a chain always shows; the page without one is checked in home_live_test.exs.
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
  const parts = ["#home-title", ".home-hero__actions", "#home-chain-claim", "#home-spine", "#home-recent", ".site-footer"]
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

test("without scripts the page is whole: the line, its ways on, a chain and the tiles", async ({browser}) => {
  const context = await browser.newContext({javaScriptEnabled: false})
  const page = await context.newPage()
  await page.goto("/")

  await expect(page.getByRole("heading", {level: 1})).toHaveText("Build a cause & effect chain.")
  const hero = page.locator(".home-hero")
  const github = "https://github.com/regents-ai/chainagent"
  const actions = hero.locator(".home-hero__actions")
  await expect(actions.getByRole("link").first()).toHaveText("Feed")
  await expect(actions.getByRole("link").first()).toHaveAttribute("href", "/feed")
  await expect(actions.getByRole("link", {name: "New Claim"})).toHaveAttribute("href", "/app/chains")
  await expect(hero.getByRole("link", {name: "Explore"})).toHaveCount(0)
  await expect(page.locator("#home-agent-tools-button")).toHaveCount(0)

  const agentPanel = hero.locator("#home-agent-native")
  await expect(agentPanel.getByRole("heading", {name: "Agent-native"})).toBeVisible()
  await expect(agentPanel.getByRole("button", {name: "WebMCP", exact: true})).toBeVisible()
  await expect(agentPanel.getByRole("button", {name: "MCP", exact: true})).toBeVisible()
  await expect(agentPanel.getByRole("button", {name: "CLI", exact: true})).toBeVisible()
  await expect(agentPanel.getByRole("link", {name: "GitHub"})).toHaveAttribute("href", github)
  await expect(agentPanel.getByRole("link", {name: "Agent guide"})).toHaveAttribute("href", "/agents")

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
        // The page follows the device's theme, as every other page does.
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

  // The homepage shows the newest public chain, and other checks publish chains
  // while this one runs. One published between reading the chain shown and
  // pressing its card puts another chain under the press, so the homepage is
  // opened and pressed again.
  await expect(async () => {
    await open(page)
    const chain = await page.locator("#home-chain-claim a").getAttribute("href")
    await picture(page).scrollIntoViewIfNeeded()
    await expect(picture(page)).toHaveAttribute("data-ready", "true")

    // The Spine's first node, as its card in the picture.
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

// The top bar stays clean and the Agent-native hero panel opens WebMCP, MCP, and CLI modals.
test("the bar stays clean and the Agent-native hero panel sits beside the masthead on desktop", async ({page, hasTouch}, info) => {
  await open(page)
  await maybeShot(page, `hero-light-${info.project.name}`)
  const [brand, signIn, masthead, agentCard] = await Promise.all([
    boxOf(page, "#home-brand"),
    boxOf(page, "#account-control [data-account-target='sign-in']"),
    boxOf(page, ".home-hero__masthead"),
    boxOf(page, "#home-agent-native"),
  ])
  const width = page.viewportSize()!.width
  expect(Math.abs(brand.top + brand.height / 2 - (signIn.top + signIn.height / 2)), "sign-in level").toBeLessThan(2)
  expect(signIn.right).toBeLessThanOrEqual(width)
  expect(signIn.height, "sign-in tap target").toBeGreaterThanOrEqual(hasTouch ? 44 : 40)
  await expect(page.locator("#home-agent-tools-button")).toHaveCount(0)
  expect(agentCard.left).toBeGreaterThanOrEqual(0)
  expect(agentCard.right).toBeLessThanOrEqual(width)
  if (width >= 960) expect(agentCard.left, "Agent-native on right of hero").toBeGreaterThanOrEqual(masthead.right - 1)
  else expect(agentCard.top, "Agent-native stacked below masthead").toBeGreaterThanOrEqual(masthead.bottom - 1)

  const press = (target: ReturnType<typeof page.locator>) => (hasTouch ? target.tap() : target.click())
  await press(page.locator("#home-agent-webmcp"))
  const webmcpDialog = page.getByRole("dialog", {name: /^Agents see \d+ WebMCP Tools$/})
  await expect(webmcpDialog).toBeVisible()
  await expect(webmcpDialog).toHaveAttribute("data-settled")
  await maybeShot(page, `modal-webmcp-${info.project.name}`)
  await page.keyboard.press("Escape")

  await press(page.locator("#home-agent-mcp"))
  const mcpDialog = page.getByRole("dialog", {name: "Chainagent over MCP"})
  await expect(mcpDialog).toBeVisible()
  await expect(mcpDialog).toHaveAttribute("data-settled")
  await maybeShot(page, `modal-mcp-${info.project.name}`)
  await page.keyboard.press("Escape")

  await press(page.locator("#home-agent-cli"))
  const cliDialog = page.getByRole("dialog", {name: "Chainagent over CLI"})
  await expect(cliDialog).toBeVisible()
  await expect(cliDialog).toHaveAttribute("data-settled")
  await maybeShot(page, `modal-cli-${info.project.name}`)
  await page.keyboard.press("Escape")

  // Tour covers the new hero areas (Feed -> New Claim -> Agent-native).
  await press(page.locator("#home-tour-start"))
  await expect(page.locator("[data-tour-title]")).toHaveText("Feed")
  await press(page.locator("[data-tour-next]"))
  await expect(page.locator("[data-tour-title]")).toHaveText("New Claim")
  await press(page.locator("[data-tour-next]"))
  await expect(page.locator("[data-tour-title]")).toHaveText("Agent-native")
  await page.waitForTimeout(450)
  await maybeShot(page, `tour-agent-${info.project.name}`)
  await press(page.locator("[data-tour-skip]"))
  await expect(page.locator("[data-tour-stage]")).toBeHidden()

  await page.emulateMedia({colorScheme: "dark"})
  await maybeShot(page, `hero-dark-${info.project.name}`)
})

test.describe("quickstart", () => {
  test.use({permissions: ["clipboard-read", "clipboard-write"]})

  test("each mode copies the displayed command and keeps the hero inside the screen", async ({page}) => {
    await open(page)
    expect(await page.locator("#home-title").textContent()).toBe("Build a cause & effect chain.")
    const origin = new URL((await page.locator('link[rel="canonical"]').getAttribute("href"))!).origin
    const modes = page.getByRole("group", {name: "Agent quickstart"})
    for (const [mode, command] of [
      ["MCP", origin + "/mcp/research"],
      ["HTTP", "curl -fsS '" + origin + "/api/v1/chains'"],
      ["Skill", origin + "/.well-known/agent-skills/chainagent-use/SKILL.md"],
    ] as const) {
      const choice = modes.getByRole("button", {name: mode, exact: true})
      await choice.click()
      await expect(choice).toHaveAttribute("aria-pressed", "true")
      await expect(page.locator("#home-install-command")).toHaveText(command)
      await page.locator("#home-install-copy").click()
      await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(command)
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBe(page.viewportSize()!.width)
    }
  })
})
