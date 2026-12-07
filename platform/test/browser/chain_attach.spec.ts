import type {Locator, Page} from "@playwright/test"
import {expect, onThisMachine, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The walk's friend attaches their public chain for this width to the person's
// (sign_in.exs) as disputing its claim, from the Attach form under its Timeline,
// which rises as a sheet on a phone and keeps its height as it answers. The friend
// then makes it supporting on its tile, finds it on their own chain's page under
// Attached to, and detaches it. A signed-out visitor reads the groups and the
// counts beside the claim, and is offered no form and no control.
test("A friend attaches their chain to a person's, changes its stance and detaches it", async ({page, browser, baseURL, extraHTTPHeaders, hasTouch}, info) => {
  const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
  const width = info.project.name
  const claim = `The canal reopened in spring, ${width}.`
  const theirClaim = `The canal stayed shut until summer, ${width}.`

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
    const problems = watch(theirs)
    await theirs.goto("/feed")
    await expect(theirs.locator("[data-phx-main].phx-connected")).toBeAttached()
    await press(theirs.locator('#feed-stream-filter button[phx-value-stream="chains"]'))
    const chain = (await theirs.locator('#feed-unified h3 a[href^="/chains/"]', {hasText: claim}).getAttribute("href"))!
    const open = async (to: Page) => {
      await to.goto(chain)
      await expect(to.locator("[data-phx-main].phx-connected")).toBeAttached()
      await expect(to.locator("#chain-page h1")).toHaveText(claim)
    }
    await open(theirs)
    await expect(theirs.locator("#chain-attached-empty")).toBeVisible()
    await expect(theirs.locator("#chain-supporting, #chain-disputing")).toHaveCount(0)

    // Attached as disputing, from the form: a sheet over the page on a phone.
    await press(theirs.locator("#chain-attach-open"))
    const panel = theirs.locator("#chain-attach-panel")
    await expect(panel).toBeInViewport()
    expect(await panel.evaluate(el => getComputedStyle(el).position)).toBe(hasTouch ? "fixed" : "static")
    await theirs.locator("#chain-attach-chain").selectOption({label: theirClaim})
    await press(theirs.locator("#chain-attach-stance label", {hasText: "Disputes"}))
    await expect(theirs.locator('#chain-attach-stance input[value="disputes"]')).toBeChecked()
    const height = (await panel.boundingBox())!.height
    await press(theirs.locator("#chain-attach-actions button[type=submit]"))
    await expect(theirs.locator("#chain-attach-said")).toHaveText("Attached.")
    expect((await panel.boundingBox())!.height).toBe(height)
    await expect(theirs.locator("#chain-attach-chain option", {hasText: theirClaim})).toHaveCount(0)
    await press(theirs.locator("#chain-attach-close"))
    await expect(panel).toHaveCount(0)

    const disputing = theirs.locator("#chain-attached-disputing .chain-tile", {hasText: theirClaim})
    await expect(disputing).toBeVisible()
    await expect(theirs.locator("#chain-disputing")).toHaveText(/Disputing\s*1/)
    await expect(theirs.locator("#chain-supporting")).toHaveCount(0)
    await expect(theirs.locator("#chain-attached-empty")).toHaveCount(0)

    // Supporting, on its tile, which moves to its group.
    await press(disputing.locator("label", {hasText: "Supports"}))
    const supporting = theirs.locator("#chain-attached-supporting .chain-tile", {hasText: theirClaim})
    await expect(supporting).toBeVisible()
    await expect(theirs.locator("#chain-attached-disputing")).toHaveCount(0)
    await expect(theirs.locator("#chain-supporting")).toHaveText(/Supporting\s*1/)
    await expect(theirs.locator("#chain-disputing")).toHaveCount(0)

    // The friend's own chain shows where it is attached, and how.
    await press(supporting.locator("a.chain-tile__claim"))
    await expect(theirs.locator("#chain-page h1")).toHaveText(theirClaim)
    const attachedTo = theirs.locator("#chain-attached-to .chain-tile", {hasText: claim})
    await expect(attachedTo).toBeVisible()
    await expect(attachedTo.locator(".rg-status")).toHaveText("Supports")

    // Signed out: the group and the count, and nothing to change.
    const visitor = await browser.newContext({baseURL, extraHTTPHeaders, storageState: {cookies: [], origins: []}})
    try {
      const visitorOutside = await onThisMachine(visitor, baseURL!)
      const reader = await visitor.newPage()
      const readerProblems = watch(reader)
      await open(reader)
      await expect(reader.locator("#chain-supporting")).toHaveText(/Supporting\s*1/)
      await expect(reader.locator("#chain-attached-supporting h3")).toHaveText("Supporting")
      await expect(reader.locator("#chain-attached-supporting .chain-tile__claim")).toHaveText(theirClaim)
      await expect(reader.locator("#chain-attach, #chain-attached form, #chain-attached button")).toHaveCount(0)
      await readerProblems.expect()

      // Detached: gone for the friend at once, and for the visitor on their next read.
      await open(theirs)
      await press(theirs.locator("#chain-attached-supporting .chain-tile", {hasText: theirClaim}).getByRole("button", {name: "Detach"}))
      await expect(theirs.locator("#chain-attached-supporting")).toHaveCount(0)
      await expect(theirs.locator("#chain-attached-empty")).toBeVisible()
      await expect(theirs.locator("#chain-supporting")).toHaveCount(0)
      await open(reader)
      await expect(reader.locator("#chain-attached, #chain-supporting")).toHaveCount(0)
      await readerProblems.expect()
      expect(visitorOutside, "the visitor's requests that left the machine").toEqual([])
    } finally {
      await visitor.close()
    }

    await problems.expect()
    expect(outside, "the friend's requests that left the machine").toEqual([])
  } finally {
    await friend.close()
  }
})

// The person's weir chain for this width (sign_in.exs) has two of the friend's
// attached: the breach disputes its claim as it first read, before the person changed
// it, and the repairs support it, hidden by the person. A visitor finds the breach
// under Earlier claim and the repairs in the closed Hidden group, neither counted. The
// friend confirms the breach, which then counts as disputing; the person unhides the
// repairs and hides the breach, and the visitor reads the groups as they are now.
test.describe("signed in", () => {
  test.use(signedIn)

  test("An earlier claim waits for its author, and the owner hides an attached chain", async ({page, browser, baseURL, extraHTTPHeaders, hasTouch}, info) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const width = info.project.name
    const claim = `The weir held through both floods, ${width}.`
    const breach = `The weir gave way in April, ${width}.`
    const repairs = `The weir was mended in time, ${width}.`
    const context = {baseURL, extraHTTPHeaders, viewport: page.viewportSize(), hasTouch, isMobile: hasTouch}
    const tile = (on: Page, group: string, text: string) => on.locator(`#chain-attached-${group} .chain-tile`, {hasText: text})

    const problems = watch(page)
    await page.goto("/feed")
    await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
    await press(page.locator('#feed-stream-filter button[phx-value-stream="chains"]'))
    const chain = (await page.locator('#feed-unified h3 a[href^="/chains/"]', {hasText: claim}).getAttribute("href"))!
    const open = async (to: Page) => {
      await to.goto(chain)
      await expect(to.locator("[data-phx-main].phx-connected")).toBeAttached()
      await expect(to.locator("#chain-page h1")).toHaveText(claim)
    }

    const visitor = await browser.newContext({...context, storageState: {cookies: [], origins: []}})
    const friend = await browser.newContext({...context, storageState: "test/browser/.auth/friend.json"})
    try {
      // Signed out: the breach under Earlier claim with its stance, the repairs in
      // the closed Hidden group, and neither counted beside the claim.
      const visitorOutside = await onThisMachine(visitor, baseURL!)
      const reader = await visitor.newPage()
      const readerProblems = watch(reader)
      await open(reader)
      await expect(reader.locator("#chain-attached-earlier h3")).toHaveText("Earlier claim")
      await expect(tile(reader, "earlier", breach).locator(".rg-status")).toHaveText("Disputes")
      await expect(reader.locator("#chain-supporting, #chain-disputing")).toHaveCount(0)
      const hidden = reader.locator("#chain-attached-hidden")
      await expect(hidden.locator("summary")).toHaveText("Hidden")
      await expect(tile(reader, "hidden", repairs)).toBeHidden()
      await press(hidden.locator("summary"))
      await expect(tile(reader, "hidden", repairs).locator(".rg-status")).toHaveText("Supports")
      await expect(reader.locator("#chain-attach, #chain-attached form, #chain-attached button")).toHaveCount(0)
      await readerProblems.expect()

      // The friend confirms the breach for the claim as it reads now; it counts.
      const friendOutside = await onThisMachine(friend, baseURL!)
      const theirs = await friend.newPage()
      const theirProblems = watch(theirs)
      await open(theirs)
      await expect(theirs.locator('#chain-attached [id$="-hide"], #chain-attached [id$="-unhide"]')).toHaveCount(0)
      await press(tile(theirs, "earlier", breach).getByRole("button", {name: "Confirm"}))
      await expect(tile(theirs, "disputing", breach)).toBeVisible()
      await expect(theirs.locator("#chain-attached-earlier")).toHaveCount(0)
      await expect(theirs.locator("#chain-disputing")).toHaveText(/Disputing\s*1/)
      await expect(tile(theirs, "disputing", breach).getByRole("button", {name: "Confirm"})).toHaveCount(0)
      await theirProblems.expect()
      expect(friendOutside, "the friend's requests that left the machine").toEqual([])

      // The person shows the repairs again and hides the breach instead.
      await open(page)
      await press(page.locator("#chain-attached-hidden summary"))
      await press(tile(page, "hidden", repairs).getByRole("button", {name: "Unhide"}))
      await expect(tile(page, "supporting", repairs)).toBeVisible()
      await expect(page.locator("#chain-supporting")).toHaveText(/Supporting\s*1/)
      await press(tile(page, "disputing", breach).getByRole("button", {name: "Hide"}))
      await expect(page.locator("#chain-attached-hidden summary")).toHaveText("Hidden")
      await expect(page.locator("#chain-disputing")).toHaveCount(0)
      await expect(page.locator("#chain-attached-disputing")).toHaveCount(0)

      // The visitor's next read: the repairs counted, the breach hidden with its stance.
      await open(reader)
      await expect(reader.locator("#chain-supporting")).toHaveText(/Supporting\s*1/)
      await expect(reader.locator("#chain-disputing")).toHaveCount(0)
      await press(reader.locator("#chain-attached-hidden summary"))
      await expect(tile(reader, "hidden", breach).locator(".rg-status")).toHaveText("Disputes")
      await readerProblems.expect()
      expect(visitorOutside, "the visitor's requests that left the machine").toEqual([])
    } finally {
      await visitor.close()
      await friend.close()
    }
    await problems.expect()
  })
})
