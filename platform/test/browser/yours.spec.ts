import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {signedIn, watch} from "./support/person"

// Yours (YoursLive), the walk's person's page of what their agents kept. sign_in.exs
// has the Walk Agent keep the Lake's items: for each width, a private "<Width> harbour
// plan" with the strike (Fact) placed on it, the rumour (Hype) waiting for it and the
// tide tables (not labelled) kept and then removed; and the ships (Signal) loose.
//
// The person opens Yours, the Feed's first view for them, and reads the day's counts
// and the keeps under their labels, each with its private reason, who kept it and
// where it is. They approve the rumour, mark it For the plan's claim, move a keep to
// Loose and remove the rumour, putting each back with Undo; the removed tide tables stay listed
// to be taken back. A chain they make in another tab is offered under Move at once,
// without a reload. The switch turns the page into the Edition, the day kept: the
// items in columns by label, one card each with a row per chain, steered as in the list, the chain folding open in place
// with the strike's node marked as placed today, and Fold hiding the placed strike.
// A visitor is asked to sign in, and the Public feed leads.

const opened = (page: Page) => expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()

test.describe("signed in", () => {
  test.use(signedIn)

  test("A person reads what their agent kept and steers each keep, undoing it", async ({page, hasTouch}, info) => {
    const press = (target: Locator) => (hasTouch ? target.tap() : target.click())
    const problems = watch(page)
    const plan = `${info.project.name === "desktop" ? "Desktop" : "Phone"} harbour plan`

    await page.goto("/yours")
    await opened(page)
    await expect(page.locator("#shell-tabs a")).toHaveText(["Private Lake", "Feed", "Public Lake", "Data Inventory"])
    await expect(page.locator(".page-links")).toHaveCount(0)
    await expect(page.locator('#yours-size input[value="day"]')).toBeChecked()
    for (const name of ["arrived", "kept", "placed", "loose"])
      await expect(page.locator(`#yours-count-${name}`)).toHaveText(/^\d+$/)
    await expect(page.locator("#yours-agents li")).toHaveCount(4)

    // Each label is a group of its own, and the ones with no label one more, each Waiting for Jev.
    await expect(page.locator(".yours-group__title")).toContainText(["Hype", "Fact", "Signal", "No label"])
    await expect(page.locator('#yours-group-none [data-label-state="waiting"]').first()).toHaveText("Waiting")

    // This width's keeps, each found once by the chain it is for.
    const mine = async (group: string) => {
      const item = page
        .locator(`#yours-group-${group} li.yours-item`)
        .filter({has: page.locator(".yours-item__place", {hasText: plan})})
      await expect(item).toHaveCount(1)
      return page.locator(`#${await item.getAttribute("id")}`)
    }
    const strike = await mine("fact")
    const rumour = await mine("hype")
    const tide = await mine("none")
    // The ships, found by their reason: the Daily Signals walk routes a Signal for the
    // same person, and that keep shares this group when its walk runs first.
    const ships = page
      .locator("#yours-group-signal li.yours-item")
      .filter({has: page.locator(".yours-item__reason", {hasText: "Worth watching: the queue grows each day"})})

    await expect(ships).toHaveCount(1)
    await expect(ships.locator(".yours-item__place")).toHaveText("Loose")
    await expect(strike.locator('[id$="-by"]')).toHaveText("Walk Agent")
    await expect(strike.locator(".yours-item__place")).toHaveText(`On ${plan}`)
    await expect(strike.locator(".yours-item__place a")).toHaveAttribute("href", /^\/chains\/[0-9a-f-]{36}\?node=[0-9a-f-]{36}$/)
    await expect(rumour.locator(".yours-item__place")).toHaveText(`Waiting for ${plan}`)

    // Removed, and kept on screen to be taken back.
    await expect(tide).toHaveAttribute("data-state", "removed")
    await expect(tide.locator('[id$="-approve"]')).toBeVisible()
    await expect(tide.locator('[id$="-remove"], [id$="-move"]')).toHaveCount(0)

    // Approve, and Undo.
    await press(rumour.locator('[id$="-approve"]'))
    await expect(rumour).toHaveAttribute("data-state", "approved")
    await expect(rumour.locator('[id$="-state"]')).toHaveText("Approved")
    await press(rumour.locator('[id$="-undo"]'))
    await expect(rumour).toHaveAttribute("data-state", "kept")
    await expect(rumour.locator('[id$="-undo"]')).toHaveCount(0)

    // Its bearing on the plan's claim, Against as the agent kept it: For, and Undo.
    const bearing = (value: string) => rumour.locator(`[id$="-bearing"] input[value="${value}"]`)
    await expect(bearing("contradicts")).toBeChecked()
    await press(rumour.locator('[id$="-bearing"] label', {hasText: "For"}))
    await expect(bearing("supports")).toBeChecked()
    await press(rumour.locator('[id$="-undo"]'))
    await expect(bearing("contradicts")).toBeChecked()
    await expect(rumour.locator('[id$="-undo"]')).toHaveCount(0)

    // Moved to Loose, and Undo puts it back where it was: the strike, placed, on the
    // desktop, and the rumour, waiting, on the phone, so the widths never hold the
    // same item loose at once.
    const [moved, where] = info.project.name === "desktop" ? [strike, `On ${plan}`] : [rumour, `Waiting for ${plan}`]
    await moved.locator("select").selectOption({label: "Loose"})
    await expect(moved.locator(".yours-item__place")).toHaveText("Loose")
    await press(moved.locator('[id$="-undo"]'))
    await expect(moved.locator(".yours-item__place")).toHaveText(where)

    // Remove, and Undo.
    await press(rumour.locator('[id$="-remove"]'))
    await expect(rumour).toHaveAttribute("data-state", "removed")
    await expect(rumour.locator('[id$="-state"]')).toHaveText("Removed")
    await press(rumour.locator('[id$="-undo"]'))
    await expect(rumour).toHaveAttribute("data-state", "kept")
    await expect(rumour.locator(".yours-item__place")).toHaveText(`Waiting for ${plan}`)
    await expect(page.locator("#yours-notice")).toHaveCount(0)

    // A chain the person makes in another tab is offered under Move without a reload.
    const fund = `Harbour fund ${info.project.name}`
    const other = await page.context().newPage()
    await other.goto("/app/chains")
    await opened(other)
    await press(other.locator("#chain-manual-entry summary"))
    await other.locator("#chain-new-title-field").fill(fund)
    await other.locator("#chain-new-claim").fill(`The harbour fund paid the crews, ${info.project.name}.`)
    await press(other.locator("#chain-new-form button[type=submit]"))
    await expect(other).toHaveURL(/\/app\/chains\/[0-9a-f-]{36}\/edit$/)
    await other.close()
    await expect(strike.locator("select option", {hasText: fund})).toHaveCount(1)

    // The Edition: the same day, in columns, steered the same way.
    await press(page.locator("#yours-switch label", {hasText: "Edition"}))
    await expect(page).toHaveURL(/\/yours\?view=edition$/)
    await expect(page.locator('#yours-size input[value="day"]')).toBeChecked()
    await expect(page.locator(`#yours-edition-fact #${await strike.getAttribute("id")}`)).toBeVisible()
    await expect(page.locator(`#yours-edition-hype #${await rumour.getAttribute("id")}`)).toBeVisible()
    // The strike is one card, with a row for each width's chain it is kept for.
    await expect(page.locator("#yours-edition-fact li.yours-item", {has: strike}).locator("li.yours-keep")).toHaveCount(2)
    await press(rumour.locator('[id$="-approve"]'))
    await expect(rumour).toHaveAttribute("data-state", "approved")
    await press(rumour.locator('[id$="-undo"]'))
    await expect(rumour).toHaveAttribute("data-state", "kept")

    // The chain folds open in place, the strike's node marked as placed today.
    const tile = page.locator("#yours-chains button", {hasText: plan})
    await press(tile)
    await expect(tile).toHaveAttribute("aria-expanded", "true")
    const open = page.locator("#yours-chains-open")
    // By its title: the Daily Signals walk may route a Signal onto this chain today too.
    await expect(
      open.locator(".edition-node[data-placed]", {hasText: "Dock workers strike at the north harbour"}),
    ).toHaveCount(1)
    await press(open.locator("#yours-chains-open-close"))
    await expect(open).toHaveCount(0)

    // Fold hides the placed strike, which is on its chain; Unfold shows it again.
    await press(page.locator("#yours-fold"))
    await expect(strike).toHaveCount(0)
    await press(page.locator("#yours-fold"))
    await expect(strike).toBeVisible()
    await problems.expect()
  })
})

test("A visitor is asked to sign in, and the Public feed leads", async ({page}) => {
  const problems = watch(page)
  await page.goto("/yours")
  await opened(page)
  await expect(page.locator("#yours-signed-out")).toBeVisible()
  await expect(page.locator("#yours-counts, #yours-agents")).toHaveCount(0)
  await expect(page.locator("#shell-tabs a")).toHaveText(["Feed", "Private Lake", "Public Lake", "Data Inventory"])
  await expect(page.locator(".page-links")).toHaveCount(0)
  const preview = page.locator("#yours-signed-out")
  await expect(preview.getByRole("link", {name: "Input Lake"})).toHaveAttribute("href", "/lake")
  await expect(preview.getByRole("link", {name: "Public feed"})).toHaveAttribute("href", "/feed")
  await expect(preview.getByRole("button", {name: "Sign in"})).toHaveAttribute("data-account-target", "sign-in")
  await problems.expect()
})
