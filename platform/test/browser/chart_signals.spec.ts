import {mkdirSync} from "node:fs"
import {join} from "node:path"
import {expect, test} from "./support/test"
import {ready, signedIn, watch} from "./support/person"

const shotsDir = process.env.DESK_SHOTS_DIR

async function snap(page: import("@playwright/test").Page, name: string) {
  if (!shotsDir) return
  mkdirSync(shotsDir, {recursive: true})
  await page.screenshot({path: join(shotsDir, `${name}.png`), fullPage: false})
}

test("Strategy Desk switches Strategy to Data grid, drags candlestick ranges, and explains moves", async ({
  page,
}) => {
  const problems = watch(page)
  await page.setViewportSize({width: 1440, height: 900})
  await page.emulateMedia({colorScheme: "dark"})
  await page.goto("/desk")
  await ready(page)

  // Strategy mode renders left rail + causal flow graph.
  await expect(page.locator("#desk-title")).toContainText("ECB hike odds")
  await expect(page.locator("#desk-strategy-view")).toBeVisible()
  await snap(page, "01_dark_strategy")

  // Fire paper trigger -> opens live 4-leg position in Position card and updates flow.
  await page.locator("#desk-flow-fire-trigger").click()
  await expect(page.locator("#desk-position-card .desk-pos-live")).toBeVisible()
  await page.locator("#desk-pos-favor").click()
  await expect(page.locator("#desk-position-card")).toContainText("+$")
  await snap(page, "01b_dark_strategy_triggered")

  // Close paper position and confirm realized PnL ledger persists.
  await page.locator("#desk-pos-close").click()
  await expect(page.locator("#desk-position-card")).toContainText("Realized (1):")

  // Switch to Data mode via floating bottom pill.
  await page.locator("#desk-mode-data").click()
  await expect(page.locator("#desk-data-grid")).toBeVisible()
  await expect(page.locator('[data-asset="BTC"]')).toBeVisible()
  await snap(page, "02_dark_data_grid")

  // Click BTC mini-chart card -> opens full interactive candlestick view.
  await page.locator('[data-asset="BTC"]').click()
  await expect(page.locator("#desk-asset-detail")).toBeVisible()
  const canvas = page.locator(".desk-chart-canvas")
  await expect(canvas).toBeVisible()

  // Toggle Select range and drag horizontally across the chart canvas.
  await page.locator("#desk-range-toggle").click()
  await expect(page.locator("#desk-range-toggle")).toContainText("Drag on chart")
  const box = await canvas.boundingBox()
  expect(box).not.toBeNull()
  if (box) {
    const y = box.y + box.height * 0.5
    await page.mouse.move(box.x + box.width * 0.25, y)
    await page.mouse.down()
    await page.mouse.move(box.x + box.width * 0.48, y, {steps: 8})
    await page.mouse.up()
  }

  // Signal Attribution popover opens with What likely moved it + stepper controls.
  const popover = page.locator("#desk-attribution")
  await expect(popover).toBeVisible()
  await expect(popover).toContainText("What likely moved it")
  await snap(page, "03_dark_btc_range_popover")

  // Step forward to next notable move and close.
  await popover.getByRole("button", {name: "Next notable move"}).click()
  await expect(popover).toBeVisible()
  await popover.getByRole("button", {name: "Close attribution"}).click()
  await expect(popover).toBeHidden()

  // Single candle click opens single-day attribution.
  if (box) {
    await page.mouse.click(box.x + box.width * 0.84, box.y + box.height * 0.5)
  }
  await expect(popover).toBeVisible()
  await snap(page, "04_dark_btc_single_candle")

  // Light mode parity check.
  await page.emulateMedia({colorScheme: "light"})
  await page.evaluate(() => {
    document.documentElement.dataset.theme = "light"
  })
  await page.waitForTimeout(150)
  await snap(page, "05_light_btc_chart")

  // Switch timeframe to 1W and verify zero horizontal overflow.
  await page.locator(".desk-tf-btn", {hasText: "1W"}).click()
  await expect(page.locator("#desk-chart-canvas-BTC-1W")).toBeVisible()

  const desktopOverflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(desktopOverflow).toBe(0)

  // Mobile viewport check (390px) for zero horizontal overflow.
  await page.setViewportSize({width: 390, height: 844})
  await page.emulateMedia({colorScheme: "dark"})
  await page.evaluate(() => {
    document.documentElement.dataset.theme = "dark"
  })
  await page.waitForTimeout(150)
  await snap(page, "06_mobile_btc_chart")
  const mobileOverflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(mobileOverflow).toBe(0)

  await problems.expect()
})

test.describe("signed-in chart slice to C&E Chain", () => {
  test.use(signedIn)

  test("clips a dragged BTC candlestick slice onto a C&E Chain and deep-links back to Desk", async ({
    page,
  }) => {
    const problems = watch(page)
    await page.setViewportSize({width: 1440, height: 900})
    await page.emulateMedia({colorScheme: "dark"})

    // Ensure the signed-in user has a C&E Chain via /app/chains.
    await page.goto("/app/chains")
    await ready(page)
    await page.getByRole("button", {name: /Save C&E Chain/i}).click()
    await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}/)

    // Open /desk in Data mode on BTC, drag a range, and clip the slice onto the chain.
    await page.goto("/desk?mode=data&asset=BTC&tf=1D")
    await ready(page)
    await page.locator("#desk-range-toggle").click()
    const canvas = page.locator(".desk-chart-canvas")
    const box = await canvas.boundingBox()
    expect(box).not.toBeNull()
    if (box) {
      const y = box.y + box.height * 0.5
      await page.mouse.move(box.x + box.width * 0.25, y)
      await page.mouse.down()
      await page.mouse.move(box.x + box.width * 0.48, y, {steps: 8})
      await page.mouse.up()
    }

    await expect(page.locator("#desk-clip-slice-form")).toBeVisible()
    await snap(page, "07_dark_desk_clip_footer")
    await page.locator("#desk-clip-submit").click()
    await expect(page.locator("#desk-slice-clipped")).toBeVisible()

    // Navigate to the chain and verify the embedded candlestick slice card renders.
    await page.locator("#desk-slice-clipped a").click()
    await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}/)
    const sliceCard = page.locator('[data-chart-slice="BTC"]').first()
    await sliceCard.scrollIntoViewIfNeeded()
    await expect(sliceCard).toBeVisible()
    await snap(page, "08_dark_chain_chart_slice")

    // Clicking "Inspect slice on Desk" deep-links straight back with the range open.
    await sliceCard.getByRole("link", {name: /Inspect slice on Desk/i}).click()
    await expect(page).toHaveURL(/\/desk\?.*asset=BTC/)
    await expect(page.locator("#desk-attribution")).toBeVisible()

    await problems.expect()
  })
})
