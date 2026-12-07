import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The Lake and the Feed (LakeLive, FeedLive), read by a visitor. sign_in.exs seeds
// the Harbour Wire Stream and four items it brought: the strike (Fact), the ships
// (Signal, an early sign of change), the rumour (Hype) and the tide tables, waiting
// for Jev; the friend's
// public "Harbour strike" places the strike and the ships, their public "Harbour
// queue" the ships again, and the person's private "Harbour diary" the ships too.
// The server seeds them as it starts, so they arrived today (UTC). The browser reads
// in New York, so the day's heading names its UTC start and end in New York's time.
//
// A visitor reads today's Lake, presses a label for its reason and what the labels
// mean, narrows it to the wire and then to Signal, and opens an item's page, which
// shows its label, its reason, what Jev read and its Stream. On the Feed, under the
// rule it ranks by, the ships are placed by one person on two public chains, never
// the private one, ahead of the strike. The switch turns it into the Edition, the
// week kept: the ships under Signal and the strike under Fact, each with its reason,
// still never the private chain; and its chains open.
//
// The walk's person brings a link of their own into the Lake, told first that it
// publishes it, and finds it there and on its own page; a visitor is offered no Bring.

test.use({timezoneId: "America/New_York"})

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

const item = (list: Locator, title: string) =>
  list.locator("li").filter({has: list.page().getByRole("link", {name: title, exact: true})})

async function sourceCommands(card: Locator) {
  const href = await card.locator('a[href^="/sources/"]').first().getAttribute("href")
  const id = href!.split("/").pop()!
  const disclosure = card.locator("details.jit-agent-copy").first()
  if ((await disclosure.getAttribute("open")) === null) {
    await disclosure.locator("summary").click()
  }
  const copy = card.getByRole("group", {name: "Copy for your agent"})
  const origin = new URL((await card.page().locator('link[rel="canonical"]').getAttribute("href"))!).origin
  await expect(copy.getByRole("button", {name: "Copy public HTTP command"}))
    .toHaveAttribute("data-copy-text", "curl -fsS '" + origin + "/api/v1/sources/" + id + "'")
  const call = await copy.getByRole("button", {name: "Copy MCP call"}).getAttribute("data-copy-text")
  expect(JSON.parse(call!).params).toEqual({name: "sources_get", arguments: {input: {source: id}}})
  await expect(copy.getByRole("button", {name: "Copy agent prompt"}))
    .toHaveAttribute("data-copy-text", new RegExp(id))
}

test("A visitor reads the Lake by day, Stream and label, and opens an item", async ({page, hasTouch}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/lake")
  await opened(page)
  await press(page.locator("#lake-size label", {hasText: "Day"}))
  await expect(page.locator("#lake-slice-name")).toHaveText(
    /^\d{1,2} \w{3} \d{4}, (19|20):00( EDT)? – \d{1,2} \w{3}, (19|20):00 E[DS]T$/,
  )
  await expect(page.locator("#lake-slice-later")).toBeDisabled()

  // One Stream: its four items, newest first, and its counts, whatever the label.
  await page.locator("#lake-stream").selectOption({label: "Harbour Wire"})
  const items = page.locator("#lake-items")
  await expect(items.locator("li.lake-item")).toHaveCount(4)
  for (const [name, count] of [["arrived", "4"], ["hype", "1"], ["fact", "1"], ["signal", "1"]])
    await expect(page.locator(`#lake-count-${name}`)).toHaveText(count)

  // Each label is a word and an icon of its own; the tide tables have none yet.
  const ships = item(items, "Ships queue outside the harbour")
  await expect(ships.locator('.lake-label[data-label="signal"]')).toHaveText("Signal")
  await expect(ships.locator(".lake-label svg.rg-icon")).toBeAttached()
  await sourceCommands(ships)
  await expect(ships.locator(".lake-item__summary")).toHaveText("Twelve vessels are waiting at anchor, the most since spring.")
  await expect(ships.locator('[id$="-chains"]')).toHaveText("2 C&E chains")
  await expect(item(items, "Dock workers strike at the north harbour").locator(".lake-label")).toHaveAttribute("data-label", "fact")
  await expect(item(items, "Harbour to close for a month, posts claim").locator(".lake-label")).toHaveAttribute("data-label", "hype")
  const tide = item(items, "Tide tables for the week")
  await expect(tide.locator(".lake-label")).toHaveCount(0)
  await expect(tide.locator('[data-label-state="waiting"]')).toHaveText("Waiting")
  const shapes = await page.locator("#lake-items .lake-label svg").evaluateAll(icons => icons.map(icon => icon.innerHTML))
  expect(new Set(shapes).size).toBe(3)

  // Pressing a label tells its reason and what the labels mean.
  await press(ships.locator(".lake-label-tip button"))
  const about = ships.locator(".rg-tip-body")
  await expect(about).toBeVisible()
  await expect(about).toContainText("Early sign of change.")
  await expect(about).toContainText("Fact means it reads as a report of fact, not that it has been checked.")
  await page.keyboard.press("Escape")
  await expect(about).toBeHidden()

  // One label: only its items; the counts stay the Stream's.
  await press(page.locator("#lake-label label", {hasText: "Signal"}))
  await expect(items.locator("li.lake-item")).toHaveCount(1)
  await expect(ships).toBeVisible()
  await expect(page.locator("#lake-count-arrived")).toHaveText("4")

  // The item's own page shows its label and the Stream that brought it.
  await press(ships.getByRole("link", {name: "Ships queue outside the harbour"}))
  await expect(page).toHaveURL(/\/sources\/[0-9a-f-]{36}$/)
  await expect(page.locator("#source-label")).toHaveAttribute("data-label", "signal")
  await expect(page.locator("#source-label")).toHaveText("Signal")
  await expect(page.locator("#source-label-reason")).toHaveText("Early sign of change")
  await expect(page.locator("#source-label-basis")).toHaveText("The feed")
  await expect(page.locator("#source-label-meaning")).toContainText("Signal is a reading, not a forecast.")
  await expect(page.locator("#source-stream")).toHaveText("Harbour Wire")
  await problems.expect()
})

test("A visitor reads the Feed: ranked by people, public chains only", async ({page, hasTouch}) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  await page.goto("/feed")
  await opened(page)
  await expect(page.locator('#feed-size input[value="day"]')).toBeChecked()
  const items = page.locator("#feed-items")
  const ships = item(items, "Ships queue outside the harbour")
  const strike = item(items, "Dock workers strike at the north harbour")

  await expect(page.locator("#feed-rule")).toHaveText("Ranked by how many people built on it. Not a measure of truth.")
  await expect(ships.locator('[id$="-people"]')).toHaveText("1 person")
  await expect(ships.locator('[id$="-chains"]')).toHaveText("2 public C&E chains")
  await expect(strike.locator('[id$="-people"]')).toHaveText("1 person")
  await expect(strike.locator('[id$="-chains"]')).toHaveText("1 public C&E chain")
  await expect(ships.locator('[id$="-origin"]')).toHaveText("Harbour Wire")
  await expect(ships.locator('.lake-label[data-label="signal"]')).toHaveText("Signal")
  await expect(ships.locator(".chain-cited a")).toHaveCount(2)
  expect((await ships.locator(".chain-cited a").allInnerTexts()).sort()).toEqual(["Harbour queue", "Harbour strike"])
  await expect(items).not.toContainText("Harbour diary")
  const titles = await items.locator(".lake-item__title").allInnerTexts()
  expect(titles.indexOf("Ships queue outside the harbour")).toBeLessThan(titles.indexOf("Dock workers strike at the north harbour"))

  await expect(items.locator(".feed-rank").nth(0)).toHaveText("01")
  await expect(items.locator(".feed-rank").nth(1)).toHaveText("02")
  await sourceCommands(ships)

  // A week holds the day.
  await press(page.locator("#feed-size label", {hasText: "Week"}))
  await expect(page.locator("#feed-slice-name")).toContainText("–")
  await expect(ships.locator('[id$="-chains"]')).toHaveText("2 public C&E chains")

  // The Edition: the same week, in columns by label, under the same rule.
  await press(page.locator("#feed-switch label", {hasText: "Edition"}))
  await expect(page).toHaveURL(/\/feed\?view=edition$/)
  await expect(page.locator('#feed-size input[value="week"]')).toBeChecked()
  await expect(page.locator("#feed-rule")).toBeVisible()
  const edition = page.locator("#feed-edition")
  const signal = item(page.locator("#feed-edition-signal"), "Ships queue outside the harbour")
  await expect(signal).toHaveCount(1)
  await expect(item(page.locator("#feed-edition-fact"), "Dock workers strike at the north harbour")).toHaveCount(1)
  await sourceCommands(signal)
  await expect(signal.locator(".lake-label-reason")).not.toHaveText("")
  await expect(signal.locator(".edition-chip")).toHaveCount(2)
  await expect(edition).not.toContainText("Harbour diary")

  // A chain that placed it opens.
  await press(signal.getByRole("link", {name: "Harbour queue"}))
  await expect(page).toHaveURL(/\/chains\/[0-9a-f-]{36}/)
  await expect(page.getByText("Ships waited for the harbour to open.").first()).toBeVisible()
  await problems.expect()
})

test.describe("signed in", () => {
  test.use(signedIn)

  test("A person brings a link into the Lake, told it publishes it", async ({page, hasTouch}, info) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)
    const link = `https://news.example.com/walk-brought-${info.project.name}`

    await page.goto("/lake")
    await opened(page)
    await expect(page.locator("#lake-bring-url-hint")).toBeVisible()
    await page.locator("#lake-bring-url").fill(link)
    await press(page.locator("#lake-bring button[type=submit]"))

    const brought = page.locator("#lake-brought a")
    await expect(brought).toHaveAttribute("href", /^\/sources\/[0-9a-f-]{36}$/)
    const source = (await brought.getAttribute("href"))!
    await expect(page.locator(`#lake-items a[href="${source}"]`)).toBeVisible()
    await expect(page.locator("#lake-bring-url")).toHaveValue("")

    await press(brought)
    await expect(page).toHaveURL(new RegExp(`${source}$`))
    await expect(page.locator("#source-open")).toHaveAttribute("href", link)
    await problems.expect()
  })
})

test("A visitor is offered no Bring on the Lake", async ({page}) => {
  await page.goto("/lake")
  await opened(page)
  await expect(page.locator("#lake-items")).toBeVisible()
  await expect(page.locator("#lake-bring")).toHaveCount(0)
})
