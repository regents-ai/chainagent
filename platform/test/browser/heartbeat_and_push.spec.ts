import type {Locator, Page} from "@playwright/test"
import {copiesShown, recordCopies} from "./support/copies"
import {signedIn, watch} from "./support/person"
import {expect, test} from "./support/test"

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

async function assertZeroOverflow(page: Page) {
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
  )
  expect(overflow).toBeLessThanOrEqual(0)
}

test.describe("Homepage live signal hook, Supertake-style SMS push capture, and 30m Heartbeat modal", () => {
  test.use({permissions: ["clipboard-read", "clipboard-write"]})

  test("signed-out visitor sees live tape, completes SMS push signup + double opt-in + unsubscribe, and copies 30m Heartbeat setup", async ({
    page,
    hasTouch,
  }) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)
    await recordCopies(page)

    await page.goto("/")
    await opened(page)

    // 1. Live Signal Tape & Push Capture hook section
    const hook = page.locator("#home-hook")
    await expect(hook).toBeVisible()
    await expect(hook).toContainText("Live signal tape")
    await expect(hook).toContainText("BTC")
    await expect(hook).toContainText("HYPE")
    await assertZeroOverflow(page)

    // 2. Heartbeat (30 to 120 min) modal in Agent-native hero card
    await press(page.locator("#home-agent-heartbeat"))
    const hbDialog = page.getByRole("dialog", {name: "Agent Heartbeat (30 to 120 min)"})
    await expect(hbDialog).toBeVisible()
    await expect(hbDialog.getByRole("link", {name: /Heartbeat automation skill/})).toHaveAttribute(
      "href",
      "/.well-known/agent-skills/chainagent-heartbeat/SKILL.md",
    )
    await press(hbDialog.locator("#home-agent-heartbeat-dialog-prompt-copy"))
    await expect
      .poll(() => copiesShown(hbDialog.locator("#home-agent-heartbeat-dialog-prompt-copy")))
      .toEqual([{answer: "copied", shown: "Copied", said: "Copied"}])
    const copiedPrompt = await page.evaluate(() => navigator.clipboard.readText())
    expect(copiedPrompt).toContain("stream_heartbeat_checkin")
    await press(hbDialog.locator("[data-agent-tools-close]"))
    await expect(hbDialog).toBeHidden()

    // 3. Supertake-style SMS signup -> instant live preview -> 6-digit confirm -> 1-click unsubscribe
    await page.locator("#home-push-destination").fill("415-555-0199")
    await press(page.locator("#home-push-submit"))

    await expect(page.locator("#home-push-result")).toBeVisible({timeout: 10000})
    await expect(page.locator("#home-push-result")).toContainText("+1 ••• ••• 0199")
    await expect(page.locator("#home-push-preview")).toContainText("Chainagent:")
    await expect(page.locator("#home-push-preview")).toContainText("Reply STOP")

    const codeText = await page.locator("#home-push-verify code").textContent()
    expect(codeText).toMatch(/^\d{6}$/)

    await page.locator("#home-push-verify-code").fill(codeText!)
    await press(page.locator("#home-push-verify-submit"))
    await expect(page.locator("#home-push-result")).toContainText("Active", {timeout: 10000})
    await assertZeroOverflow(page)

    // Follow 1-click unsubscribe link
    const unsubHref = await page
      .locator("#home-push-result a")
      .filter({hasText: "Unsubscribe"})
      .getAttribute("href")
    expect(unsubHref).toMatch(/^\/push\/unsubscribe\//)
    await page.goto(unsubHref!)
    await expect(page.locator("h1")).toContainText("Unsubscribed from Chainagent pushes")

    await problems.expect()
  })
})

test.describe("Signed-in Push Channels management and Agent Heartbeats panel", () => {
  test.use(signedIn)

  test("manages SSRF-checked Push Channels & Outbox on /account/wallets and shows Agent Heartbeats on /account/agents", async ({
    page,
    hasTouch,
  }) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)

    await page.goto("/account/wallets")
    await opened(page)

    const panel = page.locator("#account-push-channels")
    await expect(panel).toBeVisible()

    // Switch channel to Agent Webhook and reject loopback SSRF
    const form = page.locator("#account-watchlist-alerts-push-form")
    await form.locator('select[name="channel"]').selectOption("webhook")
    await form.locator('input[name="destination"]').fill("https://127.0.0.1/blocked")
    await press(page.locator("#account-watchlist-alerts-push-submit"))
    await expect(page.locator("#account-watchlist-alerts-error")).toContainText("public https://", {
      timeout: 10000,
    })

    // Save valid public HTTPS webhook push channel
    await form.locator('input[name="destination"]').fill("https://hooks.example.com/agent-push")
    await form.locator('input[name="topics"]').fill("BTC, HYPE")
    await press(page.locator("#account-watchlist-alerts-push-submit"))

    await expect(page.locator("#account-watchlist-alerts-push-list")).toContainText(
      "https://hooks.example.com/…",
      {timeout: 10000},
    )
    await expect(page.locator("#account-watchlist-alerts-push-outbox")).toContainText("Chainagent:", {
      timeout: 10000,
    })

    // Test push, pause, and remove
    const row = page
      .locator("#account-watchlist-alerts-push-list .alert-rule")
      .filter({hasText: "https://hooks.example.com/…"})
      .first()
    await press(row.getByRole("button", {name: "Test push"}))
    await expect(page.locator("#account-watchlist-alerts-notice")).toContainText("Dispatched live test push", {
      timeout: 10000,
    })

    await press(row.getByRole("button", {name: "Pause"}))
    await expect(row).toContainText("Status: paused", {timeout: 10000})

    await press(row.getByRole("button", {name: "Delete"}))
    await expect(row).toHaveCount(0)
    await assertZeroOverflow(page)

    // Verify Agent Heartbeats panel on /account/agents
    await page.goto("/account/agents")
    await opened(page)
    await expect(page.locator("#account-agents-heartbeats")).toBeVisible()
    await expect(page.locator("#account-agents-heartbeats")).toContainText(
      "Agent Heartbeats (30 to 120 min)",
    )
    await expect(page.locator("#account-agents-heartbeat-copy")).toBeVisible()
    await assertZeroOverflow(page)

    await problems.expect()
  })
})
