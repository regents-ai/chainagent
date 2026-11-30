import assert from "node:assert/strict";
import test from "node:test";
import {
  formatCategoryLabel,
  formatDataSource,
  formatDateTime,
  formatQuantity,
  formatShortDate,
  formatSignedPct,
  formatSignedUsd,
  formatStrategyLabel,
  formatUsd,
} from "../src/components/format.ts";
import {
  findOnchainStock,
  getSupportedAssetsPayload,
  isOnchainStock,
  truncateAddress,
} from "../src/lib/onchain-stocks.ts";
import {
  alignComparisonPoints,
  clientXToChartIndex,
  computeYBounds,
  sanitizeValuations,
} from "../src/lib/chart-logic.ts";
import {
  buildChartForecastCone,
  formatChronosSignalHeadline,
  getAssetForecast,
  getForecastBundle,
} from "../src/lib/forecasts.ts";
import {
  buildForkedTakeDetail,
  buildWatchReactItems,
  classifyHeadlineText,
  computeChainConclusion,
  computeWhatIfSimulation,
  dedupeBuzzPosts,
  inferAffectedTickers,
  inferNodePolarity,
  normalizeRiskPct,
  parseDemoPersonaParam,
  resolveEffectiveFilter,
  resolveParentTake,
  shellSingleQuoteJson,
} from "../src/lib/sandbox-logic.ts";
import { evaluateSquigglePrior } from "../src/lib/squiggle-prior.ts";
import manifest from "../src/lib/tool-manifest.json" with { type: "json" };
import type {
  AutotakeBuzzPost,
  AutotakePortfolio,
  AutotakeStrategy,
  AutotakeTake,
  ValuationPoint,
} from "../src/lib/types.ts";

function makeTake(overrides: Partial<AutotakeTake> = {}): AutotakeTake {
  return {
    id: "take-1",
    title: "ETH's Q1 Momentum",
    description: "Test take",
    status: "published",
    category: "crypto",
    author_profile_id: "prof-1",
    author_display_name: "ALPHA",
    created_by_agent_id: null,
    parent_take_id: null,
    root_take_id: null,
    forecast_value: ">= $5k",
    forecast_date: "2027-02-28",
    forecast_confidence: 75,
    forecast_resolved_value: null,
    forecast_outcome: "pending",
    version: 1,
    published_at: "2026-11-30T01:56:41Z",
    inserted_at: "2026-11-30T01:56:41Z",
    updated_at: "2026-11-30T01:56:41Z",
    strategy: null,
    portfolio: null,
    evidence: [],
    evidence_count: 0,
    paper_only: true,
    ...overrides,
  };
}

function makeStrategy(
  overrides: Partial<AutotakeStrategy> = {},
): AutotakeStrategy {
  return {
    id: "strat-1",
    take_id: "take-1",
    name: "eth-momentum",
    type: "momentum",
    universe: ["ETH-USD"],
    params: { entry_z: 1.0, exit_z: 0 },
    rebalance: { cadence: "daily" },
    fees: 0.001,
    slippage: 0.0005,
    risk_limits: {},
    schedule_enabled: false,
    dsl_version: 1,
    last_run_at: "2026-11-30T00:00:00Z",
    last_execution_hash: "abc",
    inserted_at: "2026-11-30T00:00:00Z",
    ...overrides,
  };
}

function makePortfolio(
  valuations: ValuationPoint[],
  overrides: Partial<AutotakePortfolio> = {},
): AutotakePortfolio {
  const last = valuations[valuations.length - 1];
  return {
    id: "port-1",
    take_id: "take-1",
    strategy_id: "strat-1",
    mode: "paper",
    paper_only: true,
    starting_cash_usd: 100000,
    cash_usd: 0,
    equity_usd: last?.equity_usd ?? 100000,
    holdings: {},
    total_return_pct: last?.return_pct ?? 0,
    max_drawdown_pct: 2,
    benchmark_return_pct: 1,
    last_execution_id: "exec-1",
    last_update_at: "2026-11-30T00:00:00Z",
    valuations,
    ...overrides,
  };
}

test("headline classifier avoids substring false positives", () => {
  assert.equal(classifyHeadlineText("SEC approves spot ETH ETF filing"), "fact");
  assert.equal(classifyHeadlineText("100x altseason moon thread"), "hype");
  assert.equal(classifyHeadlineText("Second quarter afternoon demand"), "signal");
  assert.equal(classifyHeadlineText("Feedback on L2 blob throughput"), "signal");
});

test("polarity inference avoids substring false positives", () => {
  assert.equal(inferNodePolarity("Viral $15k thread", "hype"), "noise");
  assert.equal(inferNodePolarity("10% drawdown stop", "constraint"), "risk_cap");
  assert.equal(inferNodePolarity("Major exchange hack & outflows", "fact"), "bearish");
  assert.equal(inferNodePolarity("Bank of Japan holds policy", "fact"), "bullish");
  assert.equal(inferNodePolarity("Countdown to mainnet upgrade", "signal"), "bullish");
  assert.equal(inferNodePolarity("Execute weekly DCA", "prior"), "bullish");
});

test("risk_limits normalization supports fractional, integer, string, and invalid values", () => {
  assert.equal(normalizeRiskPct({ max_drawdown_pct: 0.1 }, "max_drawdown_pct", 0.15, 1, 25), 10);
  assert.equal(normalizeRiskPct({ max_drawdown_pct: 10 }, "max_drawdown_pct", 0.15, 1, 25), 10);
  assert.equal(normalizeRiskPct({ max_drawdown_pct: "12%" }, "max_drawdown_pct", 0.15, 1, 25), 12);
  assert.equal(normalizeRiskPct({ max_drawdown_pct: "bad" }, "max_drawdown_pct", 0.15, 1, 25), 15);
  assert.equal(normalizeRiskPct({ max_position_pct: 0.5 }, "max_position_pct", 1, 25, 100), 50);
  assert.equal(normalizeRiskPct({ max_position_pct: 1 }, "max_position_pct", 1, 25, 100), 100);
  assert.equal(normalizeRiskPct({ max_position_pct: 0 }, "max_position_pct", 1, 25, 100), 100);
});

test("What-If simulation avoids 2x leverage, preserves day-0 fee, and handles negative/NaN series", () => {
  const vals: ValuationPoint[] = [
    { date: "2026-10-01", equity_usd: 99850, return_pct: -0.15 },
    { date: "2026-10-02", equity_usd: 110000, return_pct: 10.0 },
    { date: "2026-10-03", equity_usd: 120000, return_pct: 20.0 },
  ];
  const strategy = makeStrategy({ risk_limits: { max_position_pct: 0.5, max_drawdown_pct: 0.1 } });
  const portfolio = makePortfolio(vals);

  // Untouched defaults preserve day-0 entry fee & exact return
  const baseSim = computeWhatIfSimulation({
    takeId: "t-1",
    takeTitle: "O'Malley's ETH Take",
    portfolio,
    strategy,
    exposurePct: 50,
    maxDdPct: 10,
    defaultExposure: 50,
    entryZ: 1.0,
    defaultEntryZ: 1.0,
    slipBps: 5,
    defaultSlipBps: 5,
  });
  assert.ok(baseSim);
  assert.equal(baseSim.points[0].return_pct, -0.15);
  assert.equal(baseSim.finalRet, 20);

  // Dragging 50% -> 100% never produces >= 2x (+40%) leverage
  const maxSim = computeWhatIfSimulation({
    takeId: "t-1",
    takeTitle: "O'Malley's ETH Take",
    portfolio,
    strategy,
    exposurePct: 100,
    maxDdPct: 10,
    defaultExposure: 50,
    entryZ: 1.0,
    defaultEntryZ: 1.0,
    slipBps: 5,
    defaultSlipBps: 5,
  });
  assert.ok(maxSim);
  assert.ok(maxSim.finalRet > 20 && maxSim.finalRet < 32, `unexpected ret ${maxSim.finalRet}`);

  // Single quotes in take title are shell-escaped while inner JSON stays valid
  const match = maxSim.cli.match(/^echo '(.+)' \| regents/);
  assert.ok(match);
  const unescapedJson = match[1].replaceAll("'\\''", "'");
  const parsed = JSON.parse(unescapedJson) as { title: string };
  assert.equal(parsed.title, "O'Malley's ETH Take (What-If)");

  // Forecast-only returns null
  assert.equal(
    computeWhatIfSimulation({
      takeId: "t-f",
      takeTitle: "Forecast",
      portfolio: makePortfolio([]),
      strategy: null,
      exposurePct: 100,
      maxDdPct: 15,
      defaultExposure: 100,
      entryZ: 1.0,
      defaultEntryZ: 1.0,
      slipBps: 5,
      defaultSlipBps: 5,
    }),
    null,
  );

  // Underwater / crash + NaN entries stay finite and halt on maxDdPct
  const crashSim = computeWhatIfSimulation({
    takeId: "t-crash",
    takeTitle: "Crash",
    portfolio: makePortfolio([
      { date: "2026-10-01", equity_usd: 100000, return_pct: 0 },
      { date: "2026-10-02", equity_usd: Number.NaN, return_pct: Number.NaN },
      { date: "2026-10-03", equity_usd: 85000, return_pct: -15 },
      { date: "2026-10-04", equity_usd: 70000, return_pct: -30 },
    ]),
    strategy: makeStrategy({ type: "dca" }),
    exposurePct: 100,
    maxDdPct: 10,
    defaultExposure: 100,
    entryZ: 1.0,
    defaultEntryZ: 1.0,
    slipBps: 10,
    defaultSlipBps: 5,
  });
  assert.ok(crashSim);
  assert.equal(crashSim.halted, true);
  assert.equal(crashSim.finalRet, -15.01);
  assert.ok(Number.isFinite(crashSim.maxDd));
});

test("chart alignment handles partial date overlap, disjoint dates, flat series, and NaN", () => {
  const primary = sanitizeValuations([
    { date: "2026-10-01", equity_usd: 100000, return_pct: 0 },
    { date: "2026-10-02", equity_usd: Number.NaN, return_pct: Number.NaN },
    { date: "2026-10-03", equity_usd: 95000, return_pct: -5 },
  ]);
  assert.equal(primary[1].return_pct, 0);
  assert.equal(primary[2].return_pct, -5);

  const partialParent = sanitizeValuations([
    { date: "2026-10-02", equity_usd: 101000, return_pct: 1 },
    { date: "2026-10-03", equity_usd: 98000, return_pct: -2 },
  ]);
  const alignedDate = alignComparisonPoints(primary, partialParent);
  assert.equal(alignedDate.mode, "date");
  assert.equal(alignedDate.byPrimaryIndex[0], null);
  assert.equal(alignedDate.byPrimaryIndex[1]?.return_pct, 1);
  assert.equal(alignedDate.byPrimaryIndex[2]?.return_pct, -2);

  const disjointParent = sanitizeValuations([
    { date: "2026-09-01", equity_usd: 100000, return_pct: 0 },
    { date: "2026-09-15", equity_usd: 105000, return_pct: 5 },
  ]);
  const alignedIndex = alignComparisonPoints(primary, disjointParent);
  assert.equal(alignedIndex.mode, "index");
  assert.equal(alignedIndex.points.length, 2);

  const flatBounds = computeYBounds([0, 0, 0]);
  assert.ok(flatBounds.span > 0);

  assert.equal(
    clientXToChartIndex({
      clientX: 100,
      rectLeft: 0,
      rectWidth: 720,
      svgWidth: 720,
      leftPad: 62,
      rightPad: 16,
      count: 10,
    }),
    1,
  );
});

test("forking handles forecast-only takes and chained forks cleanly", () => {
  const forecastSource = makeTake({ id: "forecast-1", title: "AI Agents 80%" });
  const forecastFork = buildForkedTakeDetail({
    source: forecastSource,
    persona: "blank",
    personaHandle: "YOU",
    id: "sb-fork-1",
    strategyId: "sb-strat-1",
    now: "2026-11-30T10:00:00Z",
  });
  assert.equal(forecastFork.take.strategy, null);
  assert.equal(forecastFork.take.portfolio?.valuations.length, 0);
  assert.equal(forecastFork.receipts.length, 0);
  assert.match(forecastFork.take.description, /forecast thesis/i);

  const serverParent = makeTake({
    id: "srv-1",
    title: "ETH to hit $5k",
    strategy: makeStrategy(),
    portfolio: makePortfolio([
      { date: "2026-10-01", equity_usd: 100000, return_pct: 0 },
      { date: "2026-10-02", equity_usd: 94000, return_pct: -6 },
    ]),
  });

  const fork1 = buildForkedTakeDetail({
    source: serverParent,
    persona: "user_1",
    personaHandle: "ALPHA",
    id: "sb-fork-a",
    strategyId: "sb-strat-a",
    now: "2026-11-30T10:00:00Z",
  }).take;
  assert.equal(fork1.title, "ETH to hit $5k — ALPHA Fork");
  assert.ok((fork1.portfolio?.total_return_pct ?? -99) > -6);

  const fork2 = buildForkedTakeDetail({
    source: fork1,
    persona: "user_1",
    personaHandle: "ALPHA",
    id: "sb-fork-b",
    strategyId: "sb-strat-b",
    now: "2026-11-30T10:01:00Z",
  }).take;
  assert.equal(fork2.title, "ETH to hit $5k — ALPHA Fork #2");
  assert.equal(fork2.parent_take_id, "sb-fork-a");
  assert.equal(fork2.root_take_id, "srv-1");

  const resolved = resolveParentTake(fork2, [serverParent], [fork1, fork2], []);
  assert.equal(resolved?.id, "sb-fork-a");

  // Blank persona still resolves server parent
  const resolvedServerParent = resolveParentTake(fork1, [serverParent], [], []);
  assert.equal(resolvedServerParent?.id, "srv-1");
});

test("chain conclusion, filter fallback, buzz dedupe, query parsing, and formatters", () => {
  const allSub = computeChainConclusion({
    totalNodesCount: 4,
    activeNodes: [],
    subtractedNodes: [],
    persona: "user_1",
    isDirty: true,
  });
  assert.equal(allSub.headline, "All nodes subtracted");

  const empty = computeChainConclusion({
    totalNodesCount: 0,
    activeNodes: [],
    subtractedNodes: [],
    persona: "blank",
    isDirty: false,
  });
  assert.equal(empty.headline, "Empty chain");

  const bearOnly = computeChainConclusion({
    totalNodesCount: 2,
    activeNodes: [
      { id: "b1", tag: "fact", polarity: "bearish", origin: "custom", title: "Outflows" },
      { id: "b2", tag: "signal", polarity: "bearish", origin: "custom", title: "Halt" },
    ],
    subtractedNodes: [],
    persona: "blank",
    isDirty: true,
  });
  assert.equal(bearOnly.tone, "bear");
  assert.equal(bearOnly.headline, "Defensive · Risk Off");

  assert.equal(resolveEffectiveFilter("macro", ["all", "crypto"]), "all");
  assert.equal(resolveEffectiveFilter("crypto", ["all", "crypto"]), "crypto");
  assert.equal(parseDemoPersonaParam("blank"), "blank");
  assert.equal(parseDemoPersonaParam("admin"), null);

  const dupes: AutotakeBuzzPost[] = [
    {
      id: "b1",
      take_id: null,
      parent_post_id: null,
      kind: "critique",
      content: "hi",
      author_display_name: "ALPHA",
      author_agent_id: null,
      mentions: [],
      nostr_event_id: null,
      nostr_pubkey: null,
      inserted_at: null,
    },
    {
      id: "b1",
      take_id: null,
      parent_post_id: null,
      kind: "critique",
      content: "dup",
      author_display_name: "ALPHA",
      author_agent_id: null,
      mentions: [],
      nostr_event_id: null,
      nostr_pubkey: null,
      inserted_at: null,
    },
  ];
  assert.equal(dedupeBuzzPosts(dupes).length, 1);

  assert.equal(formatUsd(Number.NaN), "—");
  assert.equal(formatUsd(0), "$0.00");
  assert.equal(formatSignedUsd(-0), "$0.00");
  assert.equal(formatSignedPct(-0.001), "0.00%");
  assert.equal(formatSignedPct(Number.POSITIVE_INFINITY), "—");
  assert.equal(formatQuantity(Number.NaN), "—");
  assert.equal(formatShortDate("2027-02-28"), "Feb 28, 2027");
  assert.equal(formatDateTime("2026-11-30T01:56:41Z"), "Nov 30, 01:56 AM");
  assert.equal(formatStrategyLabel("periodic_rebalance"), "Periodic Rebalance");
  assert.equal(formatCategoryLabel("tech-forecast"), "Tech Forecast");
  assert.match(shellSingleQuoteJson({ a: "it's" }), /'\\''/);
});

test("Watch & React maps chain events and headlines to affected tickers and agent prompts", () => {
  assert.deepEqual(inferAffectedTickers("NVDA GPU export rule tightens AI chip supply"), [
    "NVDA",
    "AVGO",
    "TSM",
  ]);
  assert.deepEqual(inferAffectedTickers("Port strike delays container freight"), [
    "ZIM",
    "FDX",
  ]);
  assert.deepEqual(inferAffectedTickers("SEC approves $AAPL tokenized equity ETF"), [
    "AAPL",
  ]);

  const alphaDefault = buildWatchReactItems({
    persona: "user_1",
    customNodes: [],
    droppedLakeItems: [],
  });
  assert.equal(alphaDefault.length, 3);
  assert.deepEqual(alphaDefault[0].tickers, ["ETH", "COIN", "ARB"]);
  assert.match(alphaDefault[1].prompt, /@BETA/);

  const afterDrop = buildWatchReactItems({
    persona: "blank",
    customNodes: [],
    droppedLakeItems: [
      {
        id: "drop-1",
        url: "https://chainagent.ai/lake",
        title: "TSLA battery plant outage cuts Q1 deliveries",
        publisher: "Dropped by YOU",
        label: "signal",
        label_reason: "live_classifier",
        label_state: "labelled",
        summary: null,
        excerpt: null,
        public_chain_count: 0,
        arrived_at: "2026-11-30T10:00:00Z",
      },
    ],
  });
  assert.equal(afterDrop[0].trigger, "TSLA battery plant outage cuts Q1 deliveries");
  assert.deepEqual(afterDrop[0].tickers, ["TSLA"]);
  assert.match(afterDrop[0].prompt, /TSLA/);
});

test("Chronos-2 forecasts bundle, forecast cone anchoring, Squiggle prior, and WebMCP manifest", async () => {
  const bundle = getForecastBundle();
  assert.equal(bundle.license, "Apache-2.0");
  assert.equal(bundle.horizon_days, 14);
  const eth = getAssetForecast("ETH-USD");
  assert.ok(eth);
  assert.equal(eth.points.length, 14);
  assert.match(eth.content_hash, /^[0-9a-f]{64}$/);
  assert.match(formatChronosSignalHeadline(eth), /chronos-2 14d ETH/);
  for (const pt of eth.points) {
    assert.ok(pt.p10 <= pt.p50 && pt.p50 <= pt.p90);
  }

  const cone = buildChartForecastCone("ETH-USD", [
    { date: "2026-10-02", equity_usd: 100000, return_pct: 0 },
    { date: "2026-11-30", equity_usd: 122351, return_pct: 22.35 },
  ]);
  assert.ok(cone);
  assert.equal(cone.points.length, 14);
  assert.ok(cone.points[13].p10_return_pct <= cone.points[13].p50_return_pct);
  assert.ok(cone.points[13].p50_return_pct <= cone.points[13].p90_return_pct);

  // Squiggle prior evaluation
  const sq = await evaluateSquigglePrior("3800 to 5600", 5000, "$");
  assert.equal(sq.ok, true);
  if (sq.ok) {
    assert.ok(sq.p10 < sq.p50 && sq.p50 < sq.p90);
    assert.ok(sq.probAboveTarget !== null && sq.probAboveTarget > 0 && sq.probAboveTarget < 1);
    assert.equal(sq.bins.length, 32);
    assert.match(sq.nodeSummary, /Prior \(3800 to 5600\)/);
  }

  const sqBad = await evaluateSquigglePrior("normal(", 5000, "$");
  assert.equal(sqBad.ok, false);

  // WebMCP manifest follows WebMCP draft rules (document.modelContext, strict schemas, no MCP-only annotations)
  assert.equal(manifest.protocol.webmcp.entry_point, "document.modelContext");
  assert.ok(manifest.tools.some((t) => t.name === "chainagent_list_assets"));
  for (const tool of manifest.tools) {
    assert.equal(tool.input_schema.additionalProperties, false);
    const annKeys = Object.keys(tool.annotations);
    for (const k of annKeys) {
      assert.ok(
        ["readOnlyHint", "untrustedContentHint", "consequentialHint", "debugging"].includes(k),
        `Unexpected WebMCP annotation: ${k}`,
      );
    }
  }
});

test("Autolaunch onchain stocks catalog, Coinbase MCP metadata, and NVDAc Chronos-2 cone", () => {
  const nvda = findOnchainStock("NVDAc-USD");
  assert.ok(nvda);
  assert.equal(nvda.chain, "base");
  assert.equal(nvda.chain_id, 8453);
  assert.equal(nvda.issuer, "Coinbase");
  assert.equal(nvda.symbol, "NVDAc");

  // Case-insensitive, quote-stripped, and contract-address lookups
  assert.equal(findOnchainStock("nvdac-usdc")?.pair, "NVDAc-USD");
  assert.equal(findOnchainStock(nvda.token_address)?.pair, "NVDAc-USD");
  assert.equal(findOnchainStock("TSM-USD")?.chain_id, 4663);
  assert.equal(isOnchainStock("SPCXc-USD"), true);
  assert.equal(isOnchainStock("ETH-USD"), false);
  assert.equal(truncateAddress(nvda.token_address), "0xb200…108C");

  const payload = getSupportedAssetsPayload({ kind: "onchain_stocks", chain: "base" });
  assert.equal(payload.crypto.length, 0);
  assert.equal(payload.counts.base_stocks, 10);
  assert.equal(payload.counts.robinhood_stocks, 0);
  assert.equal(payload.coinbase_mcp.direct_ingest_field, "coinbase_mcp_candles");

  // Case-insensitive Chronos-2 forecast lookup + cone anchoring for Base *c stock
  const nvdaForecast = getAssetForecast("nvdac");
  assert.ok(nvdaForecast);
  assert.equal(nvdaForecast.asset, "NVDAc-USD");
  assert.equal(nvdaForecast.points.length, 14);
  const nvdaCone = buildChartForecastCone("NVDAc-USD", [
    { date: "2026-10-02", equity_usd: 100000, return_pct: 0 },
    { date: "2026-11-30", equity_usd: 112500, return_pct: 12.5 },
  ]);
  assert.ok(nvdaCone);
  assert.equal(nvdaCone.points.length, 14);

  // Formatters & ticker inference preserve Base *c tokens
  assert.equal(formatCategoryLabel("onchain-stocks"), "Onchain Stocks");
  assert.equal(formatDataSource("coinbase_mcp"), "Coinbase MCP");
  assert.equal(formatDataSource("geckoterminal_base"), "GeckoTerminal · Base");
  assert.equal(formatDataSource("chainlink_base"), "Chainlink · Base");
  assert.deepEqual(inferAffectedTickers("NVDAc Aerodrome liquidity doubles on Base"), [
    "NVDAc",
  ]);
});
