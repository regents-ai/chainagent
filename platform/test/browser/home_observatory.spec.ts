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
async function findNode(canvas: Locator) {
  await canvas.scrollIntoViewIfNeeded()
  return canvas.evaluate(element => {
    const rect = element.getBoundingClientRect()
    const tag = document.querySelector<HTMLElement>("[data-chain-tag]")!
    const titles = [...document.querySelectorAll<HTMLElement>("#home-workbench [phx-click=toggle_node]")]
      .map(row => ({id: row.getAttribute("phx-value-id")!, title: row.querySelector(".home-wb__row-title")!.textContent!.trim()}))
    for (let y = Math.max(2, rect.top + 2); y < Math.min(innerHeight, rect.bottom) - 2; y += 6) {
      for (let x = Math.max(2, rect.left + 2); x < Math.min(innerWidth, rect.right) - 2; x += 6) {
        if (document.elementFromPoint(x, y) !== element) continue
        element.dispatchEvent(new PointerEvent("pointermove", {clientX: x, clientY: y, pointerType: "mouse"}))
        const hit = !tag.hidden && titles.find(node => tag.textContent!.includes(node.title))
        if (hit) return {...hit, x, y}
      }
    }
    throw new Error("No projected node showed its workbench title")
  })
}

test("a node pressed after an orbit changes the workbench and survives a perspective and theme change", async ({page, hasTouch}) => {
  const problems = watch(page)
  const errors: string[] = []
  page.on("console", message => {
    if (message.type() === "error" || /VGPU-|GPUValidationError/.test(message.text())) errors.push(message.text())
  })
  await page.emulateMedia({colorScheme: "dark"})
  await page.goto("/")
  const root = stage(page)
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
  const button = page.locator(`#home-wb-node-${node.id} button.home-wb__row-btn`)
  const included = await button.getAttribute("aria-pressed")
  if (hasTouch) await page.touchscreen.tap(node.x, node.y)
  else await page.mouse.click(node.x, node.y)
  await expect(button).toHaveAttribute("aria-pressed", String(included !== "true"))

  await page.locator("#home-wb-tab-beta").click()
  await expect(root).toHaveAttribute("data-perspective", "beta")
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

  test("switching perspectives updates counters and observatory without page errors", async ({page}) => {
    const problems = watch(page)
    await page.emulateMedia({colorScheme: "dark"})
    await page.goto("/")
    const root = stage(page)
    await expect(root).toHaveAttribute("data-chain-ready", "true", {timeout: 20_000})
    await page.locator("#home-wb-tab-beta").click()
    await expect(root).toHaveAttribute("data-perspective", "beta")
    await expect(page.locator("#home-frontier")).toContainText("−2")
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
    expect(await drawing.locator("path, polygon").count()).toBeGreaterThan(4)
    await expect(page.locator("#home-wb-conclusion")).toContainText("Reflexive breakout")

    await page.locator('#home-intake a[href="/lake?label=signal"]').click()
    await expect(page.locator('#lake-label input[value="signal"]')).toBeChecked()
    await expect(page.locator('#lake-size input[value="day"]')).toBeChecked()
  })
})
