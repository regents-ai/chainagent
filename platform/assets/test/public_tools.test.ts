// Invariant: every public site WebMCP tool in priv/tool_manifest.json executes
// through public_tools.ts without throwing uncaught TypeErrors (which browser
// WebMCP hosts surface as UnknownError) and always returns either a valid
// response or a structured {ok: false, error: {code, message}} refusal.
import {afterEach, expect, it, vi} from "vitest"
import manifest from "../../priv/tool_manifest.json" with {type: "json"}

type RegisteredTool = {
  name: string
  inputSchema: {properties?: Record<string, {type: string}>; required?: string[]}
  execute: (input: unknown, context?: {signal?: AbortSignal}) => Promise<unknown>
}

async function loadRegisteredTools() {
  const registered = new Map<string, RegisteredTool>()
  const modelContext = {
    registerTool(tool: RegisteredTool) {
      registered.set(tool.name, tool)
      return Promise.resolve()
    },
    getTools() {
      return Promise.resolve([...registered.values()])
    },
  }
  const dataset: Record<string, string> = {}
  vi.stubGlobal("document", {
    modelContext,
    documentElement: {dataset},
    querySelector: () => null,
  })
  vi.stubGlobal("window", {
    location: {origin: "https://chainagent.ai"},
    addEventListener: vi.fn(),
  })
  vi.resetModules()
  const {installPublicTools} = await import("../js/public_tools")
  installPublicTools(modelContext.registerTool as never)
  await Promise.resolve()
  return registered
}

afterEach(() => {
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

it("every tool in priv/tool_manifest.json declares an explicit input_schema.required array", () => {
  const missing = manifest.tools
    .filter(tool => !Array.isArray((tool.input_schema as {required?: unknown}).required))
    .map(tool => tool.name)
  expect(missing).toEqual([])
})

it("executes stream_heartbeat({limit: 1}) cleanly and returns a valid digest instead of throwing", async () => {
  const digest = {
    protocol: "chainagent.heartbeat.v1",
    cursor: "2026-12-08T16:00:00Z",
    has_updates: true,
    recommended_next_poll_seconds: 1800,
    new_signals: [],
  }
  const fetchMock = vi.fn(async () => new Response(JSON.stringify(digest), {status: 200}))
  vi.stubGlobal("fetch", fetchMock)

  const tools = await loadRegisteredTools()
  const heartbeat = tools.get("stream_heartbeat")
  expect(heartbeat).toBeDefined()

  const reply = await heartbeat!.execute({limit: 1}, {})
  expect(reply).toEqual({ok: true, status: 200, data: digest})
  expect(fetchMock).toHaveBeenCalledWith(
    "/api/v1/heartbeat?limit=1",
    expect.objectContaining({credentials: "omit", cache: "no-store"}),
  )

  // Calling with omitted second context argument or bad input returns a structured reply, never throws.
  const withoutContext = await heartbeat!.execute({limit: 1})
  expect(withoutContext).toEqual({ok: true, status: 200, data: digest})

  const badInput = await heartbeat!.execute({limit: "not-a-number"}, {})
  expect(badInput).toMatchObject({ok: false, error: {code: "invalid_input"}})
})

it("every public site WebMCP tool executes with valid minimal input without throwing", async () => {
  const fetchMock = vi.fn(async () => new Response(JSON.stringify({ok: true}), {status: 200}))
  vi.stubGlobal("fetch", fetchMock)

  const tools = await loadRegisteredTools()
  const publicTools = manifest.tools.filter(t => t.scope === "site" && t.authentication === "public")
  expect(publicTools.length).toBeGreaterThan(0)

  for (const entry of publicTools) {
    const tool = tools.get(entry.name)
    expect(tool, `missing registered tool ${entry.name}`).toBeDefined()
    const required = (entry.input_schema as {required?: string[]}).required ?? []
    const properties = entry.input_schema.properties as Record<string, {type: string}>
    const input: Record<string, string | number> = {}
    for (const field of required) {
      input[field] = properties[field]?.type === "integer" ? 1 : "sample-value"
    }
    const reply = await tool!.execute(input, {})
    expect(reply, `tool ${entry.name} failed`).toMatchObject({ok: true, status: 200})
  }
})
