import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// The canvas (ChainagentWeb.Components.Canvas, hooks/canvas.ts) on the friend's
// "Bread prices", which has the person's "Mill costs" supporting it and "Baker
// margins" disputing it (sign_in.exs), and on the Feed. A visitor drags the picture
// and it follows the pointer one to one; zooms with the buttons and with ctrl and
// the wheel about the pointer; fits it; meets the cards with the keyboard in date
// order; and switches a layer off, which the address keeps across a reload. On a
// phone the Timeline comes first and the canvas is a tab away. On the Feed, a chain
// that placed the slice's items comes on as a layer and a card opens its item.
// Times on the Feed are read in New York.
test.use({timezoneId: "America/New_York"})

const canvas = (page: Page) => page.locator("#chain-canvas")
const stage = (page: Page) => page.locator("#chain-canvas-stage")

// Where the picture stands: its offset and scale, from the transform the page wrote.
const standing = (world: Locator) =>
  world.evaluate(element => {
    const m = new DOMMatrixReadOnly(getComputedStyle(element).transform)
    return {x: m.e, y: m.f, k: m.a}
  })

async function bread(page: Page) {
  await page.goto("/explore")
  const chain = await page.locator("a.chain-tile__claim", {hasText: "Bread cost more by autumn."}).first().getAttribute("href")
  await page.goto(chain!)
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  return chain!
}

// On a phone the Timeline comes first; the canvas is the tab beside it.
async function showCanvas(page: Page, hasTouch: boolean) {
  if (hasTouch) {
    await expect(page.locator("#chain-timeline")).toBeVisible()
    await expect(canvas(page)).toBeHidden()
    await page.locator("#chain-view-control label", {hasText: "Canvas"}).tap()
  }
  await expect(canvas(page)).toHaveAttribute("data-ready", "true")
  await stage(page).scrollIntoViewIfNeeded()
}

test("the picture follows a drag one to one, zooms about the pointer and fits", async ({page, hasTouch}) => {
  const problems = watch(page)
  const chain = await bread(page)
  await showCanvas(page, hasTouch)
  const world = page.locator("#chain-canvas-world")
  const box = (await stage(page).boundingBox())!

  // A drag that starts on a card moves the picture, exactly as far as the pointer,
  // and opens nothing.
  const card = canvas(page).locator("a.canvas-card__link", {hasText: "Bakers held prices"})
  const from = (await card.boundingBox())!
  const before = await standing(world)
  const [x, y] = [from.x + 40, from.y + 30]
  await page.mouse.move(x, y)
  await page.mouse.down()
  for (const step of [1, 2, 3, 4, 5]) await page.mouse.move(x - 12 * step, y - 8 * step)
  const held = await standing(world)
  expect(held.x - before.x).toBeCloseTo(-60, 0)
  expect(held.y - before.y).toBeCloseTo(-40, 0)
  expect(held.k).toBe(before.k)
  await expect(canvas(page)).toHaveAttribute("data-dragging", "true")
  await page.mouse.up()
  await expect(canvas(page)).not.toHaveAttribute("data-dragging")
  expect(page.url()).toContain(chain)
  expect(page.url()).not.toContain("node=")

  // Plus glides nearer; ctrl and the wheel zoom about the pointer, which stays on
  // the same point of the picture.
  const zoomed = await standing(world)
  await canvas(page).locator('[data-canvas-zoom="in"]').click()
  await expect.poll(async () => (await standing(world)).k).toBeCloseTo(zoomed.k * 1.25, 2)

  const at = {x: box.x + box.width / 2, y: box.y + box.height / 2}
  const near = await standing(world)
  const point = {x: (at.x - box.x - near.x) / near.k, y: (at.y - box.y - near.y) / near.k}
  await page.mouse.move(at.x, at.y)
  await page.keyboard.down("Control")
  await page.mouse.wheel(0, 40)
  await page.keyboard.up("Control")
  const far = await standing(world)
  expect(far.k).toBeLessThan(near.k)
  expect(point.x * far.k + far.x).toBeCloseTo(at.x - box.x, 0)
  expect(point.y * far.k + far.y).toBeCloseTo(at.y - box.y, 0)

  // Fit brings every card into the frame.
  await canvas(page).locator('[data-canvas-zoom="fit"]').click()
  await expect.poll(async () => {
    const frame = (await stage(page).boundingBox())!
    const cards = await canvas(page).locator("a.canvas-card__link").evaluateAll(links => links.map(link => link.getBoundingClientRect().toJSON() as DOMRect))
    return cards.every(c => c.left >= frame.x - 1 && c.right <= frame.x + frame.width + 1 && c.bottom <= frame.y + frame.height + 1)
  }).toBe(true)

  // Far off, the cards are dots.
  for (let n = 0; n < 6; n++) await canvas(page).locator('[data-canvas-zoom="out"]').click()
  await expect(canvas(page)).toHaveAttribute("data-detail", "far")
  await problems.expect()
})

test("the keyboard meets the cards in date order and brings each into view", async ({page, hasTouch}) => {
  test.skip(hasTouch, "a keyboard")
  await bread(page)
  await showCanvas(page, hasTouch)
  const order = await canvas(page).locator("[data-canvas-card] a.canvas-card__link").evaluateAll(links => links.map(link => link.getAttribute("href")))
  expect(order.length).toBeGreaterThan(4)

  await stage(page).focus()
  await page.keyboard.press("ArrowDown")
  const met: (string | null)[] = []
  for (const _ of order) {
    await page.keyboard.press("Tab")
    // A chain card's Open button is met right after its card.
    if (await page.evaluate(() => document.activeElement?.classList.contains("canvas-card__open"))) await page.keyboard.press("Tab")
    const focused = page.locator("#chain-canvas a.canvas-card__link:focus")
    await expect(focused).toBeInViewport()
    met.push(await focused.getAttribute("href"))
  }
  expect(met).toEqual(order)
})

test("supporting and disputing chains are layers, and the address keeps the ones on", async ({page, hasTouch}) => {
  const problems = watch(page)
  const chain = await bread(page)
  await showCanvas(page, hasTouch)
  const layers = page.locator("#chain-layers")
  const mill = layers.locator("button.canvas-layer", {hasText: "Mill costs"})
  const baker = layers.locator("button.canvas-layer", {hasText: "Baker margins"})
  await expect(mill).toHaveAttribute("aria-pressed", "true")
  await expect(baker).toHaveAttribute("aria-pressed", "true")
  await expect(canvas(page).locator(".canvas__lane", {hasText: "Mill costs"})).toHaveAttribute("data-line", "solid")
  await expect(canvas(page).locator(".canvas__lane", {hasText: "Baker margins"})).toHaveAttribute("data-line", "dashed")

  await (hasTouch ? mill.tap() : mill.click())
  await expect(mill).toHaveAttribute("aria-pressed", "false")
  await expect(page).toHaveURL(/[?&]layers=[0-9a-f-]{36}$/)
  await expect(canvas(page).locator(".canvas__lane", {hasText: "Mill costs"})).toHaveCount(0)
  const lanes = await canvas(page).getAttribute("data-lanes")

  await page.reload()
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await showCanvas(page, hasTouch)
  await expect(canvas(page)).toHaveAttribute("data-lanes", lanes!)
  await expect(mill).toHaveAttribute("aria-pressed", "false")
  await expect(baker).toHaveAttribute("aria-pressed", "true")
  expect(page.url()).toContain(chain)
  await problems.expect()
})

test("on the Feed a chain that placed its items comes on as a layer, and a card opens its item", async ({page, hasTouch}) => {
  const problems = watch(page)
  await page.goto("/feed")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  await press(page.locator("#feed-switch label", {hasText: "Canvas"}))
  await expect(page).toHaveURL(/\/feed\?view=canvas$/)
  const feed = page.locator("#feed-canvas")
  await expect(feed).toHaveAttribute("data-ready", "true")
  await expect(feed).toHaveAttribute("data-lanes", "lake")

  const strike = page.locator("#feed-layers button.canvas-layer", {hasText: "Harbour strike"})
  await press(strike)
  await expect(strike).toHaveAttribute("aria-pressed", "true")
  await expect(page).toHaveURL(/\/feed\?view=canvas&layers=[0-9a-f-]{36}$/)
  await expect(feed).toHaveAttribute("data-lanes", /^lake c-[0-9a-f-]{36}$/)
  await expect(feed.locator(".canvas__lane", {hasText: "Harbour strike"})).toBeVisible()

  await page.locator("#feed-canvas-stage").scrollIntoViewIfNeeded()
  const card = feed.locator("a.canvas-card__link", {hasText: "Dock workers strike"})
  await press(card)
  await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
  await problems.expect()
})
