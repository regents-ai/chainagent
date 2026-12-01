import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

test.use({launchOptions: {args: ["--enable-unsafe-webgpu", "--enable-gpu"]}, reducedMotion: "reduce"})

const stage = (page: Page) => page.locator("#home-observatory")

// Read pixels from the composed frame. WebGPU owns the real canvas's drawing context.
async function luminance(canvas: Locator) {
  const png = await canvas.screenshot()
  return canvas.evaluate(async (_, encoded) => {
    const bytes = Uint8Array.from(atob(encoded), c => c.charCodeAt(0))
    const picture = await createImageBitmap(new Blob([bytes], {type: "image/png"}))
    const context = new OffscreenCanvas(32, 32).getContext("2d")!
    context.drawImage(picture, 0, 0, 32, 32)
    picture.close()
    const {data} = context.getImageData(0, 0, 32, 32)
    let sum = 0
    for (let i = 0; i < data.length; i += 4) sum += data[i]! * 0.2126 + data[i + 1]! * 0.7152 + data[i + 2]! * 0.0722
    return sum / (32 * 32 * 255)
  }, png.toString("base64"))
}

// Find a pressable solid via the same hover readout a visitor uses. No camera parameters or test-only hit targets.
async function findNode(canvas: Locator, feeder = "") {
  await canvas.scrollIntoViewIfNeeded()
  return canvas.evaluate((element, feeder) => {
    const rect = element.getBoundingClientRect()
    const tag = document.querySelector<HTMLElement>("[data-chain-tag]")!
    const titles = [...document.querySelectorAll<HTMLElement>("#home-workbench [phx-click=toggle_node]")]
      .map(row => ({id: row.getAttribute("phx-value-id")!, title: row.querySelector(".home-wb__row-title")!.textContent!.trim()}))
    for (let y = Math.max(2, rect.top + 2); y < Math.min(innerHeight, rect.bottom) - 2; y += 6) {
      for (let x = Math.max(2, rect.left + 2); x < Math.min(innerWidth, rect.right) - 2; x += 6) {
        if (document.elementFromPoint(x, y) !== element) continue
        element.dispatchEvent(new PointerEvent("pointermove", {clientX: x, clientY: y, pointerType: "mouse"}))
        if (feeder) {
          const chip = document.querySelector(`[data-chain-id="${feeder}"][data-hovered-chain="true"]`)
          if (chip && !tag.hidden) return {id: feeder, title: tag.textContent!, x, y}
          continue
        }
        const hit = !tag.hidden && titles.find(node => tag.textContent!.includes(node.title))
        if (hit) return {...hit, x, y}
      }
    }
    throw new Error("No projected node showed its workbench title")
  }, feeder)
}

for (const width of [1280, 1440]) {
  test(`the whole seeded workbench fits below the observatory at ${width} × 900`, async ({page, isMobile}) => {
    test.skip(isMobile, "desktop composition")
    await page.setViewportSize({width, height: 900})
    await page.goto("/")
    await page.evaluate(() => document.fonts.ready)
    const hero = page.locator(".home-hero")
    const workshop = hero.locator("#home-workbench")
    const field = (await hero.locator(".home-instrument").boundingBox())!
    const bench = (await workshop.boundingBox())!
    expect(bench.y).toBeGreaterThanOrEqual(field.y + field.height)
    for (const selector of ["#home-title", ".home-hero__actions", "#home-observatory", ".home-wb__item", "#home-wb-composer", "#home-wb-feeders", "#home-wb-conclusion"]) {
      for (const element of await hero.locator(selector).all()) {
        await expect(element).toBeInViewport({ratio: 1})
      }
    }
    expect(bench.y + bench.height).toBeLessThanOrEqual(900)
  })
}

for (const width of [390, 320]) {
  test(`the feeders and conclusion stay inside the page at ${width}px`, async ({page}) => {
    await page.setViewportSize({width, height: 844})
    await page.goto("/")
    await page.evaluate(() => document.fonts.ready)
    expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBe(0)
    const chips = page.locator("#home-wb-feeders button")
    expect((await chips.nth(0).boundingBox())!.y).toEqual((await chips.nth(1).boundingBox())!.y)
    for (const item of await page.locator("#home-wb-feeders button, #home-wb-conclusion").all()) {
      const box = (await item.boundingBox())!
      expect(box.x).toBeGreaterThanOrEqual(0)
      expect(box.x + box.width).toBeLessThanOrEqual(width)
    }
  })
}

test("both feeding chains can be inspected at the chip and toggled from their stations", async ({page}) => {
  await page.goto("/")
  const root = stage(page)
  await expect(root).toHaveAttribute("data-chain-ready", "true")
  for (const [id, title, score, sign] of [["macro", "Macro & ETF Flows", "62", "-1"], ["drag", "Rates & Unlock Drag", "84", "1"]] as const) {
    const chip = page.locator(`#home-wb-feeders [data-chain-id="${id}"]`)
    await chip.focus()
    await expect(root.locator("[data-chain-tag]")).toContainText(title)
    const canvas = root.locator("canvas")
    const hit = await findNode(canvas, id)
    await expect(chip).toHaveAttribute("data-hovered-chain", "true")
    await page.mouse.click(hit.x, hit.y)
    await expect(chip).toHaveAttribute("aria-pressed", "false")
    await expect(root).toHaveAttribute("data-terminal-effect", sign)
    await expect(page.getByRole("meter", {name: "Conviction"})).toHaveAttribute("aria-valuenow", score)
    await chip.click()
    await expect(chip).toHaveAttribute("aria-pressed", "true")
    await expect(root).toHaveAttribute("data-terminal-effect", "1")
  }
})

test("a node pressed after an orbit changes the workbench and survives reset and theme changes", async ({page, hasTouch}) => {
  const problems = watch(page)
  const errors: string[] = []
  page.on("console", message => {
    if (message.type() === "error" || /VGPU-|GPUValidationError/.test(message.text())) errors.push(message.text())
  })
  await page.emulateMedia({colorScheme: "dark"})
  await page.goto("/")
  const root = stage(page)
  await expect(root).toBeInViewport()
  await expect(page.locator(".home-surfaces .home-install")).not.toBeInViewport()
  const canvas = root.locator("canvas[data-chain-canvas]")
  await canvas.scrollIntoViewIfNeeded()
  await expect(root).toHaveAttribute("data-chain-ready", "true", {timeout: 20_000})
  await expect(canvas).toHaveCSS("opacity", "1")
  const dark = await luminance(canvas)

  const box = (await canvas.boundingBox())!
  const x = box.x + box.width * 0.5
  const y = box.y + box.height * 0.5
  await page.mouse.move(x, y)
  await page.mouse.down()
  await page.mouse.move(x + box.width * 0.12, y + 10, {steps: 8})
  await page.mouse.up()
  await expect(page.locator("#home-wb-reset")).toHaveCount(0)

  const node = await findNode(canvas)
  const row = page.locator(`#home-wb-node-${node.id}`)
  const button = row.locator("button.home-wb__row-btn")
  await expect(row).toHaveAttribute("data-hovered", "true")
  const included = (await button.getAttribute("aria-pressed")) === "true"
  if (hasTouch) await page.touchscreen.tap(node.x, node.y)
  else await page.mouse.click(node.x, node.y)
  await expect(button).toHaveAttribute("aria-pressed", String(!included))
  await expect(row).toHaveAttribute("data-just-toggled", "true")
  await expect(page.locator("#home-wb-delta")).toContainText(included ? "Subtracted" : "Added")

  await page.locator("#home-wb-reset").click()
  await expect(button).toHaveAttribute("aria-pressed", String(included))
  await expect(root).toHaveAttribute("data-chain-ready", "true")
  await canvas.scrollIntoViewIfNeeded()
  await page.emulateMedia({colorScheme: "light"})
  await expect.poll(() => luminance(canvas)).toBeGreaterThan(dark + 0.12)

  // An explicit page preference takes precedence even while the device stays in daylight.
  await page.evaluate(() => { document.documentElement.dataset.theme = "dark" })
  await expect.poll(() => luminance(canvas)).toBeLessThan(dark + 0.1)
  await problems.expect()
  expect(errors).toEqual([])
})

test.describe("with motion enabled", () => {
  test.use({reducedMotion: "no-preference"})

  test("the seeded chain responds to workbench edits without page errors", async ({page}) => {
    const problems = watch(page)
    await page.emulateMedia({colorScheme: "dark"})
    await page.goto("/")
    const root = stage(page)
    await expect(root).toHaveAttribute("data-chain-ready", "true", {timeout: 20_000})
    await expect(page.getByRole("button", {name: /^(Public|ALPHA|BETA)$/})).toHaveCount(0)
    await expect(page.getByRole("tab", {name: /^(Public|ALPHA|BETA)$/})).toHaveCount(0)
    const frontier = page.locator("#home-frontier")
    const hype = page.locator("#home-wb-node-eth-n3 .home-wb__row-btn")
    const prior = page.locator("#home-wb-node-alpha-n5 .home-wb__row-btn")
    await expect(frontier).toContainText("+2")
    await expect(frontier).toContainText("−1")
    await prior.focus()
    await expect(root.locator("[data-chain-tag]")).toContainText("Custody inflows")
    await hype.hover()
    await expect(root.locator("[data-chain-tag]")).toContainText("social buzz")
    await prior.click()
    await expect(page.locator("#home-wb-node-alpha-n5")).toHaveAttribute("data-just-toggled", "true")
    await expect(page.locator("#home-wb-delta")).toContainText("Subtracted Prior")
    await expect(frontier).toContainText("−1")
    await hype.click()
    await expect(hype).toHaveAttribute("aria-pressed", "true")
    await expect(frontier).toContainText("−2")

    const composer = page.locator("#home-wb-composer")
    await composer.getByRole("combobox", {name: "Node type"}).selectOption("risk")
    await composer.getByRole("textbox").fill("Custody delay")
    await composer.getByRole("button", {name: "Add", exact: true}).click()
    await expect(frontier).toContainText("−2")
    await expect(page.locator("#home-field-status")).toContainText("6")
    await page.getByRole("button", {name: "Remove custom node: Custody delay"}).click()
    await expect(page.locator("#home-field-status")).toContainText("5")
    await page.locator("#home-wb-reset").click()
    await expect(prior).toHaveAttribute("aria-pressed", "true")
    await expect(hype).toHaveAttribute("aria-pressed", "false")
    await expect(frontier).toContainText("+2")
    await expect(root).toHaveAttribute("data-chain-ready", "true")
    await problems.expect()
  })
})

test.describe("without JavaScript", () => {
  test.use({javaScriptEnabled: false})

  test("the isometric chain remains visible above the workbench", async ({page}) => {
    await page.goto("/")
    const drawing = stage(page).locator('svg[aria-hidden="true"]').first()
    await expect(drawing).toBeVisible()
    await expect(stage(page).locator("canvas")).toHaveCSS("opacity", "0")
    await expect(drawing.locator("[data-station]")).toHaveCount(15)
    await expect(drawing.locator("[data-feeder-lane] path")).toHaveCount(6)
    await expect(drawing.locator(".chain-field__feed[data-lane='1'], .chain-field__feed[data-lane='2']")).toHaveCount(10)
    await expect(page.locator("#home-wb-conclusion")).toContainText("Constructive thesis tempered by unlock drag")

    await page.locator('#home-intake a[href="/lake?label=signal"]').click()
    await expect(page.locator('#lake-label input[value="signal"]')).toBeChecked()
    await expect(page.locator('#lake-size input[value="day"]')).toBeChecked()
  })
})
