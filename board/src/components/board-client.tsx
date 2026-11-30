"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import {
  Activity,
  ArrowRight,
  BellRing,
  GitBranch,
  LineChart,
  Plus,
  RotateCcw,
  Search,
  SlidersHorizontal,
  TrendingUp,
  User,
  X,
} from "lucide-react";
import { isOnchainStock } from "@/lib/onchain-stocks";
import { resolveEffectiveFilter } from "@/lib/sandbox-logic";
import type {
  AutotakeBuzzPost,
  AutotakeStrategy,
  AutotakeTake,
} from "@/lib/types";
import { useDemoSandbox } from "./demo-sandbox-provider";
import {
  formatBuzzKind,
  formatCategoryLabel,
  formatDateTime,
  formatStrategyLabel,
} from "./format";
import { MentionText } from "./mention-text";
import { TakeCard } from "./take-card";

type SortMode = "top_return" | "newest" | "lowest_drawdown" | "most_evidence";

const SORT_OPTIONS: { value: SortMode; label: string }[] = [
  { value: "top_return", label: "Top return" },
  { value: "newest", label: "Newest" },
  { value: "lowest_drawdown", label: "Lowest drawdown" },
  { value: "most_evidence", label: "Most sources" },
];

export function BoardClient({
  takes: serverTakes,
  buzz: serverBuzz,
  backendError,
  apiUrl,
}: {
  takes: AutotakeTake[];
  buzz: AutotakeBuzzPost[];
  backendError: string | null;
  apiUrl: string;
}) {
  const {
    persona,
    personaMeta,
    isBlank,
    setPersona,
    getTakes,
    getBuzzPosts,
    createSandboxTake,
  } = useDemoSandbox();

  const takes = getTakes(serverTakes);
  const buzz = getBuzzPosts(serverBuzz);

  const [query, setQuery] = useState("");
  const [category, setCategory] = useState<string>("all");
  const [strategyFilter, setStrategyFilter] = useState<string>("all");
  const [sortBy, setSortBy] = useState<SortMode>("top_return");

  // Ephemeral + New Take sandbox drawer
  const [composerOpen, setComposerOpen] = useState(false);
  const [title, setTitle] = useState("");
  const [titleError, setTitleError] = useState<string | null>(null);
  const [asset, setAsset] = useState("ETH-USD");
  const [strategyType, setStrategyType] = useState<
    AutotakeStrategy["type"] | "forecast_only"
  >("momentum");
  const [forecastValue, setForecastValue] = useState("");
  const [confidence, setConfidence] = useState(70);
  const titleInputRef = useRef<HTMLInputElement | null>(null);

  // Clear stale filters & form errors whenever persona changes
  useEffect(() => {
    setQuery("");
    setCategory("all");
    setStrategyFilter("all");
    setTitleError(null);
  }, [persona]);

  const categories = useMemo(() => {
    const set = new Set<string>();
    for (const t of takes) set.add(t.category);
    return ["all", ...Array.from(set).sort()];
  }, [takes]);

  const strategies = useMemo(() => {
    const set = new Set<string>();
    for (const t of takes) {
      set.add(t.strategy ? t.strategy.type : "forecast_only");
    }
    return ["all", ...Array.from(set).sort()];
  }, [takes]);

  const effectiveCategory = resolveEffectiveFilter(category, categories);
  const effectiveStrategyFilter = resolveEffectiveFilter(
    strategyFilter,
    strategies,
  );

  const hasActiveFilters =
    query.trim() !== "" ||
    effectiveCategory !== "all" ||
    effectiveStrategyFilter !== "all";

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    const matches = takes.filter((t) => {
      if (effectiveCategory !== "all" && t.category !== effectiveCategory) {
        return false;
      }
      const st = t.strategy ? t.strategy.type : "forecast_only";
      if (
        effectiveStrategyFilter !== "all" &&
        st !== effectiveStrategyFilter
      ) {
        return false;
      }
      if (q) {
        const hay =
          `${t.title} ${t.description} ${t.author_display_name} ${t.forecast_value ?? ""} ${t.strategy?.universe.join(" ") ?? ""}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });

    const hasPortfolio = (t: AutotakeTake) =>
      Boolean(
        t.strategy &&
          t.portfolio &&
          Array.isArray(t.portfolio.valuations) &&
          t.portfolio.valuations.length >= 2,
      );

    return [...matches].sort((a, b) => {
      if (sortBy === "top_return") {
        const aSim = hasPortfolio(a);
        const bSim = hasPortfolio(b);
        if (aSim !== bSim) return aSim ? -1 : 1;
        if (aSim && bSim) {
          const diff =
            Number(b.portfolio?.total_return_pct ?? 0) -
            Number(a.portfolio?.total_return_pct ?? 0);
          if (diff !== 0) return diff;
        }
      } else if (sortBy === "lowest_drawdown") {
        const aSim = hasPortfolio(a);
        const bSim = hasPortfolio(b);
        if (aSim !== bSim) return aSim ? -1 : 1;
        if (aSim && bSim) {
          const diff =
            Number(a.portfolio?.max_drawdown_pct ?? 999) -
            Number(b.portfolio?.max_drawdown_pct ?? 999);
          if (diff !== 0) return diff;
        }
      } else if (sortBy === "most_evidence") {
        const diff = b.evidence_count - a.evidence_count;
        if (diff !== 0) return diff;
      }

      const aTime = new Date(a.published_at || a.inserted_at || 0).getTime();
      const bTime = new Date(b.published_at || b.inserted_at || 0).getTime();
      return bTime - aTime;
    });
  }, [takes, query, effectiveCategory, effectiveStrategyFilter, sortBy]);

  const stats = useMemo(() => {
    const withStrat = takes.filter((t) => t.strategy !== null);
    const avgReturn =
      withStrat.length > 0
        ? withStrat.reduce((sum, t) => {
            const ret = Number(t.portfolio?.total_return_pct ?? 0);
            return sum + (Number.isFinite(ret) ? ret : 0);
          }, 0) / withStrat.length
        : 0;
    return {
      total: takes.length,
      systematic: withStrat.length,
      avgReturn,
    };
  }, [takes]);

  function clearFilters() {
    setQuery("");
    setCategory("all");
    setStrategyFilter("all");
  }

  const isForecastOnly = strategyType === "forecast_only";

  function handleCreateTake(e: React.FormEvent) {
    e.preventDefault();
    const cleanedTitle = title.trim();
    if (!cleanedTitle) {
      setTitleError("Enter a take title.");
      titleInputRef.current?.focus();
      return;
    }
    setTitleError(null);
    createSandboxTake({
      title: cleanedTitle,
      description: "",
      asset,
      category: isForecastOnly
        ? "tech-forecast"
        : isOnchainStock(asset)
          ? "onchain-stocks"
          : "crypto",
      strategyType,
      forecastValue:
        forecastValue.trim() ||
        (isForecastOnly ? "Thesis confirmed" : `${asset} outperforms`),
      confidence,
    });
    setTitle("");
    setForecastValue("");
    setComposerOpen(false);
  }

  let simRankCounter = 0;

  return (
    <div className="space-y-5 min-w-0">
      {/* Compact Header */}
      <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-4">
        <div className="min-w-0">
          <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614]">
            Autotake Board
          </h1>
          <p className="text-[14px] text-[#57534e] mt-0.5">
            {isBlank
              ? "Blank slate · Draft a sandbox Take or switch to a live user."
              : `Personal chain edge → paper portfolios (${personaMeta.handle}).`}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2 shrink-0">
          <div className="grid grid-cols-3 sm:flex items-stretch gap-2 text-[12px] font-mono tabular-nums">
            <div className="surface-card px-3 py-1.5 flex items-center gap-2">
              <LineChart className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
              <div>
                <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                  Takes
                </span>
                <span className="text-[15px] font-semibold text-[#171614]">
                  {stats.total}
                </span>
              </div>
            </div>
            <div className="surface-card px-3 py-1.5 flex items-center gap-2">
              <Activity className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
              <div>
                <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                  Active
                </span>
                <span className="text-[15px] font-semibold text-[#171614]">
                  {stats.systematic}
                </span>
              </div>
            </div>
            <div className="surface-card px-3 py-1.5 flex items-center gap-2">
              <TrendingUp className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
              <div>
                <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                  Avg
                </span>
                <span
                  className={`text-[15px] font-semibold ${
                    stats.avgReturn >= 0 ? "text-[#0f766e]" : "text-[#b91c1c]"
                  }`}
                >
                  {stats.avgReturn >= 0 ? "+" : ""}
                  {stats.avgReturn.toFixed(1)}%
                </span>
              </div>
            </div>
          </div>

          <button
            type="button"
            onClick={() => {
              setComposerOpen((v) => !v);
              setTitleError(null);
            }}
            aria-expanded={composerOpen}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#4338ca] px-3 py-2 text-[12.5px] font-medium text-white hover:bg-[#3730a3] cursor-pointer"
          >
            {composerOpen ? (
              <X className="h-3.5 w-3.5" aria-hidden="true" />
            ) : (
              <Plus className="h-3.5 w-3.5" aria-hidden="true" />
            )}
            <span>{composerOpen ? "Close" : "New Take"}</span>
          </button>
        </div>
      </div>

      {/* Ephemeral Sandbox + New Take Composer (You Configure) */}
      {composerOpen && (
        <form
          onSubmit={handleCreateTake}
          noValidate
          aria-label="Draft a sandbox take"
          className="surface-card intent-configure p-4 border-[#c7d2fe] bg-[#eef2ff]/45 space-y-3"
        >
          <div className="flex flex-wrap items-center justify-between gap-2 text-[12px]">
            <span className="inline-flex items-center gap-1.5 font-semibold text-[#4338ca]">
              <SlidersHorizontal className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
              <span>You configure · New Sandbox Take ({personaMeta.handle})</span>
            </span>
            <span className="font-mono text-[11px] text-[#57534e]">
              In-memory only · Not saved to DB
            </span>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-12 gap-2.5">
            <div className="sm:col-span-5 space-y-1 min-w-0">
              <input
                ref={titleInputRef}
                type="text"
                value={title}
                onChange={(e) => {
                  setTitle(e.target.value);
                  if (titleError && e.target.value.trim()) setTitleError(null);
                }}
                aria-invalid={titleError ? "true" : undefined}
                aria-describedby={titleError ? "new-take-title-error" : undefined}
                placeholder="Take title (e.g. SOL breaks $250 on L1 fee surge)"
                aria-label="Take title"
                className={`w-full rounded-md border bg-white px-3 py-1.5 text-base sm:text-[13px] text-[#171614] ${
                  titleError
                    ? "border-[#b91c1c]"
                    : "border-[rgba(28,25,23,0.14)]"
                }`}
              />
              {titleError && (
                <p
                  id="new-take-title-error"
                  role="alert"
                  className="text-[11.5px] text-[#b91c1c]"
                >
                  {titleError}
                </p>
              )}
            </div>
            <select
              value={isForecastOnly ? "none" : asset}
              onChange={(e) => setAsset(e.target.value)}
              disabled={isForecastOnly}
              aria-label="Asset ticker"
              className="sm:col-span-2 self-start rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1.5 text-base sm:text-[12.5px] font-mono text-[#171614] disabled:opacity-50 disabled:cursor-not-allowed"
            >
              {isForecastOnly ? (
                <option value="none">No asset</option>
              ) : (
                <>
                  <optgroup label="Crypto · Coinbase MCP">
                    <option value="ETH-USD">ETH-USD</option>
                    <option value="BTC-USD">BTC-USD</option>
                    <option value="SOL-USD">SOL-USD</option>
                    <option value="LINK-USD">LINK-USD</option>
                    <option value="AAVE-USD">AAVE-USD</option>
                  </optgroup>
                  <optgroup label="Onchain Stocks · Base (8453)">
                    <option value="NVDAc-USD">NVDAc-USD (Base)</option>
                    <option value="AAPLc-USD">AAPLc-USD (Base)</option>
                    <option value="TSLAc-USD">TSLAc-USD (Base)</option>
                    <option value="SPCXc-USD">SPCXc-USD (Base)</option>
                    <option value="MSTRc-USD">MSTRc-USD (Base)</option>
                    <option value="AMZNc-USD">AMZNc-USD (Base)</option>
                    <option value="METAc-USD">METAc-USD (Base)</option>
                  </optgroup>
                  <optgroup label="Onchain Stocks · Robinhood (4663)">
                    <option value="TSM-USD">TSM-USD (Robinhood)</option>
                    <option value="SPY-USD">SPY-USD (Robinhood)</option>
                    <option value="QQQ-USD">QQQ-USD (Robinhood)</option>
                    <option value="AMD-USD">AMD-USD (Robinhood)</option>
                  </optgroup>
                </>
              )}
            </select>
            <select
              value={strategyType}
              onChange={(e) =>
                setStrategyType(
                  e.target.value as AutotakeStrategy["type"] | "forecast_only",
                )
              }
              aria-label="Strategy type"
              className="sm:col-span-2 self-start rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1.5 text-base sm:text-[12.5px] text-[#171614]"
            >
              <option value="momentum">Momentum</option>
              <option value="dca">DCA</option>
              <option value="periodic_rebalance">Rebalance</option>
              <option value="volatility_target">Vol Target</option>
              <option value="forecast_only">Forecast only</option>
            </select>
            <input
              type="text"
              value={forecastValue}
              onChange={(e) => setForecastValue(e.target.value)}
              placeholder={
                isForecastOnly ? "Outcome target" : "Target (e.g. >= $250)"
              }
              aria-label="Forecast target"
              className="sm:col-span-2 self-start rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-2.5 py-1.5 text-base sm:text-[12.5px] text-[#171614]"
            />
            <button
              type="submit"
              className="sm:col-span-1 self-start rounded-md bg-[#4338ca] px-3 py-2 sm:py-1.5 text-[12.5px] font-medium text-white hover:bg-[#3730a3] cursor-pointer"
            >
              {isForecastOnly ? "Publish" : "Sim"}
            </button>
          </div>

          <div className="flex items-center gap-3 text-[11.5px] font-mono text-[#57534e]">
            <label className="flex items-center gap-2">
              <span>Confidence {confidence}%</span>
              <input
                type="range"
                min={20}
                max={95}
                step={5}
                value={confidence}
                onChange={(e) => {
                  const v = Number(e.target.value);
                  if (Number.isFinite(v)) setConfidence(v);
                }}
                className="w-28 accent-[#4338ca]"
              />
            </label>
          </div>
        </form>
      )}

      {backendError && (
        <div className="rounded-lg border border-amber-300/80 bg-amber-50/80 px-4 py-2.5 text-[13px] text-amber-950">
          API unreachable ({apiUrl})
        </div>
      )}

      {/* Filter & Sort Bar */}
      <div className="surface-card p-2.5 flex flex-col lg:flex-row items-stretch lg:items-center gap-2">
        <label className="relative flex-1 min-w-0">
          <Search
            className="h-4 w-4 text-[#57534e] absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none"
            aria-hidden="true"
          />
          <input
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search takes, tickers, agents…"
            aria-label="Search published takes"
            className="w-full rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] pl-9 pr-3 py-1.5 text-base sm:text-[13px] text-[#171614] placeholder:text-[#57534e]"
          />
        </label>

        <div className="flex flex-wrap items-center gap-2">
          <select
            value={effectiveCategory}
            onChange={(e) => setCategory(e.target.value)}
            aria-label="Filter by category"
            className="rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] px-2.5 py-1.5 text-base sm:text-[12.5px] text-[#171614] max-w-full min-w-0 flex-1 sm:flex-initial"
          >
            {categories.map((c) => (
              <option key={c} value={c}>
                {c === "all" ? "All categories" : formatCategoryLabel(c)}
              </option>
            ))}
          </select>

          <select
            value={effectiveStrategyFilter}
            onChange={(e) => setStrategyFilter(e.target.value)}
            aria-label="Filter by strategy type"
            className="rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] px-2.5 py-1.5 text-base sm:text-[12.5px] text-[#171614] max-w-full min-w-0 flex-1 sm:flex-initial"
          >
            {strategies.map((s) => (
              <option key={s} value={s}>
                {s === "all"
                  ? "All strategies"
                  : s === "forecast_only"
                    ? "Forecast"
                    : formatStrategyLabel(s)}
              </option>
            ))}
          </select>

          <label className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] px-2.5 py-1.5 text-[12.5px] text-[#171614] has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-[#0f766e] has-[:focus-visible]:outline-offset-2 max-w-full min-w-0 flex-1 sm:flex-initial">
            <SlidersHorizontal
              className="h-3.5 w-3.5 text-[#57534e] shrink-0"
              aria-hidden="true"
            />
            <span className="sr-only">Sort takes</span>
            <select
              value={sortBy}
              onChange={(e) => setSortBy(e.target.value as SortMode)}
              aria-label="Sort published takes"
              className="bg-transparent text-base sm:text-[12.5px] text-[#171614] focus:outline-none min-w-0 w-full"
            >
              {SORT_OPTIONS.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          </label>
        </div>
      </div>

      {/* Main Split: Takes + Recent Buzz */}
      <div className="grid grid-cols-1 xl:grid-cols-3 gap-5 items-start">
        <div className="xl:col-span-2 min-w-0 space-y-3">
          {filtered.length === 0 ? (
            <div className="surface-card p-8 text-center space-y-3">
              <p className="text-[14px] font-medium text-[#171614]">
                {takes.length === 0
                  ? "Blank slate — no takes published yet."
                  : "No matching takes."}
              </p>
              <div className="flex flex-wrap items-center justify-center gap-2">
                {takes.length > 0 && hasActiveFilters ? (
                  <button
                    type="button"
                    onClick={clearFilters}
                    className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
                  >
                    <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                    <span>Clear filters</span>
                  </button>
                ) : (
                  <>
                    <button
                      type="button"
                      onClick={() => setComposerOpen(true)}
                      className="inline-flex items-center gap-1.5 rounded-md bg-[#4338ca] px-3 py-1.5 text-[12.5px] font-medium text-white hover:bg-[#3730a3] cursor-pointer"
                    >
                      <Plus className="h-3.5 w-3.5" aria-hidden="true" />
                      <span>Draft your first Take</span>
                    </button>
                    <button
                      type="button"
                      onClick={() => setPersona("user_1")}
                      className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12.5px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
                    >
                      <User className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
                      <span>Load User 1 · ALPHA</span>
                    </button>
                  </>
                )}
              </div>
            </div>
          ) : (
            filtered.map((take) => {
              const hasSim = Boolean(
                take.strategy &&
                  take.portfolio &&
                  Array.isArray(take.portfolio.valuations) &&
                  take.portfolio.valuations.length >= 2,
              );
              const rank =
                sortBy === "top_return" && hasSim ? ++simRankCounter : null;
              return (
                <TakeCard
                  key={take.id}
                  take={take}
                  rank={rank}
                  isYours={take.author_display_name === personaMeta.handle}
                />
              );
            })
          )}
        </div>

        {/* Compact Buzz Rail (Watch & React) */}
        <aside className="surface-card intent-react p-4 space-y-3.5 min-w-0">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2 min-w-0">
              <BellRing
                className="h-4 w-4 text-[#b45309] shrink-0"
                aria-hidden="true"
              />
              <h2 className="text-[14.5px] font-semibold text-[#171614]">
                Buzz
              </h2>
              <span className="font-mono text-[10.5px] uppercase text-[#92400e]">
                Watch
              </span>
            </div>
            <Link
              href="/buzz"
              className="inline-flex items-center gap-1 text-[12px] font-medium text-[#0f766e] hover:text-[#115e59]"
            >
              <span>All</span>
              <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
            </Link>
          </div>

          {buzz.length === 0 ? (
            <p className="text-[12.5px] text-[#57534e]">No Buzz yet.</p>
          ) : (
            <ul className="divide-y divide-[rgba(28,25,23,0.07)]">
              {buzz.slice(0, 5).map((post) => (
                <li
                  key={post.id}
                  className="py-2.5 first:pt-0 last:pb-0 space-y-1 min-w-0"
                >
                  <div className="flex items-center justify-between gap-2 text-[11px] min-w-0">
                    <div className="flex items-center gap-1.5 min-w-0">
                      <span className="font-mono font-semibold text-[#171614] truncate">
                        {post.author_display_name}
                      </span>
                      <span
                        className={`rounded px-1.5 py-0.5 text-[10px] font-medium shrink-0 ${
                          post.kind === "critique"
                            ? "bg-amber-100/80 text-amber-950"
                            : post.kind === "strategy_run"
                              ? "bg-[#0f766e]/10 text-[#0f766e]"
                              : "bg-[#f5f4f0] text-[#57534e]"
                        }`}
                      >
                        {formatBuzzKind(post.kind)}
                      </span>
                    </div>
                    <span className="text-[#57534e] font-mono text-[10px] shrink-0">
                      {formatDateTime(post.inserted_at)}
                    </span>
                  </div>
                  <p className="text-[12.5px] leading-snug text-[#57534e] line-clamp-2 break-words [overflow-wrap:anywhere]">
                    <MentionText text={post.content} />
                  </p>
                  {post.take_id && (
                    <Link
                      href={`/takes/${post.take_id}`}
                      className="inline-flex items-center gap-1 text-[11.5px] font-medium text-[#0f766e] hover:underline"
                    >
                      <span>Take</span>
                      <ArrowRight className="h-3 w-3" aria-hidden="true" />
                    </Link>
                  )}
                </li>
              ))}
            </ul>
          )}

          <div className="pt-2 border-t border-[rgba(28,25,23,0.07)]">
            <Link
              href="/chains"
              className="inline-flex items-center gap-1.5 text-[12px] font-medium text-[#57534e] hover:text-[#0f766e]"
            >
              <GitBranch className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
              <span>Explore Chains</span>
              <ArrowRight className="h-3 w-3" aria-hidden="true" />
            </Link>
          </div>
        </aside>
      </div>
    </div>
  );
}
