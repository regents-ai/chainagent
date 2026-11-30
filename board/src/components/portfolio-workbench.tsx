"use client";

import { useMemo, useState } from "react";
import {
  Activity,
  Briefcase,
  GitFork,
  LineChart,
  RotateCcw,
  ShieldAlert,
  SlidersHorizontal,
} from "lucide-react";
import { buildChartForecastCone } from "@/lib/forecasts";
import {
  computeWhatIfSimulation,
  normalizeRiskPct,
  readRiskNum,
} from "@/lib/sandbox-logic";
import type {
  AutotakePortfolio,
  AutotakeStrategy,
  AutotakeTake,
} from "@/lib/types";
import { CopyButton } from "./copy-button";
import { useDemoSandbox } from "./demo-sandbox-provider";
import { TakePnlFullChart } from "./equity-chart";
import { formatQuantity, formatSignedPct, formatUsd } from "./format";

export function PortfolioWorkbench({
  take,
  parentTake,
  portfolio,
  strategy,
}: {
  take: AutotakeTake;
  parentTake: AutotakeTake | null;
  portfolio: AutotakePortfolio | null;
  strategy: AutotakeStrategy | null;
}) {
  const { announce } = useDemoSandbox();
  const hasSim = Boolean(
    strategy && portfolio && Array.isArray(portfolio.valuations) && portfolio.valuations.length >= 2,
  );
  const parentPortfolio =
    parentTake?.portfolio &&
    Array.isArray(parentTake.portfolio.valuations) &&
    parentTake.portfolio.valuations.length >= 2
      ? parentTake.portfolio
      : null;

  const isMomentum = strategy?.type === "momentum";
  const defaultExposure = normalizeRiskPct(
    strategy?.risk_limits,
    "max_position_pct",
    1,
    25,
    100,
  );
  const defaultMaxDd = normalizeRiskPct(
    strategy?.risk_limits,
    "max_drawdown_pct",
    0.15,
    1,
    25,
  );
  const rawEntryZ = readRiskNum(strategy?.params, "entry_z", 1.0);
  const defaultEntryZ = Number(
    Math.min(1.8, Math.max(0.5, rawEntryZ)).toFixed(1),
  );
  const rawSlip = Number(strategy?.slippage);
  const defaultSlipBps = Math.min(
    50,
    Math.max(0, Math.round((Number.isFinite(rawSlip) ? rawSlip : 0.0005) * 10000)),
  );

  const [sandboxOpen, setSandboxOpen] = useState(false);
  const [showParent, setShowParent] = useState(Boolean(parentPortfolio));
  const [showForecast, setShowForecast] = useState(true);
  const [exposurePct, setExposurePct] = useState(defaultExposure);
  const [maxDdPct, setMaxDdPct] = useState(defaultMaxDd);
  const [entryZ, setEntryZ] = useState(defaultEntryZ);
  const [slipBps, setSlipBps] = useState(defaultSlipBps);

  const primaryAsset = strategy?.universe?.[0] ?? null;
  const forecastCone = useMemo(() => {
    if (!hasSim || !portfolio) return null;
    return buildChartForecastCone(primaryAsset, portfolio.valuations);
  }, [hasSim, portfolio, primaryAsset]);

  const isModified =
    exposurePct !== defaultExposure ||
    maxDdPct !== defaultMaxDd ||
    (isMomentum ? entryZ !== defaultEntryZ : slipBps !== defaultSlipBps);

  function resetSliders() {
    setExposurePct(defaultExposure);
    setMaxDdPct(defaultMaxDd);
    setEntryZ(defaultEntryZ);
    setSlipBps(defaultSlipBps);
    announce("Reset What-If sliders to strategy defaults");
  }

  const whatIf = useMemo(() => {
    if (!hasSim || !portfolio || !sandboxOpen) return null;
    return computeWhatIfSimulation({
      takeId: take.id,
      takeTitle: take.title,
      portfolio,
      strategy,
      exposurePct,
      maxDdPct,
      defaultExposure,
      entryZ,
      defaultEntryZ,
      slipBps,
      defaultSlipBps,
    });
  }, [
    hasSim,
    portfolio,
    sandboxOpen,
    take.id,
    take.title,
    strategy,
    exposurePct,
    maxDdPct,
    defaultExposure,
    entryZ,
    defaultEntryZ,
    slipBps,
    defaultSlipBps,
  ]);

  const holdingsEntries = portfolio
    ? Object.entries(portfolio.holdings || {}).filter(([, h]) => {
        const qty = Number(h?.quantity);
        return Number.isFinite(qty) && qty > 0;
      })
    : [];

  return (
    <section className="surface-card p-5 lg:col-span-2 min-w-0 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 min-w-0">
          <LineChart className="h-4 w-4 text-[#0f766e] shrink-0" aria-hidden="true" />
          <h2 className="text-[15px] font-semibold text-[#171614]">
            Paper Portfolio
          </h2>
          {portfolio?.last_execution_id && (
            <span className="font-mono text-[11px] text-[#57534e] truncate">
              {portfolio.last_execution_id.slice(0, 12)}
            </span>
          )}
        </div>

        <div className="flex flex-wrap items-center gap-1.5">
          {forecastCone && (
            <button
              type="button"
              onClick={() => setShowForecast((v) => !v)}
              aria-pressed={showForecast}
              className={`inline-flex items-center gap-1 rounded-md border px-2 py-1 text-[11.5px] font-medium transition-colors cursor-pointer ${
                showForecast
                  ? "border-[#fde68a] bg-[#fffbeb] text-[#92400e]"
                  : "border-[rgba(28,25,23,0.12)] bg-white text-[#57534e]"
              }`}
            >
              <Activity className="h-3 w-3" aria-hidden="true" />
              <span>Chronos 14d</span>
            </button>
          )}

          {parentPortfolio && (
            <button
              type="button"
              onClick={() => setShowParent((v) => !v)}
              aria-pressed={showParent}
              className={`inline-flex items-center gap-1 rounded-md border px-2 py-1 text-[11.5px] font-medium transition-colors cursor-pointer ${
                showParent
                  ? "border-[rgba(28,25,23,0.2)] bg-[#f3f2ee] text-[#171614]"
                  : "border-[rgba(28,25,23,0.12)] bg-white text-[#57534e]"
              }`}
            >
              <GitFork className="h-3 w-3" aria-hidden="true" />
              <span>Parent line</span>
            </button>
          )}

          {hasSim && (
            <button
              type="button"
              onClick={() => setSandboxOpen((v) => !v)}
              aria-pressed={sandboxOpen}
              className={`inline-flex items-center gap-1 rounded-md border px-2.5 py-1 text-[11.5px] font-medium transition-colors cursor-pointer ${
                sandboxOpen
                  ? "border-[#4338ca] bg-[#4338ca] text-white"
                  : "border-[#c7d2fe] bg-[#eef2ff]/60 text-[#4338ca] hover:bg-[#eef2ff]"
              }`}
            >
              <SlidersHorizontal className="h-3 w-3" aria-hidden="true" />
              <span>What-If</span>
            </button>
          )}
        </div>
      </div>

      {hasSim && portfolio ? (
        <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5 font-mono tabular-nums">
          <div className="rounded bg-[#fafaf8] p-2.5 border border-[rgba(28,25,23,0.06)] min-w-0">
            <span className="block text-[10px] text-[#57534e] uppercase">
              Equity
            </span>
            <span className="text-[15px] font-semibold text-[#171614]">
              {formatUsd(Number(portfolio.equity_usd))}
            </span>
          </div>
          <div className="rounded bg-[#fafaf8] p-2.5 border border-[rgba(28,25,23,0.06)] min-w-0">
            <span className="block text-[10px] text-[#57534e] uppercase">
              Return
            </span>
            <span
              className={`text-[15px] font-semibold ${
                Number(portfolio.total_return_pct) >= 0
                  ? "text-[#0f766e]"
                  : "text-[#b91c1c]"
              }`}
            >
              {formatSignedPct(Number(portfolio.total_return_pct))}
            </span>
          </div>
          <div className="rounded bg-[#fafaf8] p-2.5 border border-[rgba(28,25,23,0.06)] min-w-0">
            <span className="block text-[10px] text-[#57534e] uppercase">
              Benchmark
            </span>
            <span className="text-[15px] font-semibold text-[#57534e]">
              {formatSignedPct(Number(portfolio.benchmark_return_pct))}
            </span>
          </div>
          <div className="rounded bg-[#fafaf8] p-2.5 border border-[rgba(28,25,23,0.06)] min-w-0">
            <span className="block text-[10px] text-[#57534e] uppercase">
              Max DD
            </span>
            <span className="text-[15px] font-semibold text-[#57534e]">
              -{Number.isFinite(Number(portfolio.max_drawdown_pct))
                ? Number(portfolio.max_drawdown_pct).toFixed(2)
                : "0.00"}
              %
            </span>
          </div>
        </div>
      ) : (
        <div className="rounded bg-[#fafaf8] border border-[rgba(28,25,23,0.06)] px-3 py-2 text-[12.5px] text-[#57534e]">
          Forecast only · 0 trades
        </div>
      )}

      {/* Interactive Dual-Line / What-If / Chronos-2 Forecast Chart */}
      <TakePnlFullChart
        key={take.id}
        valuations={hasSim && portfolio ? portfolio.valuations : []}
        primaryLabel={
          parentPortfolio
            ? `Fork (${take.author_display_name})`
            : take.author_display_name
        }
        comparisonValuations={showParent ? parentPortfolio?.valuations : null}
        comparisonLabel={
          parentTake ? `Parent (${parentTake.author_display_name})` : undefined
        }
        whatIfValuations={whatIf ? whatIf.points : null}
        whatIfLabel="What-If"
        forecastCone={showForecast ? forecastCone : null}
      />

      {showForecast && forecastCone && (
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-md border border-[#fde68a] bg-[#fffbeb]/50 px-3 py-1.5 text-[11px] font-mono text-[#92400e]">
          <span>
            {forecastCone.modelId} ({forecastCone.license}) · {forecastCone.asset} ·
            as_of {forecastCone.asOf}
          </span>
          <span className="text-[#57534e]">
            sha256 {forecastCone.contentHash.slice(0, 12)}… · No lookahead
          </span>
        </div>
      )}

      {/* What-If Sliders Panel (You Configure) */}
      {sandboxOpen && hasSim && whatIf && (
        <div className="rounded-lg border border-[#c7d2fe] bg-[#eef2ff]/55 intent-configure p-3.5 space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex flex-wrap items-center gap-2 text-[12px] font-mono tabular-nums">
              <SlidersHorizontal className="h-3.5 w-3.5 text-[#4338ca]" aria-hidden="true" />
              <span
                className={`font-semibold ${
                  whatIf.finalRet >= 0 ? "text-[#4338ca]" : "text-[#b91c1c]"
                }`}
              >
                What-If {formatSignedPct(whatIf.finalRet)}
              </span>
              <span className="text-[#57534e]">
                · DD -{whatIf.maxDd.toFixed(2)}%
              </span>
              {whatIf.halted && (
                <span className="inline-flex items-center gap-1 rounded bg-amber-100 px-1.5 py-0.5 text-[10.5px] font-medium text-amber-950">
                  <ShieldAlert className="h-3 w-3" aria-hidden="true" />
                  Stop hit
                </span>
              )}
            </div>

            <div className="flex items-center gap-1.5">
              {isModified && (
                <button
                  type="button"
                  onClick={resetSliders}
                  className="inline-flex items-center gap-1 rounded border border-[rgba(28,25,23,0.12)] bg-white px-2 py-1 text-[11px] text-[#57534e] hover:text-[#171614] cursor-pointer"
                >
                  <RotateCcw className="h-3 w-3" aria-hidden="true" />
                  <span>Reset</span>
                </button>
              )}
              <CopyButton value={whatIf.cli} label="Copy Fork CLI" />
            </div>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 text-[11.5px] font-mono tabular-nums">
            <label className="space-y-1">
              <span className="flex justify-between text-[#57534e]">
                <span>Position Cap</span>
                <strong className="text-[#171614]">{exposurePct}%</strong>
              </span>
              <input
                type="range"
                min={25}
                max={100}
                step={5}
                value={exposurePct}
                onChange={(e) => {
                  const v = Number(e.target.value);
                  if (Number.isFinite(v)) setExposurePct(v);
                }}
                aria-label="Position cap percentage"
                className="w-full accent-[#4338ca]"
              />
            </label>

            <label className="space-y-1">
              <span className="flex justify-between text-[#57534e]">
                <span>Max DD Stop</span>
                <strong className="text-[#171614]">{maxDdPct}%</strong>
              </span>
              <input
                type="range"
                min={1}
                max={25}
                step={1}
                value={maxDdPct}
                onChange={(e) => {
                  const v = Number(e.target.value);
                  if (Number.isFinite(v)) setMaxDdPct(v);
                }}
                aria-label="Max drawdown stop percentage"
                className="w-full accent-[#4338ca]"
              />
            </label>

            {isMomentum ? (
              <label className="space-y-1">
                <span className="flex justify-between text-[#57534e]">
                  <span>Entry z-score</span>
                  <strong className="text-[#171614]">{entryZ.toFixed(1)}</strong>
                </span>
                <input
                  type="range"
                  min={0.5}
                  max={1.8}
                  step={0.1}
                  value={entryZ}
                  onChange={(e) => {
                    const v = Number(e.target.value);
                    if (Number.isFinite(v)) setEntryZ(v);
                  }}
                  aria-label="Momentum entry z-score"
                  className="w-full accent-[#4338ca]"
                />
              </label>
            ) : (
              <label className="space-y-1">
                <span className="flex justify-between text-[#57534e]">
                  <span>Slippage</span>
                  <strong className="text-[#171614]">{slipBps} bps</strong>
                </span>
                <input
                  type="range"
                  min={0}
                  max={50}
                  step={5}
                  value={slipBps}
                  onChange={(e) => {
                    const v = Number(e.target.value);
                    if (Number.isFinite(v)) setSlipBps(v);
                  }}
                  aria-label="Slippage basis points"
                  className="w-full accent-[#4338ca]"
                />
              </label>
            )}
          </div>
        </div>
      )}

      {/* Positions Table */}
      {hasSim && portfolio && (
        <div className="pt-3 border-t border-[rgba(28,25,23,0.07)] space-y-2">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-1.5">
              <Briefcase
                className="h-3.5 w-3.5 text-[#0f766e]"
                aria-hidden="true"
              />
              <h3 className="text-[13px] font-semibold text-[#171614]">
                Positions
              </h3>
            </div>
            <span className="font-mono tabular-nums text-[11px] text-[#57534e]">
              Start {formatUsd(Number(portfolio.starting_cash_usd))}
            </span>
          </div>

          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-[12px] font-mono tabular-nums">
              <thead>
                <tr className="border-b border-[rgba(28,25,23,0.08)] text-[10px] uppercase text-[#57534e]">
                  <th className="py-1.5 pr-3">Asset</th>
                  <th className="py-1.5 pr-3 text-right">Qty</th>
                  <th className="py-1.5 pr-3 text-right">Entry</th>
                  <th className="py-1.5 text-right">Basis</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[rgba(28,25,23,0.05)]">
                {holdingsEntries.map(([asset, pos]) => {
                  const qty = Number(pos.quantity);
                  const avg = Number(pos.avg_entry_price);
                  return (
                    <tr key={asset}>
                      <td className="py-1.5 pr-3 font-semibold text-[#171614]">
                        {asset}
                      </td>
                      <td className="py-1.5 pr-3 text-right text-[#171614]">
                        {formatQuantity(qty)}
                      </td>
                      <td className="py-1.5 pr-3 text-right text-[#57534e]">
                        {formatUsd(avg)}
                      </td>
                      <td className="py-1.5 text-right text-[#171614]">
                        {formatUsd(qty * avg)}
                      </td>
                    </tr>
                  );
                })}
                <tr>
                  <td className="py-1.5 pr-3 font-medium text-[#57534e]">
                    USD Cash
                  </td>
                  <td className="py-1.5 pr-3 text-right text-[#57534e]">—</td>
                  <td className="py-1.5 pr-3 text-right text-[#57534e]">—</td>
                  <td className="py-1.5 text-right font-semibold text-[#171614]">
                    {formatUsd(Number(portfolio.cash_usd))}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>
      )}
    </section>
  );
}
