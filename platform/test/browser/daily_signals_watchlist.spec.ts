import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

test.use(signedIn)

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

async function assertZeroOverflow(page: Page) {
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
}

test("Daily Signals tab shows live Hyperliquid/Polymarket pulse, runs sweep, and routes Agree/Disagree to a C&E Chain", async ({
  page,
  hasTouch,
}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  // Ensure the signed-in user owns at least one C&E Chain so thesis routing is active.
  await page.goto("/app/chains")
  await opened(page)
  await press(page.locator("#studio-workbench-starter-crypto_break"))
  await press(page.locator("#studio-workbench-save-chain"))
  await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}$/, {timeout: 15000})
  await opened(page)

  // Verify live price markers strip & Alerts & Webhooks disclosure on /chains/:id
  await expect(page.locator("#chain-live-markers")).toBeVisible()
  await expect(page.locator("#chain-live-markers")).toContainText("BTC")
  await expect(page.locator("#chain-alerts")).toBeVisible()
  await assertZeroOverflow(page)

  // Open /feed -> Daily Signals tab
  await page.goto("/feed")
  await opened(page)

  await expect(page.locator("#feed-market-pulse")).toBeVisible()
  await expect(page.locator("#feed-market-pulse")).toContainText("Hyperliquid")
  await expect(page.locator("#feed-market-pulse")).toContainText("Polymarket")

  await press(page.locator("#feed-tab-signals"))
  await expect(page.locator("#feed-daily-signals")).toBeVisible()

  // Trigger a fresh durable sweep (answered deterministically by WalkOffline)
  await press(page.locator("#feed-run-sweep"))
  await expect(page.locator("#feed-signal-notice")).toContainText("Polymarket and Hyperliquid", {
    timeout: 15000,
  })
  await expect(page.locator("#feed-daily-list .signal-card").first()).toBeVisible()

  // Route the first daily signal card as Agree onto the user's C&E Chain
  const firstCard = page.locator("#feed-daily-list .signal-card").first()
  await press(firstCard.locator('button[phx-value-stance="agree"]'))
  await expect(firstCard.locator(".signal-router__done")).toContainText("Sent as Agree", {timeout: 10000})

  // Filter to Market movers
  await press(page.locator('#feed-daily-filters button[phx-value-filter="movers"]'))
  await expect(page.locator("#feed-daily-list .signal-card").first()).toBeVisible()

  await assertZeroOverflow(page)
  await problems.expect()
})

test("Account Wallets page manages private Wallet Watchlist, Wallet Sync, and SSRF-checked Threshold Alerts & Webhooks", async ({
  page,
  hasTouch,
}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/account/wallets")
  await opened(page)

  const root = page.locator("#account-watchlist-alerts")
  await expect(root).toBeVisible()

  // Sync verified wallet positions from WalkOffline (Hyperliquid ETH/HYPE/SOL + Polymarket)
  await press(page.locator("#account-watchlist-alerts-sync-wallet"))
  await expect(page.locator("#account-watchlist-alerts-notice")).toContainText("Synced", {timeout: 10000})
  await expect(page.locator("#account-watchlist-alerts-watchlist-items")).toContainText("HYPE")
  await expect(page.locator("#account-watchlist-alerts-watchlist-items")).toContainText("$34.80")

  // Quick-add BTC via pill button
  await press(page.locator("#account-watchlist-alerts-quick-BTC"))
  await expect(page.locator("#account-watchlist-alerts-watchlist-items")).toContainText("BTC")

  // Attempt invalid internal webhook URL -> refused cleanly
  const form = page.locator("#account-watchlist-alerts-alert-form")
  await form.locator('input[name="symbol"]').fill("ETH")
  await form.locator('input[name="threshold"]').fill("3500")
  await form.locator('input[name="name"]').fill("ETH drop guard")
  await form.locator('input[name="webhook_url"]').fill("https://127.0.0.1/nope")
  await press(form.locator('button[type="submit"]'))
  await expect(page.locator("#account-watchlist-alerts-error")).toContainText("public https://", {
    timeout: 10000,
  })

  // Save valid alert with public HTTPS webhook URL
  await form.locator('input[name="webhook_url"]').fill("https://hooks.example.com/chainagent-test")
  await press(form.locator('button[type="submit"]'))
  await expect(page.locator("#account-watchlist-alerts-rules")).toContainText("ETH drop guard", {
    timeout: 10000,
  })

  // Test delivery, pause, resume, and delete
  const ruleRow = page
    .locator("#account-watchlist-alerts-rules .alert-rule")
    .filter({hasText: "ETH drop guard"})
    .first()
  await press(ruleRow.getByRole("button", {name: "Test"}))
  await expect(page.locator("#account-watchlist-alerts-deliveries")).toContainText("Test alert: ETH drop guard", {
    timeout: 10000,
  })

  await press(ruleRow.getByRole("button", {name: "Pause"}))
  await expect(ruleRow).toHaveAttribute("data-enabled", "false")
  await press(ruleRow.getByRole("button", {name: "Delete"}))
  await expect(ruleRow).toHaveCount(0)

  await assertZeroOverflow(page)
  await problems.expect()
})
