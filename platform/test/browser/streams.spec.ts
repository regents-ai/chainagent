import type {Locator, Page} from "@playwright/test"
import {expect, onThisMachine, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The Streams page (AdminStreamsLive), for the site's admins: the walk's person is
// the walk server's one admin (playwright.config.ts). sign_in.exs seeds the Harbour
// Wire, collected a moment ago with its four items, and the Grain Desk, paused after a
// read that took too long. Each width adds a Stream of its own, pauses, resumes and
// removes it; a visitor gets the not-found page.
test.use(signedIn)

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

test("An admin sees each Stream's state, then adds, pauses, resumes and removes one", async ({page, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)
  const stream = (name: string) =>
    page.locator("#streams li.admin-stream").filter({has: page.locator("h3", {hasText: name})})

  await page.goto("/admin/streams")
  await opened(page)

  // When each last collected, how many items it brought and its last problem, in words.
  const wire = stream("Harbour Wire")
  await expect(wire.locator('[id$="-state"]')).toHaveText("Active")
  await expect(wire.locator('[id$="-items"]')).toHaveText("16")
  await expect(wire.locator('[id$="-collected"]')).toContainText("UTC")
  await expect(wire.locator('[id$="-failure"]')).toHaveText("None")
  const desk = stream("Grain Desk")
  await expect(desk.locator('[id$="-state"]')).toHaveText("Paused")
  await expect(desk.locator('[id$="-collected"]')).toHaveText("Not yet")
  await expect(desk.locator('[id$="-failure"]')).toHaveText("The site took too long to answer.")
  await expect(desk.locator('[id$="-resume"]')).toBeVisible()

  // A feed address that isn't secure is refused beside its box; a secure one is added.
  const name = `Walk ${info.project.name}`
  await page.locator("#streams-name").fill(name)
  await page.locator("#streams-url").fill(`http://news.example.com/walk-${info.project.name}.xml`)
  await press(page.locator("#streams-form button[type=submit]"))
  await expect(page.locator("#streams-url-errors p")).toBeVisible()
  await expect(stream(name)).toHaveCount(0)
  await page.locator("#streams-url").fill(`https://news.example.com/walk-${info.project.name}.xml`)
  await press(page.locator("#streams-form button[type=submit]"))
  const added = stream(name)
  await expect(added.locator('[id$="-state"]')).toHaveText("Active")
  await expect(added.locator('[id$="-items"]')).toHaveText("0")
  await expect(page.locator("#streams-name")).toHaveValue("")

  // Paused, it offers Resume; resumed, Pause again; removed, it is gone.
  await press(added.getByRole("button", {name: "Pause"}))
  await expect(added.locator('[id$="-state"]')).toHaveText("Paused")
  await press(added.getByRole("button", {name: "Resume"}))
  await expect(added.locator('[id$="-state"]')).toHaveText("Active")
  await expect(added.getByRole("button", {name: "Pause"})).toBeVisible()
  await press(added.getByRole("button", {name: "Remove"}))
  await expect(added).toHaveCount(0)
  await expect(wire).toBeVisible()
  await problems.expect()
})

test("A visitor gets the not-found page", async ({browser, baseURL, extraHTTPHeaders}) => {
  const visitor = await browser.newContext({baseURL, extraHTTPHeaders, storageState: {cookies: [], origins: []}})
  try {
    const outside = await onThisMachine(visitor, baseURL!)
    const page = await visitor.newPage()
    const response = await page.goto("/admin/streams")
    expect(response?.status()).toBe(404)
    await expect(page.locator("#streams")).toHaveCount(0)
    expect(outside).toEqual([])
  } finally {
    await visitor.close()
  }
})
