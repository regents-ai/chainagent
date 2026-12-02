import type {Page} from "@playwright/test"
import {expect, test} from "./support/test"
import {watch} from "./support/person"

// Pressing on the agent harbour's sea (/animations/harbour), in each theme, at 1280
// wide and on the touch phone at 390. The sea is drawn with WebGPU, which headless
// Chromium on the Mac draws once it is turned on, here and only here; what the
// drawing looks like is not checked. A calm harbour (less motion) holds its ships
// still between moves, so the walk can find one: it runs the pointer over the sea,
// as a mouse would, noting where the harbour names a ship or offers an island,
// then presses those spots as the person would, with a click or a tap.
test.use({reducedMotion: "reduce", launchOptions: {args: ["--enable-unsafe-webgpu", "--enable-gpu"]}})

type Spot = {name: string; at: [number, number]}

const islands = ["inn", "forge", "castle"]

// Each ship the pointer named, by its agent's name, and each island it offered, by
// its page; each with the middle of the spots where it did. The pointer runs over
// the whole sea, or rests on the one spot given.
function overTheSea(page: Page, only?: [number, number]) {
  return page.getByRole("img", {name: "The agent harbour"}).evaluate((root, only) => {
    const box = root.getBoundingClientRect()
    const spots: [number, number][] = only ? [only] : []
    if (!only) {
      for (let y = box.top + 2; y < box.bottom - 2; y += 3) {
        for (let x = box.left + 2; x < box.right - 2; x += 3) spots.push([x, y])
      }
    }
    const hits = {ship: new Map<string, [number, number][]>(), island: new Map<string, [number, number][]>()}
    for (const [x, y] of spots) {
      const canvas = document.elementFromPoint(x, y)
      if (!(canvas instanceof HTMLCanvasElement)) continue
      const stage = canvas.parentElement!
      canvas.dispatchEvent(new PointerEvent("pointermove", {bubbles: true, pointerType: "mouse", clientX: x, clientY: y}))
      const shown = [...stage.children].find(child => child !== canvas && !(child as HTMLElement).hidden)
      stage.dispatchEvent(new PointerEvent("pointerleave", {pointerType: "mouse"}))
      if (!shown) continue
      const [kind, name] =
        shown instanceof HTMLAnchorElement
          ? (["island", new URL(shown.href).pathname.split("/").pop()!] as const)
          : (["ship", shown.textContent!] as const)
      hits[kind].set(name, [...(hits[kind].get(name) ?? []), [x, y]])
    }
    const middles = (found: Map<string, [number, number][]>) =>
      [...found].map(([name, spots]) => ({name, at: spots[Math.floor(spots.length / 2)]}))
    return {ships: middles(hits.ship), islands: middles(hits.island)}
  }, only) as Promise<{ships: Spot[]; islands: Spot[]}>
}

for (const colorScheme of ["light", "dark"] as const) {
  test.describe(`${colorScheme} theme`, () => {
    test.use({colorScheme})

    test("pressing a ship opens its agent's card, and pressing an island opens its page", async ({
      page,
      hasTouch,
    }) => {
      test.setTimeout(120_000)
      const press = ([x, y]: [number, number]) => (hasTouch ? page.touchscreen.tap(x, y) : page.mouse.click(x, y))
      const problems = watch(page)
      await page.goto("/animations/harbour")
      await expect(page.getByRole("img", {name: "The agent harbour"})).toHaveAttribute("data-harbour-ready", "true", {
        timeout: 15_000,
      })

      // The islands stay where they are. A ship stays until its agent sails on, and
      // one agent does every 7 seconds, which running the pointer over the whole sea
      // can outlast on a busy machine. So a ship found there is looked for again on
      // its own spot, which takes a moment, and the first still there is pressed;
      // when every one has sailed on, the sea is run over again.
      let sea!: Awaited<ReturnType<typeof overTheSea>>
      let ship!: Spot
      await expect(async () => {
        sea = await overTheSea(page)
        expect(sea.ships.length, "ships the pointer named").toBeGreaterThan(0)
        for (const found of sea.ships) {
          const [there] = (await overTheSea(page, found.at)).ships
          if (there?.name !== found.name) continue
          await press(found.at)
          await expect(page.getByRole("dialog", {name: found.name})).toBeVisible()
          ship = found
          return
        }
        throw new Error("every ship the pointer named had sailed on")
      }).toPass({timeout: 90_000})
      expect(sea.islands.map(island => island.name).sort()).toEqual([...islands].sort())

      const card = page.getByRole("dialog", {name: ship.name})
      await expect(page).toHaveURL(new RegExp(`\\?agent=${ship.name.toLowerCase()}$`))
      await page.keyboard.press("Escape")
      await expect(card).toBeHidden()
      await expect(page).toHaveURL(/\/animations\/harbour$/)

      await press(sea.islands.find(island => island.name === "forge")!.at)
      await expect(page).toHaveURL(/\/animations\/harbour\/forge$/)
      await expect(page.getByRole("heading", {level: 1})).toHaveText("Forge")
      await problems.expect()
    })
  })
}
