import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// The homepage plain-English Take workbench (#home-workbench):
// - loads Sean's cryptography breaking Take by default with blockchain tokens down and security tokens up
// - lets visitors switch example Takes, type any arbitrary plain-English situation, toggle steps on/off,
//   and inspect the affected predictions, onchain tokens, and watching data feeds
// - fits cleanly with zero horizontal overflow at desktop, 390px, and 320px viewports.

async function open(page: Page) {
  await page.goto("/")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
}

async function press(page: Page, target: Locator, hasTouch: boolean) {
  await (hasTouch ? target.tap() : target.click())
  await expect(page.locator(".phx-click-loading")).toHaveCount(0)
}

test("plain-English Take workbench scaffolds custom Takes, switches starters, and toggles steps", async ({page, hasTouch}) => {
  const problems = watch(page)
  await open(page)

  // Default Cryptography Scare example is already created (no redundant Create and view button)
  await expect(page.locator("#home-workbench-submit")).toHaveCount(0)
  await expect(page.locator("#home-workbench-sign-in")).toBeEnabled()
  await expect(page.locator("#home-workbench-steps li")).toHaveCount(4)
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("BTC")
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("ETH")
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("PLTR")
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("MSFTc")
  await expect(page.locator("#home-workbench-predictions li").first()).toBeVisible()
  await expect(page.locator("#home-workbench-feeds li").first()).toBeVisible()

  // Toggle a causal step off and back on
  const step3 = page.locator("#home-workbench-step-s3")
  await expect(step3).toHaveAttribute("aria-pressed", "true")
  await press(page, step3, hasTouch)
  await expect(step3).toHaveAttribute("aria-pressed", "false")
  await expect(page.locator("#home-workbench-result .take-result__meta")).toContainText("3 of 4 steps active")
  await press(page, step3, hasTouch)
  await expect(step3).toHaveAttribute("aria-pressed", "true")

  // Switch example Takes via starter pills
  await press(page, page.locator("#home-workbench-starter-rate_cut"), hasTouch)
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("BTC")
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("SGOV")

  await press(page, page.locator("#home-workbench-starter-ai_chips"), hasTouch)
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("NVDAc")
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("INTC")

  // Write a completely custom plain-English Take: Create and view appears and Save waits until built
  await page.locator("#home-workbench-input").fill(
    "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise.",
  )
  const submit = page.locator("#home-workbench-submit")
  await expect(submit).toBeVisible()
  await expect(submit).toContainText("Create and view")
  await expect(page.locator("#home-workbench-sign-in")).toBeDisabled()
  await press(page, submit, hasTouch)
  await expect(submit).toHaveCount(0)
  await expect(page.locator("#home-workbench-sign-in")).toBeEnabled()
  await expect(page.locator("#home-workbench-tokens-down")).toContainText("AMZNc")
  await expect(page.locator("#home-workbench-tokens-up")).toContainText("PLTR")

  // JIT agent disclosure stays closed until opened, then shows takes_scaffold commands
  const agentDetails = page.locator("#home-workbench-agent-jit")
  await expect(agentDetails).not.toHaveAttribute("open", "")
  await press(page, agentDetails.locator("summary"), hasTouch)
  await expect(agentDetails).toHaveAttribute("open", "")
  await expect(agentDetails).toContainText("takes_scaffold")

  await problems.expect()
})

for (const width of [390, 320]) {
  test(`the Take workbench stays inside the screen with zero overflow at ${width}px`, async ({page, hasTouch}) => {
    await page.setViewportSize({width, height: 780})
    const problems = watch(page)
    await open(page)

    await expect(page.locator("#home-workbench-input")).toBeVisible()
    await expect(page.locator("#home-workbench-steps li").first()).toBeVisible()
    await press(page, page.locator("#home-workbench-starter-rate_cut"), hasTouch)
    await expect(page.locator("#home-workbench-tokens-up")).toContainText("BTC")

    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    )
    expect(overflow).toBe(0)
    await problems.expect()
  })
}

test.describe("without JavaScript", () => {
  test.use({javaScriptEnabled: false})

  test("the scaffolded Take workbench renders whole without scripts", async ({page}) => {
    await page.goto("/")
    await expect(page.locator("#home-workbench-input")).toBeVisible()
    await expect(page.locator("#home-workbench-steps li")).toHaveCount(4)
    await expect(page.locator("#home-workbench-tokens-down")).toContainText("BTC")
    await expect(page.locator("#home-workbench-tokens-up")).toContainText("PLTR")
    expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBe(0)
  })
})
