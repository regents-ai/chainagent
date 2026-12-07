import {randomUUID} from "node:crypto"
import {expect, test} from "./support/test"
import {ready, signedIn, watch} from "./support/person"

test.use(signedIn)

test("an owner can share a paper Take while the draft stays private", async ({page, playwright, baseURL}) => {
  const title = "Walk paper thesis " + randomUUID()
  const problems = watch(page)
  await page.goto("/board")
  await ready(page)
  await page.getByLabel("Strategy type").selectOption("buy_and_hold")
  const seededTake = page.locator("#board-takes li").filter({hasText: "A weekly Ethereum allocation"})
  await expect(seededTake.locator("svg.board-sparkline[aria-hidden=true] polyline")).toHaveAttribute("points", / /)
  const composer = page.locator("#board-composer")
  await composer.locator('[name="take[title]"]').fill(title)
  await composer.locator('[name="take[description]"]').fill("Track a public claim against its dated evidence.")
  await composer.getByRole("button", {name: "Save draft"}).click()
  await expect(page).toHaveURL(/\/takes\/[0-9a-f-]{36}$/)
  const path = new URL(page.url()).pathname
  const visitor = await playwright.request.newContext({baseURL, extraHTTPHeaders: {accept: "text/markdown"}})
  try {
    expect((await visitor.get(path)).status()).toBe(404)
    const readingUrl = path + "/index.md"
    expect((await visitor.get(readingUrl, {headers: {Accept: "*/*"}})).status()).toBe(404)
    await expect(page.locator('head link[type="text/markdown"]')).toHaveCount(0)
    await page.getByText("Paper strategy", {exact: true}).click()
    await page.getByRole("button", {name: "Run simulation"}).click()
    const chart = page.locator('[phx-hook="AutotakeChart"]')
    await expect(chart.locator("[data-comparison]")).toHaveAttribute("d", /L/)
    await chart.locator('[data-risk="cap"]').press("Home")
    await expect(chart.locator("[data-kpis]")).toContainText("0.00%")
    await chart.locator("[data-scrub]").focus()
    await page.keyboard.press("Home")
    await expect(chart.locator("[data-tooltip]")).toContainText("Drawdown")
    await page.getByRole("button", {name: "Publish Take"}).click()
    await expect(page.getByRole("button", {name: "Fork Take"})).toBeVisible()
    await expect.poll(async () => (await page.locator('head script[type="application/ld+json"]').textContent()) ?? "").toContain("AnalysisNewsArticle")
    const copy = page.getByRole("button", {name: "Copy signed /mcp call"}).first()
    await expect(copy).toHaveAttribute("data-mcp-endpoint", "/mcp")
    await copy.click()
    await expect(copy).toHaveAttribute("aria-pressed", "true")
    expect(JSON.parse(await copy.getAttribute("data-copy-text") ?? "{}").params).toEqual({
      name: "takes_get", arguments: {input: {id: path.split("/").pop()}},
    })
    const critique = "Compare the synthetic window with the observed source dates."
    await page.getByRole("textbox", {name: "Critique"}).fill(critique)
    await page.getByRole("button", {name: "Post critique"}).click()
    await expect(page.locator("#take-buzz")).toContainText(critique)
    const published = await visitor.get(path)
    expect(published.status()).toBe(200)
    expect(published.headers()["content-type"]).toContain("text/markdown")
    const markdown = await published.text()
    const reading = await visitor.get(readingUrl, {headers: {Accept: "*/*"}})
    expect(reading.status()).toBe(200)
    expect(reading.headers()["content-type"]).toContain("text/markdown")
    expect(await reading.text()).toEqual(markdown)
    expect(markdown).toContain(title)
    expect(markdown).toContain(critique)
    await page.goto("/buzz")
    await ready(page)
    const critiquePost = page.locator(".board-post--critique").filter({hasText: critique})
    await page.getByRole("searchbox", {name: "Search"}).fill(title)
    await page.getByRole("button", {name: "Critique", exact: true}).click()
    await expect(critiquePost.getByRole("link", {name: title, exact: true})).toBeVisible()
    const linked = page.locator("form[phx-submit=post]")
    await linked.getByLabel("Linked Take").selectOption(path.split("/").pop()!)
    await linked.getByLabel("Kind").selectOption("critique")
    const reply = "@WalkAgent check the weekly rebalance for " + title
    await linked.getByLabel("Message").fill(reply)
    await linked.getByRole("button", {name: "Post", exact: true}).click()
    const replyPost = page.locator(".board-post--critique").filter({hasText: reply})
    await expect(replyPost.locator(".board-mention")).toHaveText("@WalkAgent")
    await expect(replyPost.getByRole("link", {name: title})).toHaveAttribute("href", path)
    await problems.expect()
  } finally {
    await visitor.dispose()
  }
})
