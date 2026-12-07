import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

test.use({permissions: ["clipboard-read", "clipboard-write"]})

test("a visitor scaffolds a Take in C&E Chain Studio, copies the agent call, and keeps it across sign-in", async ({page, browser}) => {
  const problems = watch(page)
  await page.goto("/app/chains")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

  const workbench = page.locator("#studio-workbench")
  await expect(workbench.locator("#studio-workbench-submit")).toHaveCount(0)
  await expect(workbench.locator("#studio-workbench-steps li")).toHaveCount(4)
  await expect(workbench.locator("#studio-workbench-canvas")).toHaveAttribute("data-ready", "true")
  await expect(workbench.locator("#studio-workbench-tokens-down")).toContainText("BTC")
  await expect(workbench.locator("#studio-workbench-tokens-up")).toContainText("PLTR")
  await expect(workbench.locator("#studio-workbench-sign-in")).toHaveText("Sign in to save")
  await expect(workbench.locator("#studio-workbench-sign-in")).toBeEnabled()

  // Switch starters
  await workbench.locator("#studio-workbench-starter-rate_cut").click()
  await expect(workbench.locator("#studio-workbench-submit")).toHaveCount(0)
  await expect(workbench.locator("#studio-workbench-tokens-up")).toContainText("BTC")
  await expect(workbench.locator("#studio-workbench-tokens-down")).toContainText("SGOV")

  // Write a custom Take in plain English
  const customTake = "A major cloud outage hurts Amazon fulfillment while Palantir defense contracts rise."
  await workbench.locator("#studio-workbench-input").fill(customTake)
  const submit = workbench.locator("#studio-workbench-submit")
  await expect(submit).toBeVisible()
  await expect(submit).toContainText("Create and view")
  await expect(workbench.locator("#studio-workbench-sign-in")).toBeDisabled()
  await submit.click()
  await expect(submit).toHaveCount(0)
  await expect(workbench.locator("#studio-workbench-sign-in")).toBeEnabled()
  await expect(workbench.locator("#studio-workbench-tokens-down")).toContainText("AMZNc")
  await expect(workbench.locator("#studio-workbench-tokens-up")).toContainText("PLTR")

  // Toggle a causal step off
  const step1 = workbench.locator("#studio-workbench-step-s1")
  await step1.click()
  await expect(step1).toHaveAttribute("aria-pressed", "false")

  // Open JIT agent disclosure and copy the MCP tool call
  const agentDetails = workbench.locator("#studio-workbench-agent-jit")
  await agentDetails.locator("summary").click()
  const copyMcp = agentDetails.locator("#studio-workbench-copy-mcp")
  await copyMcp.click()
  const copied = await page.evaluate(() => navigator.clipboard.readText())
  expect(JSON.parse(copied).params).toEqual({
    name: "takes_scaffold",
    arguments: {input: {take: customTake}},
  })

  // Sign-in handoff restores the visitor's custom Take in Studio
  await workbench.locator("#studio-workbench-sign-in").click()
  const owner = await browser.newContext(signedIn)
  await page.context().addCookies(await owner.cookies())
  await owner.close()
  await page.reload()
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await expect(page.locator("#studio-workbench-input")).toHaveValue(customTake)
  await expect(page.locator("#studio-workbench-save-chain")).toBeVisible()
  await expect(page.locator("#studio-workbench-save-chain")).toBeEnabled()
  await expect(page.locator("#studio-workbench-save-take")).toHaveCount(0)
  await expect(page.locator("#chain-manual-entry")).toBeVisible()

  // Clearing the prompt disables Save C&E Chain until a real chain is created
  await page.locator("#studio-workbench-input").fill("")
  await expect(page.locator("#studio-workbench-submit")).toBeDisabled()
  await expect(page.locator("#studio-workbench-save-chain")).toBeDisabled()

  // Picking a demo chain and saving opens the full visual Chain page (not an empty Lookup view)
  await page.locator("#studio-workbench-starter-ai_chips").click()
  await expect(page.locator("#studio-workbench-save-chain")).toBeEnabled()
  await page.locator("#studio-workbench-save-chain").click()
  await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}$/)
  await expect(page.locator("#chain-canvas")).toHaveAttribute("data-ready", "true")
  await expect(page.locator("#chain-telemetry")).toBeVisible()
  await expect(page.locator("#chain-impact")).toBeVisible()
  await expect(page.locator("#chain-edit")).toBeVisible()

  await problems.expect()
})
