import type {Page, Request} from "@playwright/test"
import {expect, test} from "./support/test"
import {withPageTools} from "./support/page_tools"

// A signed tool sends only from the site's own address (its agent-request-origin),
// which is localhost in development; the rest of the walk opens 127.0.0.1.
test.use({baseURL: `http://localhost:${process.env.CHAINAGENT_WALK_PORT}`})

type Signer = "none" | "signs" | "refuses"

const proof = {
  "x-siwa-signature": "sig1=:c2ln:",
  "x-siwa-signature-input": "sig1=(\"@method\");created=1",
  "x-siwa-receipt": "receipt",
  "x-key-id": "0x2222222222222222222222222222222222222222",
  "x-timestamp": "1",
  "x-agent-wallet-address": "0x2222222222222222222222222222222222222222",
  "x-agent-chain-id": "8453",
  "content-digest": "sha-256=:ZGlnZXN0:",
}

async function open(page: Page, signer: Signer) {
  await page.addInitScript(withPageTools)
  await page.addInitScript(([signer, proof]) => {
    const asked: unknown[] = []
    ;(window as unknown as {signerAsked: unknown[]}).signerAsked = asked
    if (signer === "signs") {
      Object.assign(window, {regentsSign: async (request: unknown) => (asked.push(request), {headers: proof})})
    } else if (signer === "refuses") {
      Object.assign(window, {regentsSign: async (request: unknown) => (asked.push(request), {
        error: {code: "call_mismatch", message: "This is not the call your agent made.", hint: "Call the tool again."},
      })})
    }
  }, [signer, proof] as const)
  await page.goto("/")
  await expect(page.locator("html[data-webmcp-status='connected']")).toBeAttached()
}

const call = (page: Page, name: string, input: unknown) =>
  page.evaluate(([name, input]) => {
    const tools = (window as unknown as {pageTools: Map<string, {execute: Function}>}).pageTools
    return tools.get(name)!.execute(input, {})
  }, [name, input] as const)

const toApi = (page: Page) => {
  const sent: Request[] = []
  page.on("request", request => { if (new URL(request.url()).pathname.startsWith("/api/")) sent.push(request) })
  return sent
}

const point = {
  chain: "66da5ae7-2c55-4be3-bf36-16a19fd01dcc",
  title: "Peak load reached the reserve threshold",
  expected_revision: 2,
  operation_id: "6f1c1f43-4b8a-4d3b-9d2f-0c6a2b7e9a10",
}

test("the linked catalog describes every registered tool and a signed tool lists only its own input", async ({page}) => {
  await open(page, "none")
  const tools = await page.evaluate(() => {
    type Tool = {name: string; title: string; description: string; inputSchema: {properties: object}; annotations: object}
    const {pageTools} = window as unknown as {pageTools: Map<string, Tool>}
    return [...pageTools.values()].map(({name, title, description, inputSchema, annotations}) =>
      ({name, title, description, inputSchema, annotations}))
  })
  const href = await page.locator('head link[rel="describedby"][type="application/json"]').getAttribute("href")
  expect(href).toBe("/capabilities.json")
  const catalog = await page.request.get(href!)
  expect(catalog.ok()).toBe(true)
  expect((await catalog.json()).webmcp).toEqual(tools)
  expect(tools).toHaveLength(75)
  expect(tools.map(tool => tool.name).filter(name =>
    !/^(chains_|takes_|stream_|follows_|lake_|keeps_|sources_|markets_|buzz_|strategies_run$|portfolios_performance$)/.test(name))).toEqual([])
  expect(Object.keys(tools.find(tool => tool.name === "chains_add_point")!.inputSchema.properties).sort()).toEqual(["chain", "comment", "event_on", "expected_revision", "importance", "operation_id", "reason", "title"])
})

test("with no agent signer a signed tool sends nothing and says how to get one", async ({page}) => {
  await open(page, "none")
  const sent = toApi(page)
  const answer = await call(page, "chains_add_point", point)
  expect(answer).toMatchObject({ok: false, error: {code: "agent_auth_required"}})
  expect((answer as {error: {hint: string}}).error.hint).toContain("/auth.md")
  expect(sent).toEqual([])
})

test("a signer's refusal is the tool's answer, and nothing is sent", async ({page}) => {
  await open(page, "refuses")
  const sent = toApi(page)
  const answer = await call(page, "chains_add_point", point)
  expect(answer).toEqual({ok: false, error: {code: "call_mismatch", message: "This is not the call your agent made.", hint: "Call the tool again."}})
  expect(sent).toEqual([])
})

test("the page sends exactly the request the signer signed, with its proof and no cookie", async ({page, baseURL}) => {
  await open(page, "signs")
  const sent = toApi(page)
  await call(page, "chains_add_point", point)

  const asked = await page.evaluate(() => (window as unknown as {signerAsked: Array<Record<string, string>>}).signerAsked)
  expect(asked).toHaveLength(1)
  const [signed] = asked
  expect(signed).toMatchObject({operation: "chains_add_point", audience: "chainagent", origin: new URL(baseURL!).origin, method: "POST", path: `/api/v1/chains/${point.chain}/points`})
  expect(JSON.parse(signed.body)).toEqual({title: point.title, expected_revision: point.expected_revision, operation_id: point.operation_id})

  expect(sent).toHaveLength(1)
  const [request] = sent
  expect(request.method()).toBe("POST")
  expect(new URL(request.url()).pathname).toBe(signed.path)
  expect(request.postData()).toBe(signed.body)
  const headers = await request.allHeaders()
  for (const [name, value] of Object.entries(proof)) expect(headers[name]).toBe(value)
  expect(headers.cookie).toBeUndefined()

  // An input the tool does not take is refused before the signer is asked.
  const refused = await call(page, "chains_add_point", {...point, colour: "blue"})
  expect(refused).toMatchObject({ok: false, error: {code: "invalid_request"}})
  expect(await page.evaluate(() => (window as unknown as {signerAsked: unknown[]}).signerAsked.length)).toBe(1)
  expect(sent).toHaveLength(1)
})

test("public browser WebMCP tools including stream_heartbeat return a valid digest or structured error", async ({page}) => {
  await open(page, "none")

  const chains = await call(page, "chains_list", {limit: 1})
  expect(chains).toMatchObject({ok: true, status: 200})

  const lake = await call(page, "lake_list", {limit: 1})
  expect(lake).toMatchObject({ok: true, status: 200})

  const heartbeat = await call(page, "stream_heartbeat", {limit: 1})
  expect(heartbeat).toMatchObject({
    ok: true,
    status: 200,
    data: {protocol: "chainagent.heartbeat.v1"},
  })

  // Invalid inputs return a structured error instead of throwing UnknownError.
  const invalid = await call(page, "stream_heartbeat", {limit: "bad"})
  expect(invalid).toMatchObject({ok: false, error: {code: "invalid_input"}})
})
