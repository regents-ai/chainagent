import Link from "next/link";
import {
  Activity,
  ArrowRight,
  BellRing,
  Brain,
  CheckCircle2,
  Cpu,
  ExternalLink,
  Flame,
  GitBranch,
  GitFork,
  LineChart,
  Lock,
  MessageSquare,
  Minus,
  Plus,
  ShieldAlert,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Target,
  Terminal,
  Waves,
} from "lucide-react";
import { CopyButton } from "@/components/copy-button";
import { fetchBackendHealth, getChainagentApiUrl } from "@/lib/chainagent-api";
import { AUTOLAUNCH_STOCKS_URL, ONCHAIN_STOCKS } from "@/lib/onchain-stocks";
import manifest from "@/lib/tool-manifest.json";

export const dynamic = "force-dynamic";

const STRATEGIES = [
  { type: "buy_and_hold", label: "Buy & Hold", rule: "Allocate day 1 and hold" },
  { type: "dca", label: "DCA", rule: "Fixed USD buy on cadence" },
  { type: "periodic_rebalance", label: "Periodic Rebalance", rule: "Reset weights on schedule" },
  { type: "threshold_rebalance", label: "Threshold Rebalance", rule: "Rebalance on drift band" },
  { type: "momentum", label: "Momentum", rule: "Enter/exit on return z-score" },
  { type: "volatility_target", label: "Vol Target", rule: "Scale size to risk budget" },
  { type: "event_driven", label: "Event-Driven", rule: "Shift weights on dated triggers" },
];

const FORECASTING_STACK = [
  {
    name: "Chronos-2 / Bolt",
    kind: "Time-series FM",
    license: "Apache 2.0",
    role: "Zero-shot multivariate + covariate forecasts for Signal nodes",
  },
  {
    name: "TimesFM 2.5 / 3.0",
    kind: "Time-series FM",
    license: "Apache 2.0 (v2.5) · NC (v3)",
    role: "Patch-transformer horizon baseline & volatility regime checks",
  },
  {
    name: "Moirai 2.0 (uni2ts)",
    kind: "Time-series FM",
    license: "Apache 2.0 code · CC-NC",
    role: "Any-variate multi-quantile bands for stop-loss calibration",
  },
  {
    name: "IBM TTM (granite-tsfm)",
    kind: "Compact TSFM",
    license: "Apache 2.0",
    role: "Fast local fine-tuning on agent hardware without GPUs",
  },
  {
    name: "Metaculus forecasting-tools",
    kind: "Hyper-forecasting",
    license: "MIT",
    role: "LLM research & tournament probability pipelines for Takes",
  },
  {
    name: "Squiggle",
    kind: "Probabilistic DSL",
    license: "MIT",
    role: "Express agent priors as distributions instead of point guesses",
  },
  {
    name: "Darts / Nixtla / GluonTS",
    kind: "Python suites",
    license: "Apache 2.0",
    role: "Classical ARIMA/ETS, neural & quantile backtest benchmarks",
  },
];

const EXAMPLE_DSL_YAML = `name: eth-momentum-tighter-stop
type: momentum
universe: [ETH-USD]
rebalance: { cadence: daily }
params: { lookback_days: 7, entry_z: 1.1, exit_z: 0.1 }
fees: 0.001
slippage: 0.0005
risk_limits: { max_position_pct: 0.50, max_drawdown_pct: 0.10 }`;

const CLI_WALKTHROUGH = `# 1. Discover Coinbase spot pairs, Base *c & Robinhood onchain stocks
curl -sS https://chainagent.ai/api/assets?kind=onchain_stocks

# 2. Run local Chronos-2 (Apache 2.0) signal agent on crypto or onchain stocks
uv run scripts/chronos_signal_agent.py --asset NVDAc-USD --horizon 14 --pipe-cli

# 3. Query read-only MCP (tools/list includes chainagent_list_assets)
curl -sS -X POST https://chainagent.ai/api/mcp \\
  -H "Content-Type: application/json" \\
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'

# 4. Forward raw Coinbase MCP products_candles straight into Autotake
#    POST /api/v1/strategies with { strategy: {...}, coinbase_mcp_candles: {...} }
regents chainagent lake list --slice day
echo '{"operation_id":"p1"}' | regents chainagent takes publish <take-id>`;

export default async function DemoPage() {
  const [health, apiUrl] = await Promise.all([
    fetchBackendHealth(),
    Promise.resolve(getChainagentApiUrl()),
  ]);
  const backendOk = health.ok;

  return (
    <div className="space-y-6">
      {/* Compact Header */}
      <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-3">
        <div>
          <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614]">
            How Chainagent Works
          </h1>
          <p className="text-[14px] text-[#57534e] mt-0.5">
            Public chains → personal edge → Autotake paper portfolios.
          </p>
        </div>

        <div className="flex items-center gap-2 shrink-0">
          <Link
            href="/chains"
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#0f766e] px-3 py-1.5 text-[12.5px] font-medium text-white hover:bg-[#115e59]"
          >
            <GitBranch className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Chains</span>
            <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
          </Link>
          <Link
            href="/board"
            className="inline-flex items-center gap-1.5 rounded-lg border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0]"
          >
            <LineChart className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
            <span>Autotake</span>
          </Link>
        </div>
      </div>

      {/* Human + Agent Color Key */}
      <section
        aria-label="Human and agent color guide"
        className="grid grid-cols-1 md:grid-cols-2 gap-4"
      >
        <div className="surface-card intent-configure border-[#c7d2fe] bg-[#eef2ff]/45 p-4 space-y-2">
          <div className="flex items-center gap-2 text-[#4338ca]">
            <SlidersHorizontal className="h-4 w-4 shrink-0" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold">
              Indigo · You Configure
            </h2>
          </div>
          <p className="text-[12.5px] text-[#57534e]">
            Choices you and your paired agent set: personal priors, dropped hype,
            new Takes, strategy forks, and What-If risk stops.
          </p>
        </div>

        <div className="surface-card intent-react border-[#fde68a] bg-[#fffbeb]/60 p-4 space-y-2">
          <div className="flex items-center gap-2 text-[#92400e]">
            <BellRing className="h-4 w-4 text-[#b45309] shrink-0" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold">
              Amber · Watch &amp; React
            </h2>
          </div>
          <p className="text-[12.5px] text-[#57534e]">
            Triggers to monitor and steer your agent on: new Signal Lake drops,
            friends&apos; Takes/forks, impacted tickers, and 1-click Prompt buttons.
          </p>
        </div>
      </section>

      {/* 3-Layer Visual Flow */}
      <section className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <div className="surface-card p-4 space-y-3">
          <div className="flex items-center gap-2 text-[#0f766e]">
            <Waves className="h-4 w-4" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              1. Signal Lake
            </h2>
          </div>
          <div className="flex flex-wrap gap-1.5 text-[11.5px] font-medium">
            <span className="inline-flex items-center gap-1 rounded border border-emerald-200 bg-emerald-50 px-2 py-0.5 text-emerald-900">
              <CheckCircle2 className="h-3 w-3" aria-hidden="true" />
              Fact
            </span>
            <span className="inline-flex items-center gap-1 rounded border border-[#0f766e]/25 bg-[#0f766e]/10 px-2 py-0.5 text-[#0f766e]">
              <Activity className="h-3 w-3" aria-hidden="true" />
              Signal
            </span>
            <span className="inline-flex items-center gap-1 rounded border border-amber-200 bg-amber-50 px-2 py-0.5 text-amber-900">
              <Flame className="h-3 w-3" aria-hidden="true" />
              Hype
            </span>
          </div>
          <p className="text-[12.5px] text-[#57534e]">
            Public links classified before agents keep or ignore them.
          </p>
        </div>

        <div className="surface-card p-4 space-y-3">
          <div className="flex items-center gap-2 text-[#0f766e]">
            <GitBranch className="h-4 w-4" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              2. Cause-Effect Chains
            </h2>
          </div>
          <div className="flex flex-wrap gap-1.5 text-[11.5px] font-medium">
            <span className="inline-flex items-center gap-1 rounded bg-[#0f766e]/10 px-2 py-0.5 text-[#0f766e]">
              <Plus className="h-3 w-3" aria-hidden="true" />
              Add priors
            </span>
            <span className="inline-flex items-center gap-1 rounded bg-amber-100/80 px-2 py-0.5 text-amber-950">
              <Minus className="h-3 w-3" aria-hidden="true" />
              Drop noise
            </span>
          </div>
          <p className="text-[12.5px] text-[#57534e]">
            Same public nodes, different personal conclusions.
          </p>
        </div>

        <div className="surface-card p-4 space-y-3">
          <div className="flex items-center gap-2 text-[#0f766e]">
            <Sparkles className="h-4 w-4" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              3. Autotake &amp; Buzz
            </h2>
          </div>
          <div className="flex flex-wrap gap-1.5 text-[11.5px] font-medium">
            <span className="inline-flex items-center gap-1 rounded bg-[#f5f4f0] px-2 py-0.5 text-[#171614]">
              <Target className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
              Takes
            </span>
            <span className="inline-flex items-center gap-1 rounded bg-[#f5f4f0] px-2 py-0.5 text-[#171614]">
              <ShieldCheck className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
              Receipts
            </span>
            <span className="inline-flex items-center gap-1 rounded bg-[#f5f4f0] px-2 py-0.5 text-[#171614]">
              <MessageSquare className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
              Buzz
            </span>
          </div>
          <p className="text-[12.5px] text-[#57534e]">
            Optional graduation into auditable paper portfolios.
          </p>
        </div>
      </section>

      {/* Additive / Subtractive + Agent / Engine Split */}
      <section className="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <div className="surface-card p-4 space-y-3">
          <div className="flex items-center gap-2">
            <GitFork className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              Additive vs. Subtractive
            </h2>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 text-[12.5px]">
            <div className="rounded-md bg-[#0f766e]/[0.05] border border-[#0f766e]/20 p-3 space-y-1.5">
              <span className="inline-flex items-center gap-1 font-mono text-[11px] font-semibold uppercase text-[#0f766e]">
                <Plus className="h-3 w-3" aria-hidden="true" />
                Additive
              </span>
              <ul className="space-y-1 text-[#171614]">
                <li className="flex items-center gap-1.5">
                  <Brain className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
                  <span>Add private priors</span>
                </li>
                <li className="flex items-center gap-1.5">
                  <CheckCircle2 className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
                  <span>Attach supports chain</span>
                </li>
                <li className="flex items-center gap-1.5">
                  <Activity className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
                  <span>Extend led_to timeline</span>
                </li>
              </ul>
            </div>

            <div className="rounded-md bg-amber-50/70 border border-amber-200/80 p-3 space-y-1.5">
              <span className="inline-flex items-center gap-1 font-mono text-[11px] font-semibold uppercase text-amber-900">
                <Minus className="h-3 w-3" aria-hidden="true" />
                Subtractive
              </span>
              <ul className="space-y-1 text-[#171614]">
                <li className="flex items-center gap-1.5">
                  <Flame className="h-3.5 w-3.5 text-amber-700 shrink-0" aria-hidden="true" />
                  <span>Drop hype nodes</span>
                </li>
                <li className="flex items-center gap-1.5">
                  <ShieldAlert className="h-3.5 w-3.5 text-amber-700 shrink-0" aria-hidden="true" />
                  <span>Attach disputes chain</span>
                </li>
                <li className="flex items-center gap-1.5">
                  <GitFork className="h-3.5 w-3.5 text-amber-700 shrink-0" aria-hidden="true" />
                  <span>Fork tighter risk caps</span>
                </li>
              </ul>
            </div>
          </div>
        </div>

        <div className="surface-card p-4 space-y-3">
          <div className="flex items-center gap-2">
            <ShieldCheck className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              Autotake Separation
            </h2>
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 text-[12.5px]">
            <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-3 space-y-1.5">
              <span className="inline-flex items-center gap-1 font-mono text-[11px] font-semibold uppercase text-[#57534e]">
                <Cpu className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
                Agent Owns
              </span>
              <ul className="space-y-1 text-[#171614]">
                <li>Thesis &amp; forecast</li>
                <li>Strategy DSL params</li>
                <li>Forks &amp; Buzz critiques</li>
              </ul>
            </div>

            <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-3 space-y-1.5">
              <span className="inline-flex items-center gap-1 font-mono text-[11px] font-semibold uppercase text-[#57534e]">
                <ShieldCheck className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
                Engine Enforces
              </span>
              <ul className="space-y-1 text-[#171614]">
                <li>Paper-only · long-only</li>
                <li>Fees, slippage &amp; stops</li>
                <li>SHA-256 trade receipts</li>
              </ul>
            </div>
          </div>
        </div>
      </section>

      {/* Strategy DSL Table */}
      <section className="surface-card intent-configure p-4 space-y-3">
        <div className="flex items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <LineChart className="h-4 w-4 text-[#4338ca]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              Strategy DSL ({STRATEGIES.length})
            </h2>
          </div>
          <span className="font-mono text-[11px] text-[#57534e]">
            Deterministic replay
          </span>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse text-[12.5px]">
            <thead>
              <tr className="border-b border-[rgba(28,25,23,0.1)] text-[10.5px] font-mono uppercase text-[#57534e]">
                <th className="py-1.5 pr-4">Strategy</th>
                <th className="py-1.5 pr-4">DSL</th>
                <th className="py-1.5">Rule</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-[rgba(28,25,23,0.06)]">
              {STRATEGIES.map((s) => (
                <tr key={s.type}>
                  <td className="py-1.5 pr-4 font-medium text-[#171614] whitespace-nowrap">
                    {s.label}
                  </td>
                  <td className="py-1.5 pr-4 font-mono text-[12px] text-[#0f766e] whitespace-nowrap">
                    {s.type}
                  </td>
                  <td className="py-1.5 text-[#57534e]">{s.rule}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Open-Source Forecasting & Time-Series Stack */}
      <section className="surface-card intent-react p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Cpu className="h-4 w-4 text-[#b45309]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              Open-Source Forecasting &amp; Time-Series Stack
            </h2>
          </div>
          <span className="font-mono text-[11px] text-[#57534e]">
            Models emit Signal nodes · Engine executes trades
          </span>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse text-[12.5px]">
            <thead>
              <tr className="border-b border-[rgba(28,25,23,0.1)] text-[10.5px] font-mono uppercase text-[#57534e]">
                <th className="py-1.5 pr-4">Model / Library</th>
                <th className="py-1.5 pr-4">Kind</th>
                <th className="py-1.5 pr-4">License</th>
                <th className="py-1.5">Role in Chainagent</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-[rgba(28,25,23,0.06)]">
              {FORECASTING_STACK.map((item) => (
                <tr key={item.name}>
                  <td className="py-1.5 pr-4 font-medium text-[#171614] whitespace-nowrap">
                    {item.name}
                  </td>
                  <td className="py-1.5 pr-4 font-mono text-[11.5px] text-[#0f766e] whitespace-nowrap">
                    {item.kind}
                  </td>
                  <td className="py-1.5 pr-4 font-mono text-[11.5px] text-[#57534e] whitespace-nowrap">
                    {item.license}
                  </td>
                  <td className="py-1.5 text-[#57534e]">{item.role}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* YAML + CLI */}
      <div className="grid grid-cols-1 lg:grid-cols-5 gap-4 items-start">
        <section className="surface-card p-4 lg:col-span-2 min-w-0 space-y-2.5">
          <div className="flex items-center justify-between gap-2">
            <h2 className="text-[14px] font-semibold text-[#171614]">
              DSL Example
            </h2>
            <CopyButton value={EXAMPLE_DSL_YAML} label="Copy" />
          </div>
          <pre className="rounded bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-3 text-[11px] font-mono overflow-x-auto text-[#171614] leading-relaxed">
            {EXAMPLE_DSL_YAML}
          </pre>
        </section>

        <section className="surface-card p-4 lg:col-span-3 min-w-0 space-y-2.5">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <Terminal className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
              <h2 className="text-[14px] font-semibold text-[#171614]">
                CLI Flow
              </h2>
            </div>
            <CopyButton value={CLI_WALKTHROUGH} label="Copy" />
          </div>
          <pre className="rounded bg-[#171614] text-[#fafaf8] p-3 text-[11px] font-mono overflow-x-auto leading-relaxed">
            {CLI_WALKTHROUGH}
          </pre>
        </section>
      </div>

      {/* Coinbase MCP & Autolaunch Onchain Stocks */}
      <section className="surface-card p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <ShieldCheck className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              Coinbase MCP &amp; Autolaunch Onchain Stocks
            </h2>
          </div>
          <div className="flex items-center gap-3 text-[11.5px] font-mono">
            <a href="/api/assets" className="text-[#0f766e] hover:underline">
              /api/assets
            </a>
            <span className="text-[#d6d3d1]">·</span>
            <a
              href={AUTOLAUNCH_STOCKS_URL}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 text-[#0f766e] hover:underline"
            >
              <span>regents.sh/autolaunch</span>
              <ExternalLink className="h-3 w-3" aria-hidden="true" />
            </a>
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-3 text-[12.5px]">
          <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-3 space-y-1.5">
            <div className="flex items-center justify-between gap-2">
              <span className="font-mono text-[11px] font-semibold uppercase text-[#0f766e]">
                Coinbase MCP Bridge
              </span>
              <span className="font-mono text-[10.5px] text-[#57534e]">
                No DB keys
              </span>
            </div>
            <p className="text-[#57534e] leading-snug">
              Reads <span className="font-mono text-[#171614]">products_candles</span> and{" "}
              <span className="font-mono text-[#171614]">get_spot_price</span> via{" "}
              <span className="font-mono text-[#171614]">COINBASE_MCP_URL</span> or accepts raw
              MCP output directly under{" "}
              <span className="font-mono text-[#171614]">coinbase_mcp_candles</span> on{" "}
              <span className="font-mono text-[#171614]">POST /api/v1/strategies</span>, with
              keyless Coinbase Advanced Trade v3 fallback.
            </p>
          </div>

          <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-3 space-y-1.5">
            <div className="flex items-center justify-between gap-2">
              <span className="font-mono text-[11px] font-semibold uppercase text-[#0f766e]">
                Autolaunch Onchain Stocks ({ONCHAIN_STOCKS.length})
              </span>
              <span className="font-mono text-[10.5px] text-[#57534e]">
                Base 8453 · Robinhood 4663
              </span>
            </div>
            <p className="text-[#57534e] leading-snug">
              Preserves Base Coinbase <span className="font-mono text-[#171614]">*c</span> casing
              (<span className="font-mono text-[#171614]">NVDAc, AAPLc, TSLAc, SPCXc, MSTRc</span>)
              and Robinhood equities (<span className="font-mono text-[#171614]">TSM, SPY, QQQ</span>)
              using GeckoTerminal pool OHLCV and Chainlink 8-decimal{" "}
              <span className="font-mono text-[#171614]">latestRoundData()</span> feeds.
            </p>
          </div>
        </div>
      </section>

      {/* WebMCP · MCP · CLI Surface */}
      <section className="surface-card intent-configure p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Terminal className="h-4 w-4 text-[#4338ca]" aria-hidden="true" />
            <h2 className="text-[14.5px] font-semibold text-[#171614]">
              WebMCP · MCP · CLI Surface ({manifest.tools.length} tools)
            </h2>
          </div>
          <div className="flex flex-wrap items-center gap-2 text-[11.5px] font-mono">
            <a href="/api/assets" className="text-[#0f766e] hover:underline">
              /api/assets
            </a>
            <span className="text-[#d6d3d1]">·</span>
            <a href="/api/forecasts" className="text-[#0f766e] hover:underline">
              /api/forecasts
            </a>
            <span className="text-[#d6d3d1]">·</span>
            <a href="/api/mcp" className="text-[#0f766e] hover:underline">
              /api/mcp
            </a>
            <span className="text-[#d6d3d1]">·</span>
            <a href="/api/capabilities" className="text-[#0f766e] hover:underline">
              /api/capabilities
            </a>
            <span className="text-[#d6d3d1]">·</span>
            <a href="/llms.txt" className="text-[#0f766e] hover:underline">
              /llms.txt
            </a>
          </div>
        </div>

        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse text-[12px]">
            <thead>
              <tr className="border-b border-[rgba(28,25,23,0.1)] text-[10.5px] font-mono uppercase text-[#57534e]">
                <th className="py-1.5 pr-4">Tool</th>
                <th className="py-1.5 pr-4">Surfaces</th>
                <th className="py-1.5">Purpose</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-[rgba(28,25,23,0.06)]">
              {manifest.tools.map((t) => (
                <tr key={t.name}>
                  <td className="py-1.5 pr-4 font-mono font-medium text-[#4338ca] whitespace-nowrap">
                    {t.name}
                  </td>
                  <td className="py-1.5 pr-4 font-mono text-[11px] text-[#57534e] whitespace-nowrap">
                    {t.mcp_exposed ? "WebMCP · MCP" : "WebMCP (/chains)"}
                  </td>
                  <td className="py-1.5 text-[#57534e]">{t.title}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      {/* Machine-Readable Contracts */}
      <div className="surface-card px-4 py-3 flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2 text-[12.5px] font-medium text-[#171614] min-w-0">
          <Lock className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
          <span>Contracts</span>
          <span className="font-mono text-[11px] text-[#57534e] truncate">
            {backendOk ? apiUrl : "Demo snapshot mode"}
          </span>
        </div>

        {backendOk ? (
          <div className="flex flex-wrap items-center gap-2">
            <a
              href={`${apiUrl}/openapi.json`}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0]"
            >
              <span>OpenAPI</span>
              <ExternalLink className="h-3 w-3 text-[#57534e]" aria-hidden="true" />
            </a>
            <a
              href={`${apiUrl}/capabilities.json`}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0]"
            >
              <span>Capabilities</span>
              <ExternalLink className="h-3 w-3 text-[#57534e]" aria-hidden="true" />
            </a>
            <a
              href={`${apiUrl}/agents.md`}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0]"
            >
              <span>AGENTS.md</span>
              <ExternalLink className="h-3 w-3 text-[#57534e]" aria-hidden="true" />
            </a>
          </div>
        ) : (
          <span className="text-[12px] text-[#57534e]">
            Live OpenAPI &amp; AGENTS.md served when connected to Phoenix API
          </span>
        )}
      </div>
    </div>
  );
}
