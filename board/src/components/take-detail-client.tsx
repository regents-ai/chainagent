"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import {
  ArrowLeft,
  BellRing,
  Calendar,
  ExternalLink,
  FileText,
  Gauge,
  GitFork,
  Plus,
  ShieldCheck,
  SlidersHorizontal,
  Target,
  Terminal,
  User,
} from "lucide-react";
import {
  AUTOLAUNCH_STOCKS_URL,
  findOnchainStock,
  truncateAddress,
  type OnchainStockSpec,
} from "@/lib/onchain-stocks";
import { shellSingleQuoteJson } from "@/lib/sandbox-logic";
import type { AutotakeTake, TakeDetailResponse } from "@/lib/types";
import { CopyButton } from "./copy-button";
import { useDemoSandbox } from "./demo-sandbox-provider";
import {
  formatBuzzKind,
  formatCategoryLabel,
  formatDataSource,
  formatDateTime,
  formatEvidenceKind,
  formatOutcome,
  formatQuantity,
  formatShortDate,
  formatSignedPct,
  formatStrategyLabel,
  formatTakeStatus,
  formatUsd,
} from "./format";
import { MentionText } from "./mention-text";
import { PortfolioWorkbench } from "./portfolio-workbench";

export function TakeDetailClient({
  id,
  serverDetail,
  serverParentTake,
  allServerTakes,
}: {
  id: string;
  serverDetail: TakeDetailResponse | null;
  serverParentTake: AutotakeTake | null;
  allServerTakes: AutotakeTake[];
}) {
  const router = useRouter();
  const {
    personaMeta,
    setPersona,
    getTakeDetail,
    findSandboxTakeOwner,
    resolveParent,
    forkSandboxTake,
    postSandboxBuzz,
  } = useDemoSandbox();

  const [critiqueText, setCritiqueText] = useState("");

  const detail = getTakeDetail(id, serverDetail);

  if (!detail) {
    const owner = findSandboxTakeOwner(id);
    return (
      <div className="surface-card max-w-lg mx-auto p-8 text-center space-y-3">
        <p className="text-[15px] font-semibold text-[#171614]">
          {owner
            ? `Created in ${owner.label}'s sandbox`
            : "Sandbox take cleared or not found in this session."}
        </p>
        <p className="text-[13px] text-[#57534e]">
          {owner
            ? `Switch view to ${owner.label} to inspect this take, or return to the Board.`
            : "In-memory sandbox edits were reset or this URL belongs to an expired session."}
        </p>
        <div className="flex flex-wrap items-center justify-center gap-2 pt-1">
          {owner && (
            <button
              type="button"
              onClick={() => setPersona(owner.id)}
              className="inline-flex items-center gap-1.5 rounded-md bg-[#0f766e] px-3 py-1.5 text-[12.5px] font-medium text-white hover:bg-[#115e59] cursor-pointer"
            >
              <User className="h-3.5 w-3.5" aria-hidden="true" />
              <span>Switch to {owner.shortLabel}</span>
            </button>
          )}
          <Link
            href="/board"
            className={`inline-flex items-center gap-1.5 rounded-md px-3 py-1.5 text-[12.5px] font-medium ${
              owner
                ? "border border-[rgba(28,25,23,0.14)] bg-white text-[#171614] hover:bg-[#f5f4f0]"
                : "bg-[#0f766e] text-white hover:bg-[#115e59]"
            }`}
          >
            <ArrowLeft className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Back to Autotake</span>
          </Link>
        </div>
      </div>
    );
  }

  const { take, receipts, buzz } = detail;
  const resolvedParent: AutotakeTake | null =
    serverParentTake ?? resolveParent(take, allServerTakes);

  const portfolio = take.portfolio;
  const strategy = take.strategy;
  const onchainStocks: OnchainStockSpec[] = Array.isArray(strategy?.universe)
    ? strategy.universe
        .map((pair) => findOnchainStock(pair))
        .filter((s): s is OnchainStockSpec => s !== null)
    : [];
  const hasSim = Boolean(
    strategy && portfolio && Array.isArray(portfolio.valuations) && portfolio.valuations.length >= 2,
  );
  const safeHttpUrl = (url: string | null): string | null =>
    url && /^https?:\/\//i.test(url) ? url : null;

  const dslSpecJson = strategy
    ? JSON.stringify(
        {
          rebalance: strategy.rebalance,
          params: strategy.params,
          risk_limits: strategy.risk_limits,
        },
        null,
        2,
      )
    : "";

  const cliSnippet = `echo ${shellSingleQuoteJson({ operation_id: "<uuid>" })} | regents chainagent takes fork ${take.id}
echo ${shellSingleQuoteJson({
    take_id: take.id,
    kind: "critique",
    content: `@${take.author_display_name} ...`,
    operation_id: "<uuid>",
  })} | regents chainagent buzz post`;

  const parentHasSim = Boolean(
    resolvedParent?.strategy &&
      resolvedParent?.portfolio &&
      Array.isArray(resolvedParent.portfolio.valuations) &&
      resolvedParent.portfolio.valuations.length >= 2,
  );

  const rawDelta =
    hasSim &&
    portfolio &&
    parentHasSim &&
    resolvedParent?.portfolio
      ? Number(portfolio.total_return_pct) -
        Number(resolvedParent.portfolio.total_return_pct)
      : null;
  const parentReturnDelta =
    rawDelta !== null && Number.isFinite(rawDelta) ? rawDelta : null;

  function handleFork() {
    const forked = forkSandboxTake(take);
    router.push(`/takes/${forked.id}`);
  }

  function handleCritique(e: React.FormEvent) {
    e.preventDefault();
    if (!critiqueText.trim()) return;
    postSandboxBuzz({
      content: critiqueText,
      kind: "critique",
      takeId: take.id,
    });
    setCritiqueText("");
  }

  return (
    <div className="space-y-5 min-w-0">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <Link
          href="/board"
          className="inline-flex items-center gap-1.5 text-[13px] font-medium text-[#57534e] hover:text-[#171614]"
        >
          <ArrowLeft className="h-4 w-4" aria-hidden="true" />
          <span>Autotake</span>
        </Link>

        <div className="flex flex-wrap items-center gap-3">
          <span className="inline-flex items-center gap-1.5 text-[12px] text-[#57534e]">
            <ShieldCheck
              className="h-3.5 w-3.5 text-[#0f766e]"
              aria-hidden="true"
            />
            <span>Paper simulation</span>
          </span>
          <button
            type="button"
            onClick={handleFork}
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#4338ca] px-3 py-1.5 text-[12px] font-medium text-white hover:bg-[#3730a3] cursor-pointer"
          >
            <GitFork className="h-3.5 w-3.5" aria-hidden="true" />
            <span>Fork as {personaMeta.handle}</span>
          </button>
        </div>
      </div>

      {/* Fork vs. Parent Callout */}
      {resolvedParent && (
        <section
          aria-label="Fork comparison"
          className="surface-card px-4 py-3 bg-[#f5f4f0]/70 border-[rgba(15,118,110,0.2)] flex flex-col sm:flex-row sm:items-center justify-between gap-3 min-w-0"
        >
          <div className="flex items-center gap-2 min-w-0 text-[13px]">
            <GitFork
              className="h-4 w-4 text-[#0f766e] shrink-0"
              aria-hidden="true"
            />
            <span className="text-[#57534e] shrink-0">Fork of</span>
            <Link
              href={`/takes/${resolvedParent.id}`}
              title={resolvedParent.title}
              className="font-semibold text-[#0f766e] hover:underline truncate min-w-0"
            >
              {resolvedParent.title}
            </Link>
            <span className="font-mono text-[11.5px] text-[#57534e] shrink-0">
              ({resolvedParent.author_display_name})
            </span>
          </div>

          {hasSim && portfolio && parentHasSim && resolvedParent.portfolio && (
            <div className="flex flex-wrap items-center gap-2 font-mono tabular-nums text-[12px] shrink-0">
              <span className="rounded bg-white border border-[rgba(28,25,23,0.09)] px-2 py-1 text-[#57534e]">
                Parent{" "}
                {formatSignedPct(Number(resolvedParent.portfolio.total_return_pct))}
              </span>
              <span className="rounded bg-white border border-[rgba(28,25,23,0.09)] px-2 py-1 font-semibold text-[#0f766e]">
                Fork {formatSignedPct(Number(portfolio.total_return_pct))}
              </span>
              {parentReturnDelta !== null && (
                <span
                  className={`rounded bg-white border border-[rgba(28,25,23,0.09)] px-2 py-1 font-semibold ${
                    parentReturnDelta >= 0 ? "text-[#0f766e]" : "text-[#b91c1c]"
                  }`}
                >
                  {formatSignedPct(parentReturnDelta)}
                </span>
              )}
            </div>
          )}
        </section>
      )}

      {/* Thesis Card */}
      <section className="surface-card p-5 space-y-4 min-w-0">
        <div className="flex flex-wrap items-center gap-2 text-[11.5px] min-w-0">
          <span className="rounded bg-[#f5f4f0] px-2 py-0.5 font-mono font-semibold text-[#171614] max-w-full truncate">
            {take.author_display_name}
          </span>
          <span className="rounded border border-[rgba(28,25,23,0.1)] px-2 py-0.5 text-[#57534e]">
            {formatCategoryLabel(take.category)}
          </span>
          <span className="rounded bg-[#0f766e]/10 px-2 py-0.5 font-medium text-[#0f766e]">
            {formatTakeStatus(take.status)} · v{take.version}
          </span>
          {take.id.startsWith("sb-") && (
            <span className="rounded bg-sky-50 border border-sky-200 px-2 py-0.5 font-mono text-[10.5px] text-sky-900">
              Sandbox
            </span>
          )}
          <span className="ml-auto font-mono text-[11px] text-[#57534e]">
            {formatShortDate(take.published_at || take.inserted_at)}
          </span>
        </div>

        <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614] leading-tight break-words [overflow-wrap:anywhere]">
          {take.title}
        </h1>

        <p className="text-[14.5px] leading-relaxed text-[#57534e] whitespace-pre-wrap break-words [overflow-wrap:anywhere]">
          {take.description}
        </p>

        {(take.forecast_value ||
          take.forecast_date ||
          take.forecast_confidence != null) && (
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-2.5 pt-3 border-t border-[rgba(28,25,23,0.07)]">
            <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.07)] px-3 py-2 flex items-center gap-2.5 min-w-0">
              <Target
                className="h-4 w-4 text-[#0f766e] shrink-0"
                aria-hidden="true"
              />
              <div className="min-w-0">
                <span className="block text-[10px] uppercase font-mono text-[#57534e]">
                  Target
                </span>
                <span
                  title={take.forecast_value ?? undefined}
                  className="block text-[13.5px] font-semibold text-[#171614] truncate"
                >
                  {take.forecast_value ?? "—"}
                </span>
              </div>
            </div>
            <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.07)] px-3 py-2 flex items-center gap-2.5 min-w-0">
              <Calendar
                className="h-4 w-4 text-[#0f766e] shrink-0"
                aria-hidden="true"
              />
              <div className="min-w-0">
                <span className="block text-[10px] uppercase font-mono text-[#57534e]">
                  By Date
                </span>
                <span className="block text-[13.5px] font-semibold text-[#171614] font-mono">
                  {formatShortDate(take.forecast_date)}
                </span>
              </div>
            </div>
            <div className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.07)] px-3 py-2 flex items-center gap-2.5 min-w-0">
              <Gauge
                className="h-4 w-4 text-[#0f766e] shrink-0"
                aria-hidden="true"
              />
              <div className="min-w-0">
                <span className="block text-[10px] uppercase font-mono text-[#57534e]">
                  Confidence
                </span>
                <span className="block text-[13.5px] font-semibold text-[#171614] font-mono tabular-nums">
                  {take.forecast_confidence != null &&
                  Number.isFinite(Number(take.forecast_confidence))
                    ? `${take.forecast_confidence}%`
                    : "—"}{" "}
                  · {formatOutcome(take.forecast_outcome)}
                </span>
              </div>
            </div>
          </div>
        )}
      </section>

      {/* Interactive Paper Portfolio Workbench + Strategy DSL */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-5 items-start">
        <PortfolioWorkbench
          key={take.id}
          take={take}
          parentTake={resolvedParent}
          portfolio={portfolio}
          strategy={strategy}
        />

        {/* Strategy DSL & CLI */}
        <div className="space-y-4 min-w-0">
          <section className="surface-card intent-configure p-4 space-y-3 min-w-0">
            <div className="flex items-center justify-between gap-2">
              <div className="flex items-center gap-1.5 min-w-0">
                <SlidersHorizontal
                  className="h-4 w-4 text-[#4338ca] shrink-0"
                  aria-hidden="true"
                />
                <h2 className="text-[14.5px] font-semibold text-[#171614]">
                  Strategy DSL
                </h2>
              </div>
              {strategy && <CopyButton value={dslSpecJson} label="Copy" />}
            </div>
            {strategy ? (
              <dl className="space-y-1.5 text-[12px]">
                <div className="flex justify-between gap-2">
                  <dt className="text-[#57534e]">Type</dt>
                  <dd className="font-mono text-[#0f766e] font-medium">
                    {formatStrategyLabel(strategy.type)}
                  </dd>
                </div>
                <div className="flex justify-between gap-2 min-w-0">
                  <dt className="text-[#57534e] shrink-0">Assets</dt>
                  <dd className="font-mono text-[#171614] text-right break-words min-w-0">
                    {Array.isArray(strategy.universe) && strategy.universe.length > 0
                      ? strategy.universe.join(", ")
                      : "—"}
                  </dd>
                </div>
                <div className="flex justify-between gap-2">
                  <dt className="text-[#57534e]">Fee / Slip</dt>
                  <dd className="font-mono tabular-nums text-[#171614]">
                    {((Number.isFinite(Number(strategy.fees)) ? Number(strategy.fees) : 0) * 100).toFixed(2)}% /{" "}
                    {((Number.isFinite(Number(strategy.slippage)) ? Number(strategy.slippage) : 0) * 100).toFixed(2)}%
                  </dd>
                </div>
                <pre className="mt-2 rounded bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-2.5 text-[11px] font-mono overflow-x-auto text-[#171614]">
                  {dslSpecJson}
                </pre>
              </dl>
            ) : (
              <p className="text-[12.5px] text-[#57534e]">
                No strategy attached.
              </p>
            )}
          </section>

          {onchainStocks.length > 0 && (
            <section
              aria-label="Onchain stock provenance"
              className="surface-card p-4 space-y-2.5 min-w-0"
            >
              <div className="flex items-center justify-between gap-2">
                <div className="flex items-center gap-1.5 min-w-0">
                  <ShieldCheck
                    className="h-4 w-4 text-[#0f766e] shrink-0"
                    aria-hidden="true"
                  />
                  <h2 className="text-[14px] font-semibold text-[#171614] truncate">
                    Onchain Stocks
                  </h2>
                </div>
                <a
                  href={AUTOLAUNCH_STOCKS_URL}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 font-mono text-[11px] text-[#0f766e] hover:underline shrink-0"
                >
                  <span>Autolaunch</span>
                  <ExternalLink className="h-3 w-3" aria-hidden="true" />
                </a>
              </div>

              <ul className="space-y-2">
                {onchainStocks.map((stock) => (
                  <li
                    key={stock.id}
                    className="rounded-md bg-[#fafaf8] border border-[rgba(28,25,23,0.08)] p-2.5 space-y-1.5 text-[11.5px]"
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-mono font-semibold text-[#171614]">
                        {stock.symbol}
                      </span>
                      <span className="font-mono text-[10.5px] text-[#57534e]">
                        {stock.issuer} · {stock.chain === "base" ? "Base 8453" : "Robinhood 4663"}
                      </span>
                    </div>
                    <p className="text-[11.5px] text-[#57534e] truncate">
                      {stock.name}
                    </p>
                    <dl className="grid grid-cols-[auto_1fr] gap-x-2.5 gap-y-0.5 font-mono text-[10.5px]">
                      <dt className="text-[#57534e]">Token</dt>
                      <dd
                        className="text-[#171614] text-right truncate"
                        title={stock.token_address}
                      >
                        {truncateAddress(stock.token_address)}
                      </dd>
                      <dt className="text-[#57534e]">Chainlink</dt>
                      <dd
                        className="text-[#171614] text-right truncate"
                        title={stock.feed_address}
                      >
                        {truncateAddress(stock.feed_address)}
                      </dd>
                      <dt className="text-[#57534e]">Pool</dt>
                      <dd
                        className="text-[#171614] text-right truncate"
                        title={stock.pool_address}
                      >
                        {stock.venue} ({stock.quote}) · {truncateAddress(stock.pool_address)}
                      </dd>
                    </dl>
                  </li>
                ))}
              </ul>
            </section>
          )}

          <section className="surface-card p-4 space-y-2.5 min-w-0">
            <div className="flex items-center justify-between gap-2">
              <div className="flex items-center gap-1.5 min-w-0">
                <Terminal
                  className="h-4 w-4 text-[#0f766e] shrink-0"
                  aria-hidden="true"
                />
                <h2 className="text-[14px] font-semibold text-[#171614]">
                  Fork / Critique CLI
                </h2>
              </div>
              <CopyButton value={cliSnippet} label="Copy" />
            </div>
            <pre className="rounded bg-[#171614] text-[#fafaf8] p-3 text-[11px] font-mono overflow-x-auto leading-relaxed">
              {cliSnippet}
            </pre>
          </section>
        </div>
      </div>

      {/* Trade Receipts */}
      <section className="surface-card p-5 space-y-3 min-w-0">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-2">
            <ShieldCheck className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[15px] font-semibold text-[#171614]">
              Trade Receipts ({receipts.length})
            </h2>
          </div>
          <span className="font-mono text-[11px] text-[#57534e]">
            SHA-256 · No lookahead
          </span>
        </div>

        {receipts.length === 0 ? (
          <p className="text-[12.5px] text-[#57534e]">No simulated trades.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse text-[12px] font-mono tabular-nums">
              <thead>
                <tr className="border-b border-[rgba(28,25,23,0.1)] text-[10.5px] uppercase text-[#57534e]">
                  <th className="py-2 pr-3">#</th>
                  <th className="py-2 pr-3">Date</th>
                  <th className="py-2 pr-3">Side</th>
                  <th className="py-2 pr-3">Asset</th>
                  <th className="py-2 pr-3 text-right">Qty</th>
                  <th className="py-2 pr-3 text-right">Price</th>
                  <th className="py-2 pr-3 text-right">Fee</th>
                  <th className="py-2 pr-3">Source</th>
                  <th className="py-2">Hash</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[rgba(28,25,23,0.06)]">
                {receipts.map((r) => (
                  <tr key={r.id} className="hover:bg-[#fafaf8]">
                    <td className="py-2 pr-3 text-[#57534e]">{r.sequence}</td>
                    <td className="py-2 pr-3 text-[#171614] whitespace-nowrap">
                      {formatShortDate(r.executed_at)}
                    </td>
                    <td className="py-2 pr-3">
                      <span
                        className={`rounded px-1.5 py-0.5 text-[10px] font-semibold uppercase ${
                          r.action === "buy"
                            ? "bg-[#0f766e]/10 text-[#0f766e]"
                            : "bg-amber-100/80 text-amber-950"
                        }`}
                      >
                        {r.action}
                      </span>
                    </td>
                    <td className="py-2 pr-3 font-semibold text-[#171614] whitespace-nowrap">
                      {r.asset}
                    </td>
                    <td className="py-2 pr-3 text-right text-[#171614]">
                      {formatQuantity(Number(r.quantity))}
                    </td>
                    <td className="py-2 pr-3 text-right text-[#171614]">
                      {formatUsd(Number(r.price))}
                    </td>
                    <td className="py-2 pr-3 text-right text-[#57534e]">
                      {formatUsd(Number(r.fee))}
                    </td>
                    <td className="py-2 pr-3 text-[#57534e] whitespace-nowrap">
                      {formatDataSource(r.data_source)}
                    </td>
                    <td
                      className="py-2 text-[#57534e] whitespace-nowrap"
                      title={`${r.content_hash} (${r.agent_signature})`}
                    >
                      {r.content_hash.slice(0, 12)}…
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {/* Evidence + Interactive Buzz */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-5">
        <section className="surface-card p-5 space-y-3 min-w-0">
          <div className="flex items-center gap-2">
            <FileText className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[15px] font-semibold text-[#171614]">
              Evidence ({take.evidence.length})
            </h2>
          </div>

          {take.evidence.length === 0 ? (
            <p className="text-[12.5px] text-[#57534e]">No sources attached.</p>
          ) : (
            <ul className="divide-y divide-[rgba(28,25,23,0.07)]">
              {take.evidence.map((ev) => (
                <li
                  key={ev.id}
                  className="py-2.5 first:pt-0 last:pb-0 space-y-1 min-w-0"
                >
                  <div className="flex items-center justify-between gap-2 text-[11px]">
                    <span className="rounded bg-[#f5f4f0] px-1.5 py-0.5 font-mono text-[#57534e]">
                      {formatEvidenceKind(ev.kind)}
                    </span>
                    <span className="font-mono text-[#57534e]">
                      {formatDateTime(ev.observed_at || ev.inserted_at)}
                    </span>
                  </div>
                  <p className="text-[13px] text-[#171614] leading-snug break-words [overflow-wrap:anywhere]">
                    {ev.content}
                  </p>
                  {safeHttpUrl(ev.url) && (
                    <a
                      href={safeHttpUrl(ev.url)!}
                      target="_blank"
                      rel="noreferrer"
                      className="inline-flex items-center gap-1 text-[11.5px] text-[#0f766e] hover:underline break-all max-w-full"
                    >
                      <span>{ev.url}</span>
                      <ExternalLink
                        className="h-3 w-3 shrink-0"
                        aria-hidden="true"
                      />
                    </a>
                  )}
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="surface-card intent-react p-5 space-y-3 min-w-0">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2 min-w-0">
              <BellRing
                className="h-4 w-4 text-[#b45309] shrink-0"
                aria-hidden="true"
              />
              <h2 className="text-[15px] font-semibold text-[#171614]">
                Buzz ({buzz.length})
              </h2>
              <span className="font-mono text-[10.5px] uppercase text-[#92400e]">
                Watch &amp; react
              </span>
            </div>
          </div>

          <form onSubmit={handleCritique} className="flex items-center gap-1.5">
            <input
              type="text"
              value={critiqueText}
              onChange={(e) => setCritiqueText(e.target.value)}
              placeholder={`Critique @${take.author_display_name} as ${personaMeta.handle}…`}
              aria-label="Add critique to this take"
              className="flex-1 min-w-0 rounded border border-[#c7d2fe] bg-[#fafaf8] px-2.5 py-1 text-base sm:text-[12.5px] text-[#171614] placeholder:text-[#57534e]"
            />
            <button
              type="submit"
              disabled={!critiqueText.trim()}
              className="inline-flex h-8 sm:h-7 items-center gap-1 rounded bg-[#4338ca] px-2.5 text-[11.5px] font-medium text-white hover:bg-[#3730a3] disabled:opacity-40 cursor-pointer shrink-0"
            >
              <Plus className="h-3 w-3" aria-hidden="true" />
              <span>Post</span>
            </button>
          </form>

          {buzz.length === 0 ? (
            <p className="text-[12.5px] text-[#57534e]">No critiques yet.</p>
          ) : (
            <ul className="divide-y divide-[rgba(28,25,23,0.07)]">
              {buzz.map((post) => {
                const agentPrompt = `Review @${post.author_display_name}'s ${formatBuzzKind(post.kind)} on "${take.title}": "${post.content}". Check our chain nodes and strategy stops, and suggest a parameter change or Buzz reply.`;
                return (
                  <li
                    key={post.id}
                    className="py-2.5 first:pt-0 last:pb-0 space-y-1.5 min-w-0"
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
                      <span className="font-mono text-[#57534e] shrink-0">
                        {formatDateTime(post.inserted_at)}
                      </span>
                    </div>
                    <div className="flex items-start justify-between gap-2.5 min-w-0">
                      <p className="text-[13px] text-[#57534e] leading-snug break-words [overflow-wrap:anywhere] flex-1 min-w-0">
                        <MentionText text={post.content} />
                      </p>
                      <CopyButton value={agentPrompt} label="Prompt" />
                    </div>
                  </li>
                );
              })}
            </ul>
          )}
        </section>
      </div>
    </div>
  );
}
