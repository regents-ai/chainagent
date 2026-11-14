import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// The chain reader's Graph (/chains/:id): the friend's bread chain (sign_in.exs) drawn
// on the GPU beside its Timeline. These checks see the picture draw at 1280, and on a
// phone only once its tab is chosen; press a node in it and see the inspector open;
// choose a node in the Timeline and see the picture bring it into view; move between
// Far, Middle and Near; open the chain it refers to in place; turn a kind of link off
// in both readings; and, without WebGPU, see the Timeline alone.
test.use({launchOptions: {args: ["--enable-unsafe-webgpu", "--enable-gpu"]}})

const graph = (page: Page) => page.locator("#chain-graph")
const timeline = (page: Page) => page.locator("#chain-timeline")
const stage = (page: Page) => graph(page).locator(".chain-graph__stage")
const label = (page: Page, name: string) =>
  graph(page).locator("[data-graph-node]", {has: page.locator(".chain-graph__name", {hasText: name})})

const phone = (page: Page) => page.viewportSize()!.width < 768

async function open(page: Page) {
  await page.goto("/explore")
  const href = await page
    .locator("#explore-chains a.chain-tile__claim", {hasText: "Bread cost more by autumn."})
    .getAttribute("href")
  await page.goto(href!)
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
}

async function choose(page: Page, hasTouch: boolean, view: "Timeline" | "Graph") {
  const tab = page.locator("#chain-view label", {hasText: view})
  await (hasTouch ? tab.tap() : tab.click())
}

async function zoom(page: Page, hasTouch: boolean, level: "Far" | "Middle" | "Near") {
  const control = page.locator("#chain-zoom label", {hasText: level})
  await (hasTouch ? control.tap() : control.click())
  await expect(page.locator(`#chain-zoom input[value="${level.toLowerCase()}"]`)).toBeChecked()
}

/** A press on the node itself, which stands just left of its name and level with the name's foot. */
async function pressNode(page: Page, hasTouch: boolean, name: string) {
  await expect(label(page, name)).toBeVisible()
  await label(page, name).scrollIntoViewIfNeeded()
  const box = (await label(page, name).boundingBox())!
  const [x, y] = [box.x - 12, box.y + box.height - 4]
  await (hasTouch ? page.touchscreen.tap(x, y) : page.mouse.click(x, y))
}

async function inView(page: Page, name: string) {
  await expect(label(page, name)).toBeVisible()
  const shown = (await label(page, name).boundingBox())!
  const room = (await stage(page).boundingBox())!
  expect(shown.x).toBeGreaterThanOrEqual(room.x)
  expect(shown.y).toBeGreaterThanOrEqual(room.y)
  expect(shown.y + shown.height).toBeLessThanOrEqual(room.y + room.height)
}

test("the picture draws beside the Timeline, and a node pressed in it opens", async ({page, hasTouch}) => {
  const problems = watch(page)
  await open(page)

  if (phone(page)) {
    // The Timeline comes first; the picture is one tap away and never starts unseen.
    await expect(timeline(page)).toBeVisible()
    await expect(graph(page)).toBeHidden()
    await page.waitForTimeout(1500)
    await expect(graph(page)).not.toHaveAttribute("data-chain-graph-ready", /.*/)
    await choose(page, hasTouch, "Graph")
    await expect(timeline(page)).toBeHidden()
  } else {
    await expect(page.locator("#chain-view-control")).toBeHidden()
    await expect(timeline(page)).toBeVisible()
  }
  await expect(graph(page)).toBeVisible()
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "true")
  await expect(graph(page).locator("canvas")).toHaveAttribute("aria-details", "chain-timeline")

  await pressNode(page, hasTouch, "Bread cost more")
  await expect(page).toHaveURL(/\?node=[0-9a-f-]{36}$/)
  await expect(page.locator("#chain-inspector-title")).toHaveText("Bread cost more")
  await expect(label(page, "Bread cost more")).toHaveAttribute("data-selected", "true")

  // Far shows the chain as one tile; Near every node; minus steps back out.
  await zoom(page, hasTouch, "Far")
  await expect(graph(page).locator("[data-graph-tile]")).toBeVisible()
  await expect(label(page, "Mills raised flour prices")).toBeHidden()
  await zoom(page, hasTouch, "Near")
  await expect(graph(page).locator("[data-graph-tile]")).toBeHidden()
  await graph(page).locator("canvas").focus()
  await page.keyboard.press("-")
  await expect(page.locator('#chain-zoom input[value="middle"]')).toBeChecked()

  await problems.expect()
})

test("a node chosen in the Timeline comes into view, and a chain opens in place", async ({page, hasTouch}) => {
  const problems = watch(page)
  await open(page)
  if (phone(page)) await choose(page, hasTouch, "Graph")
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "true")
  await zoom(page, hasTouch, "Near")

  if (phone(page)) await choose(page, hasTouch, "Timeline")
  const title = page.locator("#chain-planes a.chain-node__title", {hasText: "Wages stayed flat"})
  await (hasTouch ? title.tap() : title.click())
  await expect(page).toHaveURL(/\?node=[0-9a-f-]{36}$/)
  if (phone(page)) await choose(page, hasTouch, "Graph")
  await graph(page).scrollIntoViewIfNeeded()
  await expect(label(page, "Wages stayed flat")).toHaveAttribute("data-selected", "true")
  await inView(page, "Wages stayed flat")

  // The chain it refers to unfolds into its own planes, in the picture and the Timeline.
  await zoom(page, hasTouch, "Middle")
  const grain = label(page, "Grain prices")
  const node = await grain.getAttribute("data-graph-node")
  const openIt = grain.locator(".chain-graph__open")
  await (hasTouch ? openIt.tap() : openIt.click())
  await expect(graph(page).locator(`[data-graph-node^="${node}/"]`)).toHaveCount(3)
  await expect(page.locator(`#chain-planes [id^="ref-"][id$="-toggle"]`)).toHaveAttribute("aria-expanded", "true")
  await (hasTouch ? openIt.tap() : openIt.click())
  await expect(graph(page).locator(`[data-graph-node^="${node}/"]`)).toHaveCount(0)

  // A kind of link turned off leaves both readings, and comes back.
  const supports = page.locator("#chain-relation-supports")
  const links = page.locator("#chain-planes li.chain-link[id]")
  await expect(links).toHaveCount(6)
  await (hasTouch ? supports.tap() : supports.click())
  await expect(supports).toHaveAttribute("aria-pressed", "false")
  await expect(page).toHaveURL(/hide=supports/)
  await expect(links).toHaveCount(4)
  await expect(graph(page)).toHaveAttribute("data-hidden", "supports")
  await (hasTouch ? supports.tap() : supports.click())
  await expect(links).toHaveCount(6)

  await problems.expect()
})

test("without WebGPU the Timeline shows alone", async ({page}) => {
  await page.addInitScript(() => Object.defineProperty(Navigator.prototype, "gpu", {get: () => undefined}))
  const problems = watch(page)
  await open(page)
  await expect(graph(page)).toHaveAttribute("data-chain-graph-ready", "false")
  await expect(graph(page)).toBeHidden()
  await expect(page.locator("#chain-view-control")).toBeHidden()
  await expect(timeline(page)).toBeVisible()
  await problems.expect()
})
