import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// The canvas (ChainagentWeb.Components.Canvas, hooks/canvas.ts) on the friend's
// "Bread prices", which has the person's "Mill costs" supporting it and "Baker
// margins" disputing it, and Lake items on its own dates (sign_in.exs), and on the
// Feed. A visitor drags the picture and it follows the pointer one to one, with the
// page behind it still; zooms with the buttons and with ctrl and the wheel about the
// pointer; fits it, with no card under a control or the Layers panel; reads the
// lines' words near, none over another; meets the cards with the keyboard in date
// order; switches layers off, one or all, which the address keeps across a reload;
// turns the Lake on, whose dots link to their items; and fills the window, which
// Escape leaves. On a phone the Timeline comes first, the canvas is a tab away, and
// Layers is a sheet from its button. On the Feed, the first chains that placed the
// slice's items are on, and a card opens its item. Times on the Feed are read in
// New York.
test.use({timezoneId: "America/New_York"})

const canvas = (page: Page) => page.locator("#chain-canvas")
const stage = (page: Page) => page.locator("#chain-canvas-stage")
const press = (target: Locator, hasTouch: boolean) => (hasTouch ? target.tap() : target.click())

// Where the picture stands: its offset and scale, from the transform the page wrote.
const standing = (world: Locator) =>
  world.evaluate(element => {
    const m = new DOMMatrixReadOnly(getComputedStyle(element).transform)
    return {x: m.e, y: m.f, k: m.a}
  })

// Where the picture stands once a glide has ended: the same over two frames. A
// glide's last steps are too small for a scale check to see, and on a busy machine
// one can still be running when the check reads it.
const settled = async (world: Locator) => {
  const still = () =>
    world.evaluate(
      element =>
        new Promise<boolean>(resolve => {
          const now = getComputedStyle(element).transform
          requestAnimationFrame(() => requestAnimationFrame(() => resolve(getComputedStyle(element).transform === now)))
        }),
    )
  await expect.poll(still).toBe(true)
  return standing(world)
}

type Rect = {left: number; top: number; right: number; bottom: number}
const rects = (where: Locator) =>
  where.evaluateAll(found =>
    found
      .filter(element => getComputedStyle(element).opacity !== "0" && getComputedStyle(element).display !== "none")
      .map(element => {
        const r = element.getBoundingClientRect()
        return {left: r.left, top: r.top, right: r.right, bottom: r.bottom}
      }),
  )
const overlap = (a: Rect, b: Rect) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom

async function bread(page: Page, query = "") {
  await page.goto("/feed")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await page.locator('#feed-stream-filter button[phx-value-stream="chains"]').click()
  const chain = await page.locator('#feed-unified h3 a[href^="/chains/"]', {hasText: "Bread cost more by autumn."}).first().getAttribute("href")
  await page.goto(chain! + query)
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

// No card is under the controls or the Layers panel, and every card is in the frame.
async function clear(page: Page) {
  const frame = (await stage(page).boundingBox())!
  const cards = await rects(canvas(page).locator("a.canvas-card__link"))
  const over = await rects(canvas(page).locator("[data-canvas-tools], [data-canvas-panel]"))
  expect(cards.length).toBeGreaterThan(4)
  return cards.every(
    card =>
      card.left >= frame.x - 1 &&
      card.right <= frame.x + frame.width + 1 &&
      card.top >= frame.y - 1 &&
      card.bottom <= frame.y + frame.height + 1 &&
      over.every(control => !overlap(card, control)),
  )
}

test("the picture follows a drag one to one, zooms about the pointer and fits clear of its controls", async ({page, hasTouch}) => {
  const problems = watch(page)
  const chain = await bread(page)
  await showCanvas(page, hasTouch)
  const world = page.locator("#chain-canvas-world")
  const box = (await stage(page).boundingBox())!

  // The first view already fits every layer on, clear of the controls.
  await expect.poll(() => clear(page)).toBe(true)

  // A drag that starts on a card moves the picture, exactly as far as the pointer,
  // opens nothing, and leaves the page behind where it was.
  const card = canvas(page).locator("a.canvas-card__link", {hasText: "Bakers held prices"})
  const from = (await card.boundingBox())!
  const before = await standing(world)
  const scrolled = await page.evaluate(() => window.scrollY)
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
  expect(await page.evaluate(() => window.scrollY)).toBe(scrolled)
  expect(page.url()).toContain(chain)
  expect(page.url()).not.toContain("node=")

  // Plus glides nearer; ctrl and the wheel zoom about the pointer, which stays on
  // the same point of the picture.
  const zoomed = await standing(world)
  await canvas(page).locator('[data-canvas-zoom="in"]').click()
  await expect.poll(async () => (await standing(world)).k).toBeCloseTo(zoomed.k * 1.25, 2)

  const at = {x: box.x + box.width / 2, y: box.y + box.height / 2}
  const near = await settled(world)
  const point = {x: (at.x - box.x - near.x) / near.k, y: (at.y - box.y - near.y) / near.k}
  await page.mouse.move(at.x, at.y)
  await page.keyboard.down("Control")
  await page.mouse.wheel(0, 40)
  await page.keyboard.up("Control")
  const far = await standing(world)
  expect(far.k).toBeLessThan(near.k)
  expect(point.x * far.k + far.x).toBeCloseTo(at.x - box.x, 0)
  expect(point.y * far.k + far.y).toBeCloseTo(at.y - box.y, 0)

  // Fit brings every card into the frame, none under a control.
  await canvas(page).locator('[data-canvas-zoom="fit"]').click()
  await expect.poll(() => clear(page)).toBe(true)

  // Far off, the cards are blocks of their colour and the words are gone.
  for (let n = 0; n < 8; n++) await canvas(page).locator('[data-canvas-zoom="out"]').click()
  await expect(canvas(page)).toHaveAttribute("data-detail", "far")
  await expect.poll(() => rects(canvas(page).locator("[data-canvas-word]"))).toEqual([])
  await problems.expect()
})

test("near, the lines' words read and none lies over another", async ({page, hasTouch}) => {
  await bread(page)
  await showCanvas(page, hasTouch)
  const world = page.locator("#chain-canvas-world")
  while ((await standing(world)).k < 1) await canvas(page).locator('[data-canvas-zoom="in"]').click()
  await expect(canvas(page)).toHaveAttribute("data-detail", "near")
  await expect.poll(async () => (await rects(canvas(page).locator("[data-canvas-word]"))).length).toBeGreaterThan(2)
  const words = await rects(canvas(page).locator("[data-canvas-word]"))
  for (const [i, a] of words.entries()) for (const b of words.slice(i + 1)) expect(overlap(a, b)).toBe(false)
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

test("supporting and disputing chains are layers in their colours, and the address keeps the ones on", async ({page, hasTouch}) => {
  const problems = watch(page)
  const chain = await bread(page)
  await showCanvas(page, hasTouch)
  const layers = page.locator("#chain-layers")

  // Beside a picture this narrow, Layers starts closed and opens from its button.
  await expect(layers).toBeHidden()
  await press(canvas(page).locator("[data-canvas-panel-toggle]"), hasTouch)
  await expect(layers).toBeVisible()

  const mill = layers.locator("button.canvas-layer", {hasText: "Mill costs"})
  const baker = layers.locator("button.canvas-layer", {hasText: "Baker margins"})
  await expect(mill).toHaveAttribute("aria-pressed", "true")
  await expect(baker).toHaveAttribute("aria-pressed", "true")
  const millLane = canvas(page).locator(".canvas__lane", {hasText: "Mill costs"})
  const bakerLane = canvas(page).locator(".canvas__lane", {hasText: "Baker margins"})
  await expect(millLane).toHaveAttribute("data-line", "solid")
  await expect(bakerLane).toHaveAttribute("data-line", "dashed")
  // Each in its own colour, the one its row in Layers wears.
  const tones = [await millLane.getAttribute("data-tone"), await bakerLane.getAttribute("data-tone")]
  expect(new Set(tones).size).toBe(2)
  await expect(mill).toHaveAttribute("data-tone", tones[0]!)

  // Turning one off moves nothing else.
  const card = canvas(page).locator("[data-canvas-card]").first()
  const where = await card.boundingBox()
  await press(mill, hasTouch)
  await expect(mill).toHaveAttribute("aria-pressed", "false")
  await expect(page).toHaveURL(/[?&]layers=[0-9a-f-]{36}$/)
  await expect(millLane).toHaveCount(0)
  const after = (await card.boundingBox())!
  expect(after.x).toBeCloseTo(where!.x, 0)
  expect(after.y).toBeCloseTo(where!.y, 0)
  const lanes = await canvas(page).getAttribute("data-lanes")

  await page.reload()
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await showCanvas(page, hasTouch)
  await expect(canvas(page)).toHaveAttribute("data-lanes", lanes!)
  await press(canvas(page).locator("[data-canvas-panel-toggle]"), hasTouch)
  await expect(mill).toHaveAttribute("aria-pressed", "false")
  await expect(baker).toHaveAttribute("aria-pressed", "true")
  expect(page.url()).toContain(chain)

  // None turns every layer off, All every one on, the Lake with them.
  await press(layers.locator("button", {hasText: "None"}), hasTouch)
  await expect(canvas(page)).toHaveAttribute("data-lanes", "chain")
  await expect(page).toHaveURL(/[?&]layers=$/)
  await press(layers.locator("button", {hasText: "All"}), hasTouch)
  await expect(baker).toHaveAttribute("aria-pressed", "true")
  await expect(mill).toHaveAttribute("aria-pressed", "true")
  await problems.expect()
})

test("the Lake beneath shows the items of the chain's dates as dots, each linking to its item", async ({page, hasTouch}) => {
  const problems = watch(page)
  await bread(page)
  await showCanvas(page, hasTouch)
  await expect(canvas(page).locator("[data-canvas-dot]")).toHaveCount(0)
  await press(canvas(page).locator("[data-canvas-panel-toggle]"), hasTouch)
  const lake = page.locator("#chain-layers-lake")
  await expect(lake).toHaveAttribute("aria-pressed", "false")
  await press(lake, hasTouch)
  await expect(lake).toHaveAttribute("aria-pressed", "true")
  const dots = canvas(page).locator("a[data-canvas-dot]")
  await expect.poll(() => dots.count()).toBeGreaterThan(5)
  await expect(dots.first()).toHaveAttribute("href", /^\/sources\/[0-9a-f-]{36}$/)
  await expect(dots.first()).toHaveAttribute("aria-label", /Grain market note/)
  await problems.expect()
})

test("the canvas fills the window from the address, and Escape returns it to the page", async ({page, hasTouch}) => {
  const problems = watch(page)
  await bread(page)
  await showCanvas(page, hasTouch)
  await press(canvas(page).locator("#chain-canvas-expand"), hasTouch)
  await expect(canvas(page)).toHaveAttribute("data-full", "true")
  await expect(page).toHaveURL(/[?&]full=1/)
  const window = page.viewportSize()!
  const frame = (await canvas(page).boundingBox())!
  expect(frame.width).toBeCloseTo(window.width, 0)
  expect(frame.height).toBeCloseTo(window.height, 0)
  await expect.poll(() => clear(page)).toBe(true)
  // A wide window has room for Layers open beside the picture.
  if (!hasTouch) await expect(page.locator("#chain-layers")).toBeVisible()

  await page.reload()
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await expect(canvas(page)).toHaveAttribute("data-full", "true")

  await page.keyboard.press("Escape")
  await expect(canvas(page)).toHaveAttribute("data-full", "false")
  await expect(page).not.toHaveURL(/full=/)
  await problems.expect()
})

test("on the Feed the first chains that placed its items are on, and a card opens its item", async ({page, hasTouch}) => {
  const problems = watch(page)
  await page.goto("/feed")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await press(page.locator("#feed-switch label", {hasText: "Canvas"}), hasTouch)
  await expect(page).toHaveURL(/\/feed\?view=canvas$/)
  const feed = page.locator("#feed-canvas")
  await expect(feed).toHaveAttribute("data-ready", "true")

  // The chain that placed the most comes first in Layers, on, its lane drawn.
  await press(feed.locator("[data-canvas-panel-toggle]"), hasTouch)
  const top = page.locator("#feed-layers button.canvas-layer").first()
  const name = (await top.locator(".canvas-layer__name").textContent())!
  await expect(top).toHaveAttribute("aria-pressed", "true")
  const lane = feed.locator(".canvas__lane").filter({has: page.getByText(name.trim(), {exact: true})})
  await expect(lane).toBeVisible()
  await press(top, hasTouch)
  await expect(top).toHaveAttribute("aria-pressed", "false")
  await expect(page).toHaveURL(/\/feed\?view=canvas&layers=/)
  await expect(lane).toHaveCount(0)
  await press(top, hasTouch)
  await expect(lane).toBeVisible()
  await press(feed.locator("[data-canvas-panel-close]"), hasTouch)

  await page.locator("#feed-canvas-stage").scrollIntoViewIfNeeded()
  const card = feed.locator("a.canvas-card__link").first()
  await press(card, hasTouch)
  await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
  await problems.expect()
})
