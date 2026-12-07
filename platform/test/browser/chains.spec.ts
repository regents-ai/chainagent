import {expect, onThisMachine, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// The walk's person starts a chain and, in the editor's Manual forms under Add,
// adds two dated pieces of evidence and a point, each from the one adding form
// chosen above it, links them (a backward "led to" is refused beside the form) and
// refers to the friend's public chain (sign_in.exs). The Timeline view shows them
// all; the Edit view publishes the chain once the point is held up, each time
// first showing what becomes public, which Cancel puts away.
// A signed-out visitor then reads it as a dated timeline, opens a node in the
// inspector, and opens the chain it refers to in place.
test.use(signedIn)

test("A person builds and publishes a chain, and a visitor reads it", async ({page, browser, baseURL, extraHTTPHeaders, hasTouch}, info) => {
  const press = (target: ReturnType<typeof page.locator>) => (hasTouch ? target.tap() : target.click())
  const problems = watch(page)

  // The friend's public chain, as a person finds it to refer to.
  await page.goto("/feed")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  await press(page.locator('#feed-stream-filter button[phx-value-stream="chains"]'))
  const referenced = await page
    .locator('#feed-unified h3 a[href^="/chains/"]', {hasText: "The drought raised grain prices."})
    .getAttribute("href")

  await page.goto("/app/chains")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const claim = `The storm emptied the shelves, ${info.project.name}.`
  await press(page.locator("#chain-manual-entry summary"))
  await page.locator("#chain-new-title-field").fill(`Storm ${info.project.name}`)
  await page.locator("#chain-new-claim").fill(claim)
  await press(page.locator("#chain-new-form button[type=submit]"))
  await expect(page).toHaveURL(/\/app\/chains\/[0-9a-f-]{36}\/edit$/)
  await expect(page.locator("#lookup-form")).toBeVisible()
  const chain = new URL(page.url()).pathname.replace(/\/edit$/, "").replace("/app", "")

  // The editor's three views, chosen at its top.
  const view = async (name: "Add" | "Edit" | "Timeline") => {
    await press(page.locator("#chain-studio-view label", {hasText: name}))
    await expect(page.locator(`#chain-studio-${name.toLowerCase()}`)).toBeVisible()
  }

  // The Manual forms, folded under Add's lookup. One shows at a time, chosen
  // above it; Evidence first. Each node added is offered to link at once.
  const manual = () => press(page.locator("#chain-manual summary"))
  const adding = async (kind: "Evidence" | "Point" | "Link" | "Chain") => {
    await press(page.locator("#chain-add-kind label", {hasText: kind}))
    await expect(page.locator(`#chain-add-kind input[value="${kind.toLowerCase()}"]`)).toBeChecked()
  }
  const offered = (title: string) => page.locator("#link-from option", {hasText: title})
  await manual()
  await expect(page.locator("#evidence-form")).toBeVisible()
  await expect(page.locator("#point-form")).toBeHidden()
  for (const [title, on] of [["Storm warning", "2026-03-01"], ["Harbour shut", "2026-03-04"]]) {
    await page.locator("#evidence-title").fill(title)
    await page.locator("#evidence-url").fill(`https://news.example.com/${info.project.name}-${on}`)
    await page.locator("#evidence-date").fill(on)
    await press(page.locator("#evidence-actions button[type=submit]"))
    await expect(offered(title)).toHaveCount(1)
    await expect(page.locator("#evidence-title")).toHaveValue("")
  }

  // The forms share one place: the choice never moves what is under them.
  const under = (await page.locator("#chain-add").boundingBox())!
  await adding("Point")
  await expect(page.locator("#evidence-form")).toBeHidden()
  expect((await page.locator("#chain-add").boundingBox())!.height).toBe(under.height)
  await page.locator("#point-title").fill("Shelves emptied")
  await page.locator("#point-date").fill("2026-03-09")
  await press(page.locator("#point-actions button[type=submit]"))
  await expect(offered("Shelves emptied")).toHaveCount(1)

  const link = async (from: string, relation: string, to: string) => {
    await page.locator("#link-from").selectOption({label: from})
    await page.locator("#link-relation").selectOption({label: relation})
    await page.locator("#link-to").selectOption({label: to})
    await press(page.locator("#link-actions button[type=submit]"))
  }

  // A cause can't come after its effect: refused beside the form, and nothing added.
  await adding("Link")
  await link("4 Mar 2026 · Harbour shut", "Led to", "1 Mar 2026 · Storm warning")
  await expect(page.locator("#link-said p")).toBeVisible()

  await link("1 Mar 2026 · Storm warning", "Led to", "4 Mar 2026 · Harbour shut")
  await expect(page.locator("#link-said p")).toHaveCount(0)

  await adding("Chain")
  await page.locator("#reference-address").fill(`${baseURL}${referenced}`)
  await press(page.locator("#reference-actions button[type=submit]"))

  // The Timeline shows each node, the one link and the chain referred to.
  await view("Timeline")
  await expect(page).toHaveURL(/\/edit\?show=timeline$/)
  const timeline = page.locator("#chain-edit-planes")
  for (const title of ["Storm warning", "Harbour shut", "Shelves emptied"])
    await expect(timeline.locator(".chain-node__title", {hasText: title})).toBeVisible()
  await expect(timeline.locator("li.chain-link[id]")).toHaveCount(1)
  await expect(timeline.locator(".chain-reference__claim", {hasText: "The drought raised grain prices."})).toBeVisible()

  // Private to the person, said once on the editor's Edit view. Publish shows
  // first what becomes public, and Cancel puts that away with nothing changed.
  await view("Edit")
  await expect(page).toHaveURL(/\/edit\?show=edit$/)
  await expect(page.locator("#chain-edit-private")).toContainText("Keep secrets with your agent.")
  await press(page.locator("#chain-publish"))
  const preview = page.locator("#chain-publish-preview")
  await expect(preview.locator("#chain-preview-claim")).toBeVisible()
  await expect(preview.locator("[id^=chain-preview-node-]")).toHaveCount(4)
  await expect(preview.locator("[id^=chain-preview-chain-]")).toHaveCount(1)
  await expect(preview.locator("#chain-preview-private")).toBeVisible()
  await press(page.locator("#chain-publish-cancel"))
  await expect(preview).toHaveCount(0)
  await expect(page.locator("#chain-visibility-state")).toHaveText("Draft")

  // The chain's own page says the same to its owner while it is private.
  await page.goto(chain)
  await expect(page.locator("#chain-private")).toContainText("Keep secrets with your agent.")
  await page.goto(`/app${chain}/edit?show=edit`)
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

  // The point is held up by nothing yet: refused, and the chain stays draft.
  await press(page.locator("#chain-publish"))
  await press(page.locator("#chain-publish-confirm"))
  await expect(page.locator("#chain-publish-said p")).toBeVisible()
  await expect(page.locator("#chain-visibility-state")).toHaveText("Draft")

  await view("Add")
  await manual()
  await adding("Link")
  await link("4 Mar 2026 · Harbour shut", "Supports", "9 Mar 2026 · Shelves emptied")
  await view("Timeline")
  await expect(timeline.locator("li.chain-link[id]")).toHaveCount(2)
  await view("Edit")
  await press(page.locator("#chain-publish"))
  await expect(preview.locator("[id^=chain-preview-link-]")).toHaveCount(2)
  await press(page.locator("#chain-publish-confirm"))
  await expect(page.locator("#chain-visibility-state")).toHaveText("Published")
  await expect(page.locator("#chain-edit-private")).toHaveCount(0)
  await expect(page.locator("#chain-publish-said p")).toHaveCount(0)
  await problems.expect()

  // Signed out: a context made in a test takes the person's sign-in unless given none.
  const visitor = await browser.newContext({baseURL, extraHTTPHeaders, storageState: {cookies: [], origins: []}})
  try {
    const outside = await onThisMachine(visitor, baseURL!)
    const reader = await visitor.newPage()
    const readerProblems = watch(reader)
    await reader.goto(chain)
    await expect(reader.locator("[data-phx-main].phx-connected")).toBeAttached()
    await expect(reader.locator("#chain-page h1")).toHaveText(claim)
    await expect(reader.locator("#chain-edit")).toHaveCount(0)
    await expect(reader.locator("#chain-spine li")).toHaveText(["Storm warning", "Harbour shut"])
    await expect(reader.locator("#chain-planes .chain-plane__date")).toHaveText([
      "1 Mar 2026",
      "4 Mar 2026",
      "9 Mar 2026",
      "Undated",
    ])

    // A node opens in the inspector, beside the timeline or over it, and closes.
    await press(reader.locator("#chain-planes a.chain-node__title", {hasText: "Harbour shut"}))
    await expect(reader).toHaveURL(/\?node=[0-9a-f-]{36}$/)
    await expect(reader.locator("#chain-inspector-title")).toHaveText("Harbour shut")
    await expect(reader.locator("#chain-inspector")).toBeInViewport()
    await press(reader.locator("#chain-inspector-close"))
    await expect(reader.locator("#chain-inspector")).toHaveCount(0)

    // The chain it refers to opens in place, on the revision it was pinned at.
    const toggle = reader.locator('#chain-planes [id^="ref-"][id$="-toggle"]')
    await press(toggle)
    await expect(toggle).toHaveAttribute("aria-expanded", "true")
    const opened = reader.locator(`#${await toggle.getAttribute("aria-controls")}`)
    await expect(opened.locator(".chain-node__title")).toHaveText(["Rain stopped", "Harvest failed", "Prices rose"])
    await press(toggle)
    await expect(opened).toHaveCount(0)

    await readerProblems.expect()
    expect(outside, "the visitor's requests that left the machine").toEqual([])
  } finally {
    await visitor.close()
  }
})
