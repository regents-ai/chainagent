import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// The homepage demo (HomeLive's "#home-demo"): a visitor says which side each incoming
// item takes, switches nodes off and on, weighs events, opens each chain and resets,
// and the Chain picture follows. No choice changes the demo's height or the page's.
// The model behind it is checked in home_workbench_test.exs and the page's events in
// home_live_test.exs; these checks see it at desktop and phone width.
const chain = (page: Page) => page.locator("#home-demo-chain")

// The thesis' conviction, which sets the level the picture's thesis fills to.
const level = async (page: Page) => Number((await chain(page).getAttribute("style"))!.match(/--level: (\d+)/)![1])

async function open(page: Page) {
  await page.goto("/")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
}

// A press, then the page's answer: LiveView marks a pressed control until the server replies.
async function press(page: Page, target: Locator, hasTouch: boolean) {
  await (hasTouch ? target.tap() : target.click())
  await expect(page.locator(".phx-click-loading")).toHaveCount(0)
}

const view = (page: Page, value: "simple" | "detailed") => page.locator(`#home-view input[value="${value}"]`)

for (const width of [0, 320]) {
  test(`no choice changes the demo's height${width ? ` at ${width}px` : ""}`, async ({page, hasTouch}) => {
    test.setTimeout(60_000)
    if (width) await page.setViewportSize({width, height: 640})
    const problems = watch(page)
    await open(page)
    const demo = page.locator("#home-demo")
    // The demo's own height, not the page's: the public chains listed further down
    // change whenever anyone publishes one.
    const measure = () =>
      demo.evaluate(element => ({
        demo: Math.round(element.getBoundingClientRect().height),
        picture: Math.round(document.querySelector("#home-demo-chain")!.getBoundingClientRect().height),
        sideways: document.documentElement.scrollWidth - document.documentElement.clientWidth,
      }))
    const start = await measure()
    expect(start.sideways).toBe(0)

    // Agent Takes plays each item's saved call (core: supports, skip, supports, then
    // disputes; macro: skip first; drag: disputes first), and the call shows until the
    // next change: under the button, or beside Deal again once the queue is empty.
    const agent = page.locator("#home-agent-take")
    const call = (side: string) => page.locator(`#home-agent-take .home-incoming__last [data-side="${side}"]`)
    const steps: [string, Locator, Locator?][] = [
      ["detailed", view(page, "detailed")],
      ["agent supports", agent, call("supports")],
      ["agent skip", agent, call("skip")],
      ["disputes", page.locator("#home-take-disputes")],
      ["agent last item", agent, page.locator('#home-agent-last [data-side="disputes"]')],
      ["switch", page.locator("#home-demo-chain-switch-eth-n1")],
      ["remove", page.locator("#home-demo-chain-remove-core-in-1")],
      ["simple", view(page, "simple")],
      ["cube", page.locator("#home-demo-chain-node-eth-n2")],
      ["macro", page.locator("#home-demo-tab-macro")],
      ["macro skip", page.locator("#home-take-skip")],
      ["macro supports", page.locator("#home-take-supports")],
      ["macro agent skip", agent, call("skip")],
      ["core", page.locator("#home-demo-tab-core")],
      ["drag cube", page.locator("#home-demo-chain-node-drag")],
      ["drag agent disputes", agent, call("disputes")],
      ["reset", page.locator("#home-reset")],
    ]
    for (const [name, target, shows] of steps) {
      await press(page, target, hasTouch)
      if (shows) await expect(shows, `after ${name}`).toBeVisible()
      expect(await measure(), `after ${name}`).toEqual(start)
    }
    await expect(page.locator("#home-incoming-core-in-1")).toBeVisible()
    await problems.expect()
  })
}

test("each incoming item joins the chain on its side, and an empty queue deals again", async ({page, hasTouch}) => {
  await open(page)
  const seed = await level(page)

  await press(page, page.locator("#home-take-skip"), hasTouch)
  await expect(page.locator("#home-incoming-core-in-2")).toBeVisible()
  await expect(chain(page).locator('[data-node="core-in-1"]')).toHaveCount(0)
  expect(await level(page)).toBe(seed)

  await press(page, page.locator("#home-take-supports"), hasTouch)
  await expect(page.locator("#home-demo-chain-lane-core-in-2")).toHaveAttribute("data-side", "supports")
  await expect(page.locator("#home-demo-chain-lane-core-in-2")).toHaveAttribute("data-latest", "true")
  await press(page, page.locator("#home-take-disputes"), hasTouch)
  await expect(page.locator("#home-demo-chain-lane-core-in-3")).toHaveAttribute("data-side", "disputes")
  expect(await level(page)).toBeLessThan(seed)

  await press(page, page.locator("#home-take-supports"), hasTouch)
  await expect(page.locator("#home-incoming-empty")).toBeVisible()
  await expect(page.locator("#home-take-supports")).toHaveCount(0)
  await press(page, page.locator("#home-deal"), hasTouch)
  await expect(page.locator("#home-incoming-core-in-1")).toBeVisible()
  await expect(chain(page).locator('[data-node^="core-in-"]')).toHaveCount(0)
  expect(await level(page)).toBe(seed)
})

test("the chain tabs follow the arrow keys, Home and End", async ({page}) => {
  await open(page)
  const tab = (id: string) => page.locator(`#home-demo-tab-${id}`)
  await tab("core").focus()

  for (const [key, id] of [["ArrowRight", "macro"], ["End", "drag"], ["ArrowRight", "core"], ["ArrowLeft", "drag"], ["Home", "core"]]) {
    await page.keyboard.press(key!)
    await expect(tab(id!)).toBeFocused()
    await expect(tab(id!)).toHaveAttribute("aria-selected", "true")
    await expect(page.locator(`#home-incoming-${id}-in-1`)).toBeVisible()
  }
})

test("in the detailed view an event is weighed, a node switched off and a taken item removed", async ({page, hasTouch}) => {
  await open(page)
  const seed = await level(page)
  await press(page, view(page, "detailed"), hasTouch)
  await expect(chain(page)).toHaveAttribute("data-view", "detailed")

  // Weighed above the middle, a supporting event raises the conviction.
  const slider = page.locator("#home-demo-chain-importance-eth-n4")
  await slider.focus()
  await page.keyboard.press("ArrowRight")
  await page.keyboard.press("ArrowRight")
  await expect(slider).toHaveValue("5")
  await expect.poll(() => level(page)).toBeGreaterThan(seed)
  const weighed = await level(page)

  const prior = page.locator("#home-demo-chain-switch-alpha-n5")
  await press(page, prior, hasTouch)
  await expect(prior).toHaveAttribute("aria-pressed", "false")
  expect(await level(page)).not.toBe(weighed)
  await press(page, prior, hasTouch)
  await expect(prior).toHaveAttribute("aria-pressed", "true")
  expect(await level(page)).toBe(weighed)

  await expect(page.locator("#home-demo-chain-remove-eth-n4")).toHaveCount(0)
  await press(page, page.locator("#home-take-supports"), hasTouch)
  await press(page, page.locator("#home-demo-chain-remove-core-in-1"), hasTouch)
  await expect(page.locator("#home-demo-chain-card-core-in-1")).toHaveCount(0)
  await expect(page.locator("#home-incoming-core-in-2")).toBeVisible()
  expect(await level(page)).toBe(weighed)

  await press(page, page.locator("#home-reset"), hasTouch)
  await expect(slider).toHaveValue("3")
  expect(await level(page)).toBe(seed)
})

for (const width of [390, 320]) {
  test(`every press is a finger wide at ${width}px`, async ({page, hasTouch}) => {
    test.skip(!hasTouch, "a phone's finger")
    await page.setViewportSize({width, height: 740})
    await open(page)
    await press(page, page.locator("#home-take-supports"), hasTouch)
    // The laid-out size, without a press's brief shrink.
    const sizes = (selector: string) =>
      page.locator(selector).evaluateAll(elements =>
        (elements as HTMLElement[])
          .filter(element => element.checkVisibility())
          .map(element => Math.min(element.offsetHeight, element.offsetWidth)))
    const simple = ["#home-demo-chains [role=tab]", ".home-incoming__take", "#home-reset", "#home-view", "#home-demo-chain .chain-pic__cube"]
    const detailed = ["#home-demo-chain .chain-pic__switch", "#home-demo-chain .chain-pic__remove", "#home-demo-chain .chain-pic__range"]
    for (const [layout, selectors] of [["simple", simple], ["detailed", detailed]] as const) {
      if (layout === "detailed") await press(page, view(page, "detailed"), hasTouch)
      for (const selector of selectors) {
        const found = await sizes(selector)
        expect(found.length, selector).toBeGreaterThan(0)
        expect(Math.min(...found), selector).toBeGreaterThanOrEqual(44)
      }
    }
    expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBe(0)
  })
}

test.describe("without JavaScript", () => {
  test.use({javaScriptEnabled: false})

  test("the journey and the demo stand still and whole", async ({page}) => {
    await page.goto("/")
    const stage = page.locator("#home-journey-stage")
    await expect(stage).toHaveCSS("position", "static")
    await expect(stage.locator("#home-journey-chain [data-layer=simple]")).toBeVisible()
    await expect(page.locator("#home-incoming-core-in-1")).toBeVisible()
    await expect(chain(page).locator(".chain-pic__simple")).toBeVisible()
    expect(await chain(page).locator(".chain-pic__simple [data-node]").count()).toBeGreaterThan(0)
    expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBe(0)
  })
})

test("plain-English C&E Chain builder renders a live visual Canvas and updates on Create and view", async ({page, hasTouch}) => {
  const problems = watch(page)
  await open(page)

  const workbench = page.locator("#home-workbench")
  await workbench.scrollIntoViewIfNeeded()
  await expect(workbench.locator("#home-workbench-submit")).toHaveCount(0)
  await expect(workbench.locator("#home-workbench-canvas")).toHaveAttribute("data-ready", "true")
  await expect(workbench.locator("#home-workbench-tokens-down")).toContainText("BTC")
  await expect(workbench.locator("#home-workbench-tokens-up")).toContainText("PLTR")

  await workbench.locator("#home-workbench-input").fill(
    "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise.",
  )
  const submit = workbench.locator("#home-workbench-submit")
  await expect(submit).toBeVisible()
  await expect(submit).toContainText("Create and view")
  await expect(workbench.locator("#home-workbench-sign-in")).toBeDisabled()
  await press(page, submit, hasTouch)
  await expect(submit).toHaveCount(0)
  await expect(workbench.locator("#home-workbench-sign-in")).toBeEnabled()
  await expect(workbench.locator("#home-workbench-canvas")).toHaveAttribute("data-ready", "true")
  await expect(workbench.locator("#home-workbench-tokens-down")).toContainText("AMZNc")
  await expect(workbench.locator("#home-workbench-tokens-up")).toContainText("PLTR")
  expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBe(0)

  await problems.expect()
})
