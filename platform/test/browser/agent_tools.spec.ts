import {copiesShown, recordCopies} from "./support/copies"
import {expect, test} from "./support/test"

test.use({permissions: ["clipboard-read", "clipboard-write"]})

test("Agents see 64 WebMCP Tools, filter them, and copy the full catalog", async ({page}) => {
  let opened = () => {}
  const open = new Promise<void>(resolve => (opened = resolve))
  await page.routeWebSocket(/\/live\/websocket/, async socket => {
    await open
    socket.connectToServer()
  })
  await recordCopies(page)
  await page.goto("/")

  const button = page.locator("#home-agent-webmcp")
  await expect(button).toHaveAccessibleName("WebMCP")
  await button.click()
  const dialog = page.getByRole("dialog", {name: "Agents see 64 WebMCP Tools"})
  const tools = dialog.locator(".code-card__tool")
  const visible = dialog.locator(".code-card__tool:visible")
  const chip = (label: string) => dialog.getByRole("button", {name: label, exact: true})

  await expect(dialog).toBeVisible()
  await expect(chip("All 64")).toHaveAttribute("aria-pressed", "true")
  await expect(visible).toHaveCount(64)
  const names = await tools.locator("code").allTextContents()
  expect(names.filter(name => /^(rooms|notes|dms|agents)_/.test(name))).toEqual([])
  await expect(dialog.getByRole("button", {name: "Copy all Regents WebMCP tools"})).toHaveCount(0)

  await chip("Chains 33").click()
  opened()
  await page.locator(".phx-connected").first().waitFor()
  await expect(dialog).toBeVisible()
  await expect(chip("Chains 33")).toHaveAttribute("aria-pressed", "true")

  for (const [category, count] of Object.entries({Chains: 33, Takes: 11, Stream: 2, Follows: 3, Lake: 4, Keeps: 4, Sources: 3, Markets: 2, Buzz: 2})) {
    const filter = chip(`${category} ${count}`)
    await filter.click()
    await expect(filter).toHaveAttribute("aria-pressed", "true")
    await expect(tools).toHaveCount(64)
    const prefix = category.toLowerCase() + "_"
    const expected = names.filter(name => name.startsWith(prefix) ||
      (category === "Takes" && ["strategies_run", "portfolios_performance"].includes(name)))
    expect(expected).toHaveLength(count)
    await expect(visible.locator("code")).toHaveText(expected)
  }

  const copy = dialog.getByRole("button", {name: "Copy as Markdown"})
  await copy.click()
  await expect.poll(() => copiesShown(dialog.locator("#home-agent-tools-copy"))).toEqual([
    {answer: "copied", shown: "Copied", said: "Copied"},
  ])
  const markdown = await page.evaluate(() => navigator.clipboard.readText())
  expect(markdown.startsWith("# Chainagent: Agents see 64 WebMCP Tools\n\n")).toBe(true)
  expect([...markdown.matchAll(/^`(.+)`$/gm)].map(match => match[1])).toEqual(names)

  await chip("All 64").click()
  await expect(visible).toHaveCount(64)

  const search = dialog.locator("[data-agent-tools-search]")
  await search.fill("buzz")
  await expect(visible.locator("code")).toHaveText(["takes_get", "takes_publish", "buzz_list", "buzz_post"])
  await expect(dialog.locator("[data-agent-tools-count]")).toHaveText("4 of 64 tools")

  await search.fill("buzz_")
  await expect(visible.locator("code")).toHaveText(["buzz_list", "buzz_post"])
  await expect(dialog.locator("[data-agent-tools-count]")).toHaveText("2 of 64 tools")

  await search.fill("no-matching-tool-xyz")
  await expect(visible).toHaveCount(0)
  await expect(dialog.locator("[data-agent-tools-empty]")).toBeVisible()

  await search.fill("")
  await expect(visible).toHaveCount(64)
})

test("MCP and CLI modals copy agent setup text and show package URLs", async ({page}) => {
  await recordCopies(page)
  await page.goto("/")

  await page.locator("#home-agent-mcp").click()
  const mcpDialog = page.getByRole("dialog", {name: "Chainagent over MCP"})
  await expect(mcpDialog).toBeVisible()
  await expect(mcpDialog.getByRole("link", {name: /Chainagent Agent Plugin/})).toHaveAttribute(
    "href",
    "/.well-known/agent-skills/chainagent-plugin.zip",
  )
  await mcpDialog.locator("#home-agent-mcp-dialog-prompt-copy").click()
  await expect.poll(() => copiesShown(mcpDialog.locator("#home-agent-mcp-dialog-prompt-copy"))).toEqual([
    {answer: "copied", shown: "Copied", said: "Copied"},
  ])
  const mcpPrompt = await page.evaluate(() => navigator.clipboard.readText())
  expect(mcpPrompt).toContain("/mcp/research")
  await mcpDialog.locator("[data-agent-tools-close]").click()
  await expect(mcpDialog).toBeHidden()

  await page.locator("#home-agent-cli").click()
  const cliDialog = page.getByRole("dialog", {name: "Chainagent over CLI"})
  await expect(cliDialog).toBeVisible()
  await expect(cliDialog.getByRole("link", {name: /regents-cli on PyPI/})).toHaveAttribute(
    "href",
    "https://pypi.org/project/regents-cli/",
  )
  await cliDialog.locator("#home-agent-cli-dialog-prompt-copy").click()
  await expect.poll(() => copiesShown(cliDialog.locator("#home-agent-cli-dialog-prompt-copy"))).toEqual([
    {answer: "copied", shown: "Copied", said: "Copied"},
  ])
  const cliPrompt = await page.evaluate(() => navigator.clipboard.readText())
  expect(cliPrompt).toContain("regents-cli")
  await cliDialog.locator("[data-agent-tools-close]").click()
  await expect(cliDialog).toBeHidden()
})
