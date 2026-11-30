import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

test.use({permissions: ["clipboard-read", "clipboard-write"]})

test("a visitor edits a chain, chooses evidence and exports the private draft", async ({page, browser}) => {
  const problems = watch(page)
  await page.goto("/app/chains")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const studio = page.locator("#chain-new")
  const preview = studio.locator("#chain-draft-preview")
  const copy = preview.locator("#draft-copy-cli")

  await expect(page.locator(".chain-workflow li")).toHaveCount(3)
  await expect(page.getByRole("link", {name: "Input Lake", exact: true}).last()).toHaveAttribute("href", "/lake")
  await expect(preview.locator("a[href='/explore']")).toContainText("Public chains")
  await expect(preview.locator("a[href='/board']")).toBeVisible()
  await expect(preview.locator("a[href='/buzz']")).toBeVisible()
  await expect(preview.locator("[data-account-target='sign-in']")).toHaveText("Sign in to save & publish")

  await studio.getByRole("button", {name: "Rate Cut Liquidity"}).click()
  await expect(studio.getByLabel("Mode", {exact: true})).toHaveValue("prediction")
  await expect(preview.locator(".chain-tile__title")).toHaveText("Rate Cut Liquidity")

  await studio.getByRole("button", {name: "Blank Thesis"}).click()
  await expect(copy).toBeDisabled()
  await expect(studio.locator(".chain-studio__nodes button")).toHaveCount(0)

  await studio.getByRole("button", {name: "ETH L2 & ETF Catalyst"}).click()
  await expect(studio.locator(".chain-studio__nodes button")).toHaveCount(3)
  const title = "A reader's revision"
  const claim = 'The "signal" precedes the change.'
  await studio.getByLabel("Title", {exact: true}).fill(title)
  await studio.getByLabel("Claim", {exact: true}).fill(claim)
  await studio.getByLabel("Mode", {exact: true}).selectOption("reporting")
  await expect(preview.locator(".chain-tile__claim")).toHaveText(claim)
  await expect(preview.locator(".chain-tile__title")).toHaveText(title)

  const signal = studio.getByRole("button", {name: /Track rollup settlement fees/})
  await signal.click()
  await expect(signal).toHaveAttribute("aria-pressed", "false")
  await studio.getByLabel("Evidence kind").selectOption("Prior")
  await studio.getByLabel("New evidence note").fill("Check the previous cycle")
  await studio.getByRole("button", {name: "Add", exact: true}).click()
  await expect(preview.locator("summary")).toContainText("3 included")
  await preview.locator("summary").click()
  await expect(preview.locator(".draft-preview__outline p")).toContainText("Prior · Check the previous cycle")
  await expect(preview.locator(".draft-preview__outline p")).not.toContainText("Track rollup settlement fees")

  const command = await copy.getAttribute("data-copy-text")
  await copy.click()
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(command)
  const [invocation, body, delimiter] = command!.split("\n")
  expect(invocation).toBe("regents chainagent chains create <<'CHAIN'")
  expect(delimiter).toBe("CHAIN")
  const payload = JSON.parse(body)
  expect(payload).toMatchObject({title, claim, mode: "reporting"})
  expect(payload.description).toContain("Prior · Check the previous cycle")
  expect(payload.operation_id).toMatch(/^[\da-f-]{36}$/)
  // A successful sign-in reloads this tab. The test person's prepared cookie
  // supplies that transition without calling the identity provider.
  await preview.locator("#draft-sign-in").click()
  const owner = await browser.newContext(signedIn)
  await page.context().addCookies(await owner.cookies())
  await owner.close()
  await page.reload()
  await expect(page.locator("#chain-new-title-field")).toHaveValue(title)
  await expect(page.locator("#chain-new-claim")).toHaveValue(claim)
  await expect(page.locator("#chain-new-mode")).toHaveValue("reporting")
  await expect(page.locator("#chain-new-outline")).toHaveValue(payload.description)
  await problems.expect()
})
