import Link from "next/link";
import {
  ArrowUpRight,
  FileText,
  GitFork,
  LineChart,
  Target,
  TrendingDown,
  Wallet,
} from "lucide-react";
import type { AutotakeTake } from "@/lib/types";
import { TakePnlMiniChart } from "./equity-chart";
import {
  formatCategoryLabel,
  formatShortDate,
  formatSignedPct,
  formatStrategyLabel,
  formatUsd,
} from "./format";

export function TakeCard({
  take,
  rank = null,
  isYours = false,
}: {
  take: AutotakeTake;
  rank?: number | null;
  isYours?: boolean;
}) {
  const portfolio = take.portfolio;
  const strategy = take.strategy;
  const hasSim = Boolean(
    strategy && portfolio && Array.isArray(portfolio.valuations) && portfolio.valuations.length >= 2,
  );
  const returnPct = hasSim && portfolio ? Number(portfolio.total_return_pct) : null;
  const benchPct = hasSim && portfolio ? Number(portfolio.benchmark_return_pct) : null;
  const drawdownPct = hasSim && portfolio ? Number(portfolio.max_drawdown_pct) : null;

  return (
    <article className="surface-card surface-card-interactive p-4 flex flex-col gap-3 min-w-0">
      <div className="flex flex-col sm:flex-row sm:items-start justify-between gap-4 min-w-0">
        <div className="min-w-0 flex-1 space-y-1.5">
          <div className="flex flex-wrap items-center gap-1.5 text-[11px] min-w-0">
            {rank !== null && (
              <span
                aria-label={`Rank ${rank}`}
                className="inline-flex items-center rounded bg-[#171614] px-1.5 py-0.5 font-mono text-[10.5px] font-semibold text-[#fafaf8] tabular-nums shrink-0"
              >
                #{rank}
              </span>
            )}
            <span className="inline-flex items-center rounded bg-[#f5f4f0] px-2 py-0.5 font-mono font-medium text-[#171614] max-w-full truncate">
              {take.author_display_name}
            </span>
            {isYours && (
              <span className="inline-flex items-center rounded bg-sky-50 border border-sky-200 px-1.5 py-0.5 font-mono text-[10px] font-semibold text-sky-900 shrink-0">
                My Take
              </span>
            )}
            <span className="inline-flex items-center rounded border border-[rgba(28,25,23,0.1)] px-1.5 py-0.5 text-[#57534e] shrink-0">
              {formatCategoryLabel(take.category)}
            </span>
            {strategy ? (
              <span className="inline-flex items-center gap-1 rounded bg-[#0f766e]/10 px-2 py-0.5 font-medium text-[#0f766e] max-w-full truncate">
                <LineChart className="h-3 w-3 shrink-0" aria-hidden="true" />
                <span className="truncate">
                  {formatStrategyLabel(strategy.type)}
                  {Array.isArray(strategy.universe) && strategy.universe.length > 0
                    ? ` · ${strategy.universe.join(", ")}`
                    : ""}
                </span>
              </span>
            ) : (
              <span className="inline-flex items-center gap-1 rounded bg-[#f5f4f0] px-2 py-0.5 text-[#57534e] shrink-0">
                <Target className="h-3 w-3 shrink-0" aria-hidden="true" />
                Forecast
              </span>
            )}
            {take.parent_take_id && (
              <span className="inline-flex items-center gap-1 rounded border border-[rgba(28,25,23,0.12)] bg-white px-1.5 py-0.5 text-[#57534e] shrink-0">
                <GitFork className="h-3 w-3" aria-hidden="true" />
                Fork
              </span>
            )}
          </div>

          <h2 className="text-[16px] font-semibold tracking-[-0.015em] text-[#171614] leading-snug min-w-0">
            <Link
              href={`/takes/${take.id}`}
              className="hover:text-[#0f766e] transition-colors inline-flex items-start gap-1 max-w-full"
            >
              <span className="break-words [overflow-wrap:anywhere] min-w-0">
                {take.title}
              </span>
              <ArrowUpRight className="h-3.5 w-3.5 text-[#57534e] shrink-0 mt-1" aria-hidden="true" />
            </Link>
          </h2>

          <p className="text-[13px] text-[#57534e] line-clamp-1 break-words [overflow-wrap:anywhere]">
            {take.description}
          </p>
        </div>

        {/* Sparkline */}
        <div className="shrink-0 flex flex-col items-start sm:items-end gap-1">
          <TakePnlMiniChart
            valuations={hasSim && portfolio ? portfolio.valuations : []}
            width={190}
            height={46}
            label={`Simulated return for ${take.title}`}
          />
          {hasSim && returnPct !== null ? (
            <div className="flex items-center gap-2 font-mono tabular-nums text-[12px]">
              <span
                className={`font-semibold ${
                  returnPct >= 0 ? "text-[#0f766e]" : "text-[#b91c1c]"
                }`}
              >
                {formatSignedPct(returnPct)}
              </span>
              {benchPct !== null && Number.isFinite(benchPct) && (
                <span className="text-[#57534e] text-[11px]">
                  vs {formatSignedPct(benchPct)}
                </span>
              )}
            </div>
          ) : (
            <span className="text-[11px] font-mono text-[#57534e]">
              0 trades
            </span>
          )}
        </div>
      </div>

      {/* Compact Icon Metadata Strip */}
      <div className="flex flex-wrap items-center justify-between gap-2 pt-2.5 border-t border-[rgba(28,25,23,0.07)] text-[11.5px] font-mono tabular-nums text-[#57534e] min-w-0">
        <div className="flex flex-wrap items-center gap-x-3.5 gap-y-1 min-w-0">
          {take.forecast_value && (
            <span
              title={take.forecast_value}
              className="inline-flex items-center gap-1 text-[#171614] font-sans font-medium max-w-full min-w-0"
            >
              <Target className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
              <span className="truncate max-w-[260px]">{take.forecast_value}</span>
            </span>
          )}
          {take.forecast_confidence != null &&
            Number.isFinite(Number(take.forecast_confidence)) && (
              <span>{take.forecast_confidence}%</span>
            )}
          <span className="inline-flex items-center gap-1" title="Evidence sources">
            <FileText className="h-3 w-3" aria-hidden="true" />
            {take.evidence_count}
          </span>
        </div>

        <div className="flex flex-wrap items-center gap-3">
          {hasSim && portfolio && (
            <span className="inline-flex items-center gap-1" title="Paper equity">
              <Wallet className="h-3 w-3" aria-hidden="true" />
              {formatUsd(Number(portfolio.equity_usd))}
            </span>
          )}
          {drawdownPct !== null && Number.isFinite(drawdownPct) && drawdownPct > 0 && (
            <span className="inline-flex items-center gap-1" title="Max drawdown">
              <TrendingDown className="h-3 w-3" aria-hidden="true" />-
              {drawdownPct.toFixed(1)}%
            </span>
          )}
          <span>{formatShortDate(take.published_at || take.inserted_at)}</span>
        </div>
      </div>
    </article>
  );
}
