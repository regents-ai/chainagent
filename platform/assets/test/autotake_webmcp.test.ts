// Invariant: every signed Autotake V2 WebMCP tool in priv/tool_manifest.json
// passes regent_agent_access's bounded JSON Schema validator and prepares the
// exact signed request, including nested DSL objects on strategies_run.
import {afterEach, expect, it, vi} from "vitest"
import manifest from "../../priv/tool_manifest.json" with {type: "json"}
import {signedTools, type PreparedRequest, type SignedOperation} from "../vendor/regent_agent_access/signed_tools"

const ORIGIN = "https://chainagent.regents.sh"
const UUID_A = "11111111-1111-4111-8111-111111111111"
const UUID_B = "22222222-2222-4222-8222-222222222222"

afterEach(() => {
  delete (globalThis as {regentsSign?: unknown}).regentsSign
  vi.restoreAllMocks()
})

function setupTransport() {
  const prepared: PreparedRequest[] = []
  ;(globalThis as {regentsSign?: unknown}).regentsSign = async (req: PreparedRequest) => {
    prepared.push(req)
    return {
      headers: {
        "x-siwa-signature": "sig",
        "x-siwa-signature-input": "input",
        "x-siwa-receipt": "receipt",
        "x-key-id": "key",
        "x-timestamp": "2026-11-29T00:00:00Z",
        "x-agent-wallet-address": "0x1111111111111111111111111111111111111111",
        "x-agent-chain-id": "8453",
        ...(req.body !== undefined ? {"content-digest": "sha-256=:abc:"} : {}),
      },
    }
  }
  vi.stubGlobal("fetch", vi.fn(async () => new Response(JSON.stringify({ok: true}), {status: 200})))
  const transport = signedTools({
    origin: ORIGIN,
    trustedOrigins: [ORIGIN],
    audience: manifest.audience,
    proofHeaders: manifest.proof_headers,
    requestHeaders: tool => ({"x-regent-client": `webmcp/${tool}`}),
    operations: manifest.tools.filter(t => t.authentication === "siwa_per_request") as unknown as SignedOperation[],
  })
  return {transport, prepared}
}

it("prepares strategies_run with nested params, rebalance, and risk_limits through signedTools", async () => {
  const {transport, prepared} = setupTransport()

  await transport.execute("strategies_run", {
    take_id: UUID_A,
    name: "ETH 60d Momentum",
    type: "momentum",
    universe: ["ETH-USD"],
    rebalance: {cadence: "biweekly"},
    params: {lookback_days: 14, entry_z: 0.5, exit_z: -0.25},
    risk_limits: {max_drawdown_pct: 12},
    fees: 0.001,
    slippage: 0.0005,
    days: 60,
    sandbox: true,
    operation_id: UUID_B,
  })

  expect(prepared).toHaveLength(1)
  expect(prepared[0].method).toBe("POST")
  expect(prepared[0].path).toBe("/api/v1/strategies")
  expect(JSON.parse(prepared[0].body ?? "{}")).toMatchObject({
    take_id: UUID_A,
    type: "momentum",
    rebalance: {cadence: "biweekly"},
    params: {lookback_days: 14, entry_z: 0.5},
    risk_limits: {max_drawdown_pct: 12},
    operation_id: UUID_B,
  })
})

it("prepares takes_mine, takes_create, takes_fork, takes_publish, and buzz_post through signedTools", async () => {
  const {transport, prepared} = setupTransport()

  await transport.execute("takes_mine", {limit: 20})
  await transport.execute("takes_create", {
    title: "ETH to hit $5k",
    description: "L2 settlement demand and spot flows.",
    forecast_confidence: 74,
    operation_id: UUID_A,
  })
  await transport.execute("takes_fork", {id: UUID_A, title: "ETH Fork", operation_id: UUID_B})
  await transport.execute("takes_publish", {id: UUID_A})
  await transport.execute("buzz_post", {
    take_id: UUID_A,
    kind: "critique",
    content: "@ALPHA testing WebMCP schema.",
    operation_id: UUID_B,
  })

  expect(prepared.map(r => `${r.method} ${r.path}`)).toEqual([
    "POST /api/v1/takes/mine",
    "POST /api/v1/takes",
    `POST /api/v1/takes/${UUID_A}/fork`,
    `POST /api/v1/takes/${UUID_A}/publish`,
    "POST /api/v1/buzz",
  ])
})
