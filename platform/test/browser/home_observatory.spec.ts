import type {Locator, Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

test.use({launchOptions: {args: ["--enable-unsafe-webgpu", "--enable-gpu"]}, reducedMotion: "no-preference"})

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

// Find a pressable node (a ring or a series' line) via the same hover readout a visitor uses. No camera parameters or test-only hit targets.
async function findNode(canvas: Locator, feeder = "") {
  await canvas.scrollIntoViewIfNeeded()
  return canvas.evaluate((element, feeder) => {
    const rect = element.getBoundingClientRect()
    const tag = document.querySelector<HTMLElement>("[data-chain-tag]")!
    const root = element.closest<HTMLElement>("#home-observatory")!
    const scene: {chains: {id: string; lane: number}[]; nodes: {id: string; title: string; kind: string; lane: number}[]} =
      JSON.parse(root.dataset.scene!)
    const lane = scene.chains.find(chain => chain.id === feeder)?.lane
    const feederNodes = scene.nodes.filter(node => node.kind !== "output" && node.lane === lane)
    const titles = [...document.querySelectorAll<HTMLElement>("#home-workbench [phx-click=toggle_node]")]
      .map(row => ({id: row.getAttribute("phx-value-id")!, title: row.querySelector(".home-wb__row-title")!.textContent!.trim()}))
    // Whole pixels, as a click reports them, so the press lands where the hover did.
    for (let y = Math.ceil(Math.max(2, rect.top + 2)); y < Math.min(innerHeight, rect.bottom) - 2; y += 6) {
      for (let x = Math.ceil(Math.max(2, rect.left + 2)); x < Math.min(innerWidth, rect.right) - 2; x += 6) {
        if (document.elementFromPoint(x, y) !== element) continue
        element.dispatchEvent(new PointerEvent("pointermove", {clientX: x, clientY: y, pointerType: "mouse"}))
        if (feeder) {
          const chip = document.querySelector(`[data-chain-id="${feeder}"][data-hovered-chain="true"]`)
          const hit = feederNodes.find(node => tag.textContent!.includes(node.title))
          if (chip && hit && !tag.hidden) return {id: hit.id, title: hit.title, x, y}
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
    await expect(hero).toBeInViewport({ratio: 1})
    // A tab's press is the page's own, so it waits for the page to connect.
    await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
    for (const id of ["macro", "drag"]) {
      await workshop.locator(`[data-chain-id="${id}"]`).click()
      await expect(workshop.locator(`#home-wb-node-${id}-1`)).toBeVisible()
      await expect(hero).toBeInViewport({ratio: 1})
      // An event's slider and a series' line take the same slot, so every row is one height.
      const heights = await workshop.locator(".home-wb__item").evaluateAll(rows => rows.map(row => row.getBoundingClientRect().height))
      expect(Math.max(...heights) - Math.min(...heights)).toBeLessThanOrEqual(1)
    }
  })
}

for (const width of [390, 320]) {
  test(`the feeders and conclusion stay inside the page at ${width}px`, async ({page}) => {
    await page.setViewportSize({width, height: 844})
    await page.goto("/")
    await page.evaluate(() => document.fonts.ready)
    expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBe(0)
    const chips = page.locator("#home-wb-feeders button")
    await expect(chips).toHaveCount(3)
    expect((await chips.last().boundingBox())!.y).toEqual((await chips.first().boundingBox())!.y)
    expect((await chips.nth(0).boundingBox())!.y).toEqual((await chips.nth(1).boundingBox())!.y)
    const presses = "#home-wb-feeders button, #home-wb-conclusion, #home-wb-composer :is(input, select, button), .home-wb__row-btn, .home-wb__range"
    for (const item of await page.locator(presses).all()) {
      const box = (await item.boundingBox())!
      expect(box.height).toBeGreaterThanOrEqual(44)
      expect(box.x).toBeGreaterThanOrEqual(0)
      expect(box.x + box.width).toBeLessThanOrEqual(width)
    }
    for (const item of await page.locator(".home-wb__item").all()) {
      const box = (await item.boundingBox())!
      expect(box.x + box.width).toBeLessThanOrEqual(width)
    }
    // The planes' dates never run into each other or out of the picture, and today shows.
    await expect(stage(page)).toHaveAttribute("data-chain-ready", "true", {timeout: 20_000})
    const field = (await stage(page).boundingBox())!
    const dates = await stage(page).locator("[data-plane-label]:visible").evaluateAll(spans => spans.map(span => {
      const {left, right, top, bottom} = span.getBoundingClientRect()
      return {left, right, top, bottom, text: span.textContent!.trim()}
    }))
    expect(dates.length).toBeGreaterThanOrEqual(3)
    expect(dates.at(-1)!.text).toBe("Now")
    dates.forEach((date, i) => {
      expect(date.left).toBeGreaterThanOrEqual(field.x)
      expect(date.right).toBeLessThanOrEqual(field.x + field.width)
      expect(date.top).toBeGreaterThanOrEqual(field.y)
      expect(date.bottom).toBeLessThanOrEqual(field.y + field.height)
      const next = dates[i + 1]
      if (next) expect(date.right).toBeLessThan(next.left)
    })
  })
}

test("a press on either feeder selects its tab and toggles only the picked station", async ({page}) => {
  await page.goto("/")
  const root = stage(page)
  await expect(root).toHaveAttribute("data-chain-ready", "true")
  const score = page.getByRole("meter", {name: "Conviction"})
  for (const [id, title] of [["macro", "Macro & ETF Flows"], ["drag", "Rates & Unlock Drag"]] as const) {
    const chip = page.locator(`#home-wb-feeders [data-chain-id="${id}"]`)
    await chip.focus()
    await expect(root.locator("[data-chain-tag]")).toContainText(title)
    const hit = await findNode(root.locator("canvas"), id)
    // The real pointer comes to rest there, as a visitor's would before a press.
    await page.mouse.move(hit.x, hit.y)
    await expect(chip).toHaveAttribute("data-hovered-chain", "true")
    await page.mouse.click(hit.x, hit.y)
    await expect(chip).toHaveAttribute("aria-selected", "true")
    const row = page.locator(`#home-wb-node-${hit.id} .home-wb__row-btn`)
    await expect(row).toHaveAttribute("aria-pressed", "false")
    await expect(page.locator(".home-wb__row-btn[aria-pressed=true]")).toHaveCount(4)
    const changed = Number(await score.getAttribute("aria-valuenow"))
    expect(id === "macro" ? changed < 74 : changed > 74).toBe(true)
    await row.click()
    await expect(score).toHaveAttribute("aria-valuenow", "74")
    await expect(page.locator(".home-wb__row-btn[aria-pressed=true]")).toHaveCount(5)
  }
})

test("the chain tabs follow arrow keys and each composer adds evidence to its own lane", async ({page}) => {
  await page.goto("/")
  await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
  const core = page.getByRole("tab", {name: /ETH L2/})
  await core.focus()
  const daysAgo = (days: number) => new Date(Date.now() - days * 86_400_000).toISOString().slice(0, 10)
  for (const [label, lane, title, score, on] of [
    ["Macro Flows", 1, "ETF outflows accelerate sharply", 71, daysAgo(0)],
    ["Unlock Drag", 2, "Treasury buybacks ease yield pressure", 77, daysAgo(6)],
  ] as const) {
    await page.keyboard.press("ArrowRight")
    const composer = page.locator("#home-wb-composer")
    const input = composer.getByPlaceholder(`Add to ${label}…`)
    await composer.getByLabel("Date").fill(on)
    await input.fill(title)
    await input.press("Enter")
    await expect(input).toHaveValue("")
    await expect(stage(page).locator(`[data-field-node^=custom-][data-lane="${lane}"]`)).toHaveCount(1)
    await expect(page.locator(`[data-node-id^=custom-] time[datetime="${on}"]`)).toHaveCount(1)
    await expect(page.getByRole("meter")).toHaveAttribute("aria-valuenow", String(score))
    await page.getByRole("button", {name: `Remove custom node: ${title}`}).click()
    await expect(page.getByRole("meter")).toHaveAttribute("aria-valuenow", "74")
    await page.locator('[role=tab][aria-selected=true]').focus()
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
  await expect(page.locator("#home-wb-delta")).toContainText(included ? "Disagreed with" : "Agreed with")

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
  test("dated evidence rests on its plane and pausing holds a stream's chip through a theme change", async ({page}) => {
    await page.goto("/")
    const root = stage(page)
    await root.scrollIntoViewIfNeeded()
    await expect(root).toHaveAttribute("data-chain-ready", "true")
    const scene = JSON.parse((await root.getAttribute("data-scene"))!) as {
      planes: {x: number}[]
      nodes: {kind: string; p: number[]; path?: number[][]}[]
    }
    const events = scene.nodes.filter(node => node.kind === "event")
    const streams = scene.nodes.filter(node => node.kind === "series")
    expect(events.length).toBeGreaterThan(0)
    expect(streams.length).toBeGreaterThan(0)
    // Each event rests on the face of its day's plane, on the side the camera sees.
    for (const event of events) expect(scene.planes.some(plane => event.p[0] > plane.x && event.p[0] - plane.x < 0.5)).toBe(true)
    for (const stream of streams) {
      const path = stream.path!
      expect(path.length).toBeGreaterThanOrEqual(2)
      expect(path.every(point => point[1] === path[0]![1] && point[2] === path[0]![2])).toBe(true)
    }
    await expect(root.locator("[data-time-plane]")).toHaveCount(scene.planes.length)
    const controls = page.locator(".home-instrument__controls")
    await controls.getByRole("button", {name: "Pause motion"}).click()
    const resume = controls.getByRole("button", {name: "Resume motion"})
    await expect(resume).toBeVisible()
    const chip = root.locator("[data-chain-chip]:visible").first()
    await expect(chip).toBeVisible()
    const reading = await chip.innerText()
    await page.emulateMedia({colorScheme: "dark"})
    await expect(chip).toHaveText(reading, {useInnerText: true})
    // A LiveView patch must keep the visitor's playback choice.
    await page.locator("#home-wb-node-alpha-n5 .home-wb__row-btn").click()
    await expect(resume).toBeVisible()
    await resume.focus()
    await page.keyboard.press("Enter")
    await expect(controls.getByRole("button", {name: "Pause motion"})).toBeVisible()
  })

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
    await expect(page.locator("#home-wb-delta")).toContainText("Disagreed with Prior")
    await hype.click()
    await expect(hype).toHaveAttribute("aria-pressed", "true")
    // The latest readings are the frontier: disagreeing with one turns it negative.
    await page.locator("#home-wb-node-eth-n1 .home-wb__row-btn").click()
    await expect(frontier).toContainText("+1")
    await expect(frontier).toContainText("−2")

    const composer = page.locator("#home-wb-composer")
    await composer.getByRole("combobox", {name: "Node type"}).selectOption("risk")
    await composer.getByPlaceholder("Add to ETH Core…").fill("Custody delay")
    await composer.getByRole("button", {name: "Add", exact: true}).click()
    await expect(page.locator("#home-field-status")).toContainText("6")
    await page.getByRole("button", {name: "Remove custom node: Custody delay"}).click()
    await expect(page.locator("#home-field-status")).toContainText("5")
    await page.locator("#home-wb-reset").click()
    await expect(prior).toHaveAttribute("aria-pressed", "true")
    await expect(hype).toHaveAttribute("aria-pressed", "false")
    await expect(frontier).toContainText("+2")

    // An event's Importance moves the conviction and its own number; Reset puts both back.
    const meter = page.getByRole("meter", {name: "Conviction"})
    const slider = page.locator("#home-wb-importance-eth-n4")
    const weight = page.locator("#home-wb-node-eth-n4 .importance__value")
    await expect(meter).toHaveAttribute("aria-valuenow", "74")
    await slider.focus()
    await page.keyboard.press("ArrowRight")
    await page.keyboard.press("ArrowRight")
    await expect(meter).toHaveAttribute("aria-valuenow", "78")
    await expect(weight).toHaveText("5")
    await expect(page.locator("#home-wb-delta")).toContainText("Importance 5")
    await page.locator("#home-wb-reset").click()
    await expect(meter).toHaveAttribute("aria-valuenow", "74")
    await expect(weight).toHaveText("3")
    await expect(slider).toHaveValue("3")
    await expect(root).toHaveAttribute("data-chain-ready", "true")
    await problems.expect()
  })
})

test.describe("with reduced motion", () => {
  test.use({reducedMotion: "reduce"})

  test("the picture stays the still drawing", async ({page}) => {
    await page.goto("/")
    await expect(page.locator("[data-phx-main].phx-connected")).toBeAttached()
    const root = stage(page)
    await expect(root.locator('svg[aria-hidden="true"]').first()).toBeVisible()
    await expect(root.locator("[data-plane-label]:visible").last()).toHaveText("Now")
    await expect(root.locator("canvas")).toHaveCSS("opacity", "0")
    await expect(root).not.toHaveAttribute("data-chain-ready", "true")
  })
})

test.describe("without JavaScript", () => {
  test.use({javaScriptEnabled: false})

  test("the evidence network remains visible above the workbench", async ({page}) => {
    await page.goto("/")
    const drawing = stage(page).locator('svg[aria-hidden="true"]').first()
    await expect(drawing).toBeVisible()
    await expect(stage(page).locator("canvas")).toHaveCSS("opacity", "0")
    // Fifteen Workbench nodes, three outputs and the conclusion; eight of the nodes are
    // series' strands. One plane, with its date, for each day of the window.
    await expect(drawing.locator("[data-field-node]")).toHaveCount(19)
    await expect(drawing.locator(".chain-field__node--output")).toHaveCount(4)
    await expect(drawing.locator("path.chain-field__series")).toHaveCount(8)
    await expect(drawing.locator("path[data-feeder-lane]")).toHaveCount(2)
    await expect(drawing.locator("[data-time-plane]")).toHaveCount(10)
    await expect(stage(page).locator("[data-plane-label]")).toHaveCount(10)
    await expect(stage(page).locator("[data-plane-label]:visible").last()).toHaveText("Now")
    await expect(page.locator("#home-wb-conclusion")).toContainText("Constructive thesis tempered by unlock drag")

    await page.locator('#home-intake a[href="/lake?label=signal"]').click()
    await expect(page.locator('#lake-label input[value="signal"]')).toBeChecked()
    await expect(page.locator('#lake-size input[value="day"]')).toBeChecked()
  })
})
