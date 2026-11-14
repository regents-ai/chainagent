import type {Locator} from "@playwright/test"
import {expect, onThisMachine, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The walk's friend suggests three changes to the person's public chain for this
// width (sign_in.exs) from its inspector: new evidence placed on a node, new
// evidence for the person to place, and a source the chain already cites, marked
// Already here as it is typed without moving the form. The person finds them
// counted on their chains and in the chain's Inbox, accepts the first, adjusts and
// accepts the second, and dismisses the third, by keyboard on a desktop; each
// leaves without moving the list. A signed-out visitor then reads both new pieces
// of evidence, each credited to the friend, and is offered no form.
test.use(signedIn)

test("A friend suggests to a person's chain, and the person answers in its Inbox", async ({page, browser, baseURL, extraHTTPHeaders, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)
  const width = info.project.name
  const claim = `The port closure delayed shipping, ${width}.`

  await page.goto("/app/chains")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const inbox = page.locator("#my-chains-list .chain-tile", {hasText: claim}).locator('a[href$="/inbox"]')
  await expect(inbox).toHaveText(/Inbox\s*0/)
  const chain = (await inbox.getAttribute("href"))!.replace(/\/inbox$/, "").replace("/app", "")

  const friend = await browser.newContext({
    storageState: "test/browser/.auth/friend.json",
    baseURL,
    extraHTTPHeaders,
    viewport: page.viewportSize(),
    hasTouch,
    isMobile: hasTouch,
  })
  try {
    const outside = await onThisMachine(friend, baseURL!)
    const theirs = await friend.newPage()
    const friendProblems = watch(theirs)
    await theirs.goto(chain)
    await expect(theirs.locator("[data-phx-main].phx-connected")).toBeAttached()
    await press(theirs.locator("#chain-planes a.chain-node__title", {hasText: "Ships waited"}))
    await expect(theirs.locator("#chain-inspector-title")).toHaveText("Ships waited")
    await expect(theirs.locator("#chain-suggest-evidence")).toBeVisible()
    await expect(theirs.locator("#chain-suggest-source")).toBeHidden()

    const evidence = async (title: string, path: string, relation: string, reason: string) => {
      await theirs.locator("#chain-suggest-evidence-title").fill(title)
      await theirs.locator("#chain-suggest-evidence-url").fill(`https://news.example.com/walk-${path}-${width}`)
      await theirs.locator("#chain-suggest-evidence-date").fill("2026-04-02")
      await theirs.locator("#chain-suggest-evidence-relation").selectOption({label: relation})
      await theirs.locator("#chain-suggest-evidence-reason").fill(reason)
      await press(theirs.locator("#chain-suggest-evidence-actions button[type=submit]"))
      await expect(theirs.locator("#chain-suggest-evidence-said")).toHaveText("Sent. The owner decides.")
      await expect(theirs.locator("#chain-suggest-evidence-title")).toHaveValue("")
    }
    await evidence("Insurers paused cover", "insurers", "Supports", "Cover stopped before the ships waited.")
    await evidence("Crews stayed home", "crews", "None", "The crews were told to wait.")

    // A link the chain cites already is marked as it is typed, on a line kept for it.
    await press(theirs.locator("#chain-suggest-kind label", {hasText: "Source"}))
    await expect(theirs.locator("#chain-suggest-source")).toBeVisible()
    await expect(theirs.locator("#chain-suggest-evidence")).toBeHidden()
    const suggest = (await theirs.locator("#chain-suggest").boundingBox())!
    await theirs.locator("#chain-suggest-source-url").fill(`https://news.example.com/walk-port-${width}`)
    await expect(theirs.locator("#chain-suggest-source-url-hint")).toHaveText("Already here")
    expect((await theirs.locator("#chain-suggest").boundingBox())!.height).toBe(suggest.height)
    await theirs.locator("#chain-suggest-source-title").fill("Port closed")
    await theirs.locator("#chain-suggest-source-reason").fill("The same report covers the ships.")
    await press(theirs.locator("#chain-suggest-source-actions button[type=submit]"))
    await expect(theirs.locator("#chain-suggest-source-said")).toHaveText("Sent. The owner decides.")

    await friendProblems.expect()
    expect(outside, "the friend's requests that left the machine").toEqual([])
  } finally {
    await friend.close()
  }

  await page.reload()
  await expect(inbox).toHaveText(/Inbox\s*3/)
  await press(inbox)
  await expect(page).toHaveURL(/\/inbox$/)
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const items = page.locator("#inbox-suggestions > li")
  await expect(items).toHaveCount(3)
  await expect(page.locator("#chain-suggestions-count")).toHaveText("3")
  await expect(items.filter({hasText: "Port closed"}).getByText("Already here")).toBeVisible()
  const top = (await page.locator("#inbox-suggestions").boundingBox())!.y

  // Accepted as sent.
  await press(items.filter({hasText: "Insurers paused cover"}).getByRole("button", {name: "Accept"}))
  await expect(items).toHaveCount(2)
  await expect(page.locator("#chain-suggestions-count")).toHaveText("2")
  expect((await page.locator("#inbox-suggestions").boundingBox())!.y).toBe(top)

  // Adjusted, then accepted: a new title and a place in the chain.
  const crews = items.filter({hasText: "Crews stayed home"})
  await press(crews.getByRole("button", {name: "Adjust"}))
  await crews.getByLabel("Title").fill("Crews were kept home")
  await crews.getByLabel("Links to").selectOption({label: "Ships waited"})
  await crews.getByLabel("Relation").selectOption({label: "Supports"})
  await press(crews.getByRole("button", {name: "Accept"}))
  await expect(items).toHaveCount(1)

  // Dismissed with a reason: by keyboard on a desktop, by presses on a phone.
  const source = items.first()
  if (hasTouch) {
    await press(source.getByRole("button", {name: "Dismiss"}))
  } else {
    await page.keyboard.press("j")
    await expect(source).toBeFocused()
    await page.keyboard.press("d")
  }
  await expect(source.getByLabel("Reason")).toBeFocused()
  await source.getByLabel("Reason").fill("Already cited on Port closed.")
  if (hasTouch) await press(source.locator("button[type=submit]"))
  else await page.keyboard.press("Enter")
  await expect(items).toHaveCount(0)
  await expect(page.locator("#chain-suggestions-empty")).toBeVisible()
  await expect(page.locator("#chain-suggestions-count")).toHaveText("0")
  await problems.expect()

  // Signed out: both pieces of evidence, each credited to the friend, and no form.
  const visitor = await browser.newContext({baseURL, extraHTTPHeaders, storageState: {cookies: [], origins: []}})
  try {
    const outside = await onThisMachine(visitor, baseURL!)
    const reader = await visitor.newPage()
    const readerProblems = watch(reader)
    await reader.goto(chain)
    await expect(reader.locator("[data-phx-main].phx-connected")).toBeAttached()
    for (const title of ["Insurers paused cover", "Crews were kept home"]) {
      await press(reader.locator("#chain-planes a.chain-node__title", {hasText: title}))
      await expect(reader.locator("#chain-inspector-title")).toHaveText(title)
      await expect(reader.locator("#chain-inspector-from")).toHaveText("Walk Friend")
    }
    await expect(reader.locator("#chain-suggest")).toHaveCount(0)
    await readerProblems.expect()
    expect(outside, "the visitor's requests that left the machine").toEqual([])
  } finally {
    await visitor.close()
  }
})
