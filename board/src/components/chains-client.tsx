"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import {
  Activity,
  ArrowDown,
  ArrowRight,
  BellRing,
  Brain,
  Check,
  CheckCircle2,
  ExternalLink,
  FileText,
  Flame,
  GitBranch,
  LineChart,
  Minus,
  Plus,
  RotateCcw,
  ShieldAlert,
  Sigma,
  SlidersHorizontal,
  Sparkles,
  Target,
  ThumbsDown,
  ThumbsUp,
  TrendingDown,
  TrendingUp,
  User,
  Users,
  Waves,
  X,
  Zap,
} from "lucide-react";
import {
  formatChronosSignalHeadline,
  getForecastBundle,
} from "@/lib/forecasts";
import {
  buildWatchReactItems,
  computeChainConclusion,
  tagLabel,
} from "@/lib/sandbox-logic";
import type {
  AutotakeTake,
  LakeItem,
  LakeResponse,
  ResearchChainTile,
} from "@/lib/types";
import { CopyButton } from "./copy-button";
import {
  PERSONAS,
  useDemoSandbox,
  type ChainNodePolarity,
  type ChainNodeTag,
  type DemoPersonaId,
} from "./demo-sandbox-provider";
import { TakePnlMiniChart } from "./equity-chart";
import {
  formatShortDate,
  formatSignedPct,
  formatStrategyLabel,
} from "./format";
import { SquigglePriorDrawer } from "./squiggle-prior-drawer";

const COMPOSER_TAGS: ChainNodeTag[] = [
  "fact",
  "signal",
  "hype",
  "prior",
  "constraint",
];

function polarityLabel(polarity: ChainNodePolarity): string {
  switch (polarity) {
    case "bullish":
      return "Bullish";
    case "bearish":
      return "Bearish";
    case "risk_cap":
      return "Risk Cap";
    case "noise":
      return "Noise";
  }
}

function NodeIcon({ tag, size = "md" }: { tag: ChainNodeTag; size?: "sm" | "md" }) {
  const cls = size === "sm" ? "h-3.5 w-3.5" : "h-4 w-4";
  switch (tag) {
    case "fact":
      return <CheckCircle2 className={`${cls} text-emerald-700`} aria-hidden="true" />;
    case "signal":
      return <Activity className={`${cls} text-[#0f766e]`} aria-hidden="true" />;
    case "hype":
      return <Flame className={`${cls} text-amber-600`} aria-hidden="true" />;
    case "event":
      return <Zap className={`${cls} text-stone-600`} aria-hidden="true" />;
    case "prior":
      return <Brain className={`${cls} text-sky-700`} aria-hidden="true" />;
    case "constraint":
      return <ShieldAlert className={`${cls} text-rose-700`} aria-hidden="true" />;
  }
}

function tagBoxStyle(tag: ChainNodeTag): string {
  switch (tag) {
    case "fact":
      return "bg-emerald-50 border-emerald-200";
    case "signal":
      return "bg-[#0f766e]/10 border-[#0f766e]/25";
    case "hype":
      return "bg-amber-50 border-amber-200";
    case "event":
      return "bg-stone-100 border-stone-200";
    case "prior":
      return "bg-sky-50 border-sky-200";
    case "constraint":
      return "bg-rose-50 border-rose-200";
  }
}

export function ChainsClient({
  chains: serverChains,
  lake,
  takes: serverTakes,
  backendOk,
  backendError,
  apiUrl,
}: {
  chains: ResearchChainTile[];
  lake: LakeResponse | null;
  takes: AutotakeTake[];
  backendOk: boolean;
  backendError: string | null;
  apiUrl: string;
}) {
  const {
    persona,
    personaMeta,
    setPersona,
    isBlank,
    isDirty,
    resetSandbox,
    announce,
    chainNodes,
    customNodes,
    isNodeSubtracted,
    toggleChainNode,
    removeCustomNode,
    addChainNode,
    pushLakeItemToChain,
    isLakeItemInChain,
    droppedLakeItems,
    getLakeItems,
    dropHeadline,
    getPublicChains,
    getTakes,
  } = useDemoSandbox();

  const [newTag, setNewTag] = useState<ChainNodeTag>("prior");
  const [newPolarity, setNewPolarity] = useState<ChainNodePolarity>("bullish");
  const [newTitle, setNewTitle] = useState("");
  const [squiggleOpen, setSquiggleOpen] = useState(false);
  const [lakeFilter, setLakeFilter] = useState<"all" | "fact" | "signal" | "hype">("all");
  const [headlineInput, setHeadlineInput] = useState("");
  const [headlineHint, setHeadlineHint] = useState<string | null>(null);
  const tabRefs = useRef<(HTMLButtonElement | null)[]>([]);

  useEffect(() => {
    setLakeFilter("all");
    setHeadlineHint(null);
  }, [persona]);

  const chronosLakeItems = useMemo<LakeItem[]>(() => {
    const bundle = getForecastBundle();
    return (["ETH-USD", "BTC-USD", "NVDAc-USD"] as const).flatMap((asset) => {
      const sig = bundle.forecasts[asset];
      if (!sig) return [];
      return [
        {
          id: `chronos-${asset.toLowerCase()}`,
          url: "/api/forecasts",
          title: formatChronosSignalHeadline(sig),
          publisher: `${sig.model_id} · ${sig.license}`,
          label: "signal",
          label_reason: "chronos_2_quantile_forecast",
          label_state: "labelled",
          summary: null,
          excerpt: null,
          public_chain_count: 1,
          arrived_at: bundle.generated_at,
        },
      ];
    });
  }, []);

  const chains = getPublicChains(serverChains);
  const takes = getTakes(serverTakes);
  const allLakeItems = getLakeItems([...chronosLakeItems, ...(lake?.items ?? [])]);

  const activeNodes = useMemo(
    () => chainNodes.filter((n) => !isNodeSubtracted(n.id)),
    [chainNodes, isNodeSubtracted],
  );
  const subtractedNodes = useMemo(
    () => chainNodes.filter((n) => isNodeSubtracted(n.id)),
    [chainNodes, isNodeSubtracted],
  );

  function handleSelectComposerTag(tag: ChainNodeTag) {
    setNewTag(tag);
    if (tag === "constraint") setNewPolarity("risk_cap");
    else if (tag === "hype") setNewPolarity("noise");
    else if (newPolarity === "risk_cap" || newPolarity === "noise") {
      setNewPolarity("bullish");
    }
  }

  function handleAddNode(e: React.FormEvent) {
    e.preventDefault();
    if (!newTitle.trim()) return;
    addChainNode({ tag: newTag, polarity: newPolarity, title: newTitle });
    setNewTitle("");
  }

  function handleDropHeadline(e: React.FormEvent) {
    e.preventDefault();
    const cleaned = headlineInput.trim();
    if (!cleaned) return;
    const norm = cleaned.toLowerCase();
    const existing = allLakeItems.find(
      (i) => (i.title ?? "").trim().toLowerCase() === norm,
    );
    if (existing) {
      setHeadlineHint("Already in Signal Lake");
      announce(`Headline already in Signal Lake: ${cleaned}`);
      if (lakeFilter !== "all" && existing.label && existing.label !== lakeFilter) {
        setLakeFilter("all");
      }
      setHeadlineInput("");
      return;
    }
    const created = dropHeadline(cleaned);
    setHeadlineHint(null);
    setHeadlineInput("");
    if (created && lakeFilter !== "all" && created.label !== lakeFilter) {
      setLakeFilter("all");
    }
  }

  function handleTabKeyDown(
    e: React.KeyboardEvent<HTMLButtonElement>,
    idx: number,
  ) {
    let nextIdx: number | null = null;
    if (e.key === "ArrowRight") nextIdx = (idx + 1) % PERSONAS.length;
    else if (e.key === "ArrowLeft") {
      nextIdx = (idx - 1 + PERSONAS.length) % PERSONAS.length;
    } else if (e.key === "Home") nextIdx = 0;
    else if (e.key === "End") nextIdx = PERSONAS.length - 1;

    if (nextIdx !== null) {
      e.preventDefault();
      setPersona(PERSONAS[nextIdx].id as DemoPersonaId);
      tabRefs.current[nextIdx]?.focus();
    }
  }

  const derived = useMemo(
    () =>
      computeChainConclusion({
        totalNodesCount: chainNodes.length,
        activeNodes,
        subtractedNodes,
        persona,
        isDirty,
      }),
    [chainNodes.length, activeNodes, subtractedNodes, persona, isDirty],
  );

  const watchReactItems = useMemo(
    () =>
      buildWatchReactItems({
        persona,
        customNodes,
        droppedLakeItems,
      }),
    [persona, customNodes, droppedLakeItems],
  );

  const matchedTake = useMemo(() => {
    if (!derived.matcher || takes.length === 0) return null;
    if (derived.matcher === "ETH to hit $5k") {
      return takes.find((t) => t.title === "ETH to hit $5k") ?? null;
    }
    return (
      takes.find((t) =>
        t.title.toLowerCase().includes(derived.matcher!.toLowerCase()),
      ) ?? null
    );
  }, [takes, derived.matcher]);

  const lakeCounts = useMemo(() => {
    const fact = allLakeItems.filter((i) => i.label === "fact").length;
    const signal = allLakeItems.filter((i) => i.label === "signal").length;
    const hype = allLakeItems.filter((i) => i.label === "hype").length;
    return { arrived: allLakeItems.length, fact, signal, hype };
  }, [allLakeItems]);

  const filteredLakeItems = useMemo(() => {
    if (lakeFilter === "all") return allLakeItems;
    return allLakeItems.filter((item) => item.label === lakeFilter);
  }, [allLakeItems, lakeFilter]);

  const topTakes = useMemo(() => {
    return [...takes]
      .filter(
        (t) =>
          t.strategy &&
          t.portfolio &&
          Array.isArray(t.portfolio.valuations) &&
          t.portfolio.valuations.length >= 2,
      )
      .sort(
        (a, b) =>
          Number(b.portfolio?.total_return_pct ?? 0) -
          Number(a.portfolio?.total_return_pct ?? 0),
      )
      .slice(0, 3);
  }, [takes]);

  return (
    <div className="space-y-6 min-w-0">
      {/* Compact Header */}
      <div className="flex flex-col sm:flex-row sm:items-end justify-between gap-4">
        <div className="min-w-0">
          <h1 className="text-[24px] font-semibold tracking-[-0.025em] text-[#171614]">
            Cause-Effect Chains
          </h1>
          <p className="text-[14px] text-[#57534e] mt-0.5">
            {isBlank
              ? "Blank slate · Add nodes, drop headlines, or switch to a live user."
              : `Viewing as ${personaMeta.shortLabel} (${personaMeta.role}).`}
          </p>
          <div className="flex flex-wrap items-center gap-x-4 gap-y-1 mt-1.5 text-[12px]">
            <span className="inline-flex items-center gap-1.5 font-medium text-[#4338ca]">
              <span
                className="h-2 w-2 rounded-full bg-[#4f46e5] shrink-0"
                aria-hidden="true"
              />
              <SlidersHorizontal className="h-3 w-3 shrink-0" aria-hidden="true" />
              <span>You configure</span>
              <span className="font-normal text-[#57534e]">
                priors, stops, takes
              </span>
            </span>
            <span className="inline-flex items-center gap-1.5 font-medium text-[#92400e]">
              <span
                className="h-2 w-2 rounded-full bg-[#d97706] shrink-0"
                aria-hidden="true"
              />
              <BellRing className="h-3 w-3 shrink-0" aria-hidden="true" />
              <span>Watch &amp; react</span>
              <span className="font-normal text-[#57534e]">
                signals, friends, prompts
              </span>
            </span>
          </div>
        </div>

        <div className="grid grid-cols-3 sm:flex items-stretch gap-2 text-[12px] font-mono tabular-nums shrink-0">
          <div className="surface-card px-3 py-1.5 flex items-center gap-2">
            <GitBranch className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
            <div>
              <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                Chains
              </span>
              <span className="text-[15px] font-semibold text-[#171614]">
                {chains.length}
              </span>
            </div>
          </div>
          <div className="surface-card px-3 py-1.5 flex items-center gap-2">
            <LineChart className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
            <div>
              <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                Takes
              </span>
              <span className="text-[15px] font-semibold text-[#171614]">
                {takes.length}
              </span>
            </div>
          </div>
          <div className="surface-card px-3 py-1.5 flex items-center gap-2">
            <Waves className="h-3.5 w-3.5 text-[#0f766e] shrink-0" aria-hidden="true" />
            <div>
              <span className="block text-[10px] text-[#57534e] uppercase leading-none">
                Lake
              </span>
              <span className="text-[15px] font-semibold text-[#0f766e]">
                {lakeCounts.arrived}
              </span>
            </div>
          </div>
        </div>
      </div>

      {backendError && (
        <div className="rounded-lg border border-amber-300/80 bg-amber-50/80 px-4 py-2.5 text-[13px] text-amber-950">
          API unreachable ({apiUrl})
        </div>
      )}

      {/* Interactive Chain Composition */}
      <section
        aria-label="Chain composition"
        className="surface-card p-4 sm:p-5 space-y-4 min-w-0"
      >
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-2 min-w-0">
            <GitBranch className="h-4 w-4 text-[#0f766e] shrink-0" aria-hidden="true" />
            <h2 className="text-[15px] font-semibold text-[#171614]">
              {personaMeta.chainTitle}
            </h2>
            <span className="inline-flex items-center gap-1 rounded bg-[#0f766e]/10 px-1.5 py-0.5 font-mono text-[11px] font-medium text-[#0f766e] tabular-nums">
              <Plus className="h-3 w-3" aria-hidden="true" />
              {activeNodes.length}
            </span>
            <span className="inline-flex items-center gap-1 rounded bg-stone-100 px-1.5 py-0.5 font-mono text-[11px] font-medium text-[#57534e] tabular-nums">
              <Minus className="h-3 w-3" aria-hidden="true" />
              {subtractedNodes.length}
            </span>
            {isDirty && (
              <button
                type="button"
                onClick={resetSandbox}
                title="Reset unsaved edits"
                className="inline-flex items-center gap-1 rounded border border-[rgba(28,25,23,0.12)] px-1.5 py-0.5 text-[11px] text-[#57534e] hover:text-[#171614] cursor-pointer"
              >
                <RotateCcw className="h-3 w-3" aria-hidden="true" />
                <span>Reset</span>
              </button>
            )}
          </div>

          <div
            role="tablist"
            aria-label="View as persona"
            className="flex flex-wrap items-center gap-1 rounded-lg bg-[#f3f2ee] p-1 max-w-full"
          >
            {PERSONAS.map((p, idx) => {
              const active = persona === p.id;
              return (
                <button
                  key={p.id}
                  ref={(el) => {
                    tabRefs.current[idx] = el;
                  }}
                  type="button"
                  role="tab"
                  tabIndex={active ? 0 : -1}
                  aria-selected={active}
                  onClick={() => setPersona(p.id as DemoPersonaId)}
                  onKeyDown={(e) => handleTabKeyDown(e, idx)}
                  className={`rounded-md px-2.5 py-1 text-[12px] font-medium transition-colors cursor-pointer whitespace-nowrap ${
                    active
                      ? "bg-[#0f766e] text-white shadow-xs"
                      : "text-[#57534e] hover:text-[#171614]"
                  }`}
                >
                  {p.shortLabel}
                </button>
              );
            })}
          </div>
        </div>

        <div className="grid grid-cols-1 lg:grid-cols-12 gap-5 items-start">
          {/* Nodes + Inline Composer */}
          <div className="lg:col-span-7 min-w-0 space-y-2.5">
            {chainNodes.length === 0 ? (
              <div className="rounded-lg border border-dashed border-[rgba(28,25,23,0.18)] bg-[#fafaf8] p-6 text-center space-y-3">
                <p className="text-[13.5px] font-medium text-[#171614]">
                  No nodes yet — add your first Fact, Signal, or Prior below.
                </p>
                <div className="flex flex-wrap items-center justify-center gap-2">
                  <button
                    type="button"
                    onClick={() => setPersona("user_1")}
                    className="inline-flex items-center gap-1.5 rounded-md bg-[#0f766e] px-3 py-1.5 text-[12px] font-medium text-white hover:bg-[#115e59] cursor-pointer"
                  >
                    <User className="h-3.5 w-3.5" aria-hidden="true" />
                    <span>Load User 1 · ALPHA</span>
                  </button>
                  <button
                    type="button"
                    onClick={() => setPersona("user_2")}
                    className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
                  >
                    <span>User 2 · BETA</span>
                  </button>
                  <button
                    type="button"
                    onClick={() => setPersona("user_3")}
                    className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
                  >
                    <span>User 3 · GAMMA</span>
                  </button>
                </div>
              </div>
            ) : (
              <ol className="space-y-1.5">
                {chainNodes.map((node, idx) => {
                  const subtracted = isNodeSubtracted(node.id);
                  const isPersonal = node.origin !== "public";
                  const isCustom = node.origin === "custom";
                  return (
                    <li key={node.id} className="space-y-1">
                      <div
                        className={`w-full rounded-lg border px-3 py-2 flex items-center justify-between gap-2 transition-colors min-w-0 ${
                          subtracted
                            ? "border-dashed border-[rgba(28,25,23,0.16)] bg-[#fafaf8] opacity-65"
                            : isPersonal
                              ? "border-[#c7d2fe] bg-[#eef2ff]/60 intent-configure"
                              : "border-[rgba(28,25,23,0.1)] bg-white hover:border-[rgba(28,25,23,0.22)]"
                        }`}
                      >
                        <button
                          type="button"
                          onClick={() => toggleChainNode(node.id)}
                          aria-pressed={!subtracted}
                          aria-label={`${subtracted ? "Include" : "Subtract"} ${tagLabel(node.tag)} node: ${node.title}`}
                          className="flex-1 min-w-0 text-left flex items-center justify-between gap-3 cursor-pointer rounded"
                        >
                          <div className="flex items-center gap-2.5 min-w-0 flex-1">
                            <span
                              title={tagLabel(node.tag)}
                              className={`flex h-7 w-7 items-center justify-center rounded-md border shrink-0 ${tagBoxStyle(node.tag)}`}
                            >
                              <NodeIcon tag={node.tag} size="sm" />
                            </span>
                            <div className="min-w-0 flex-1">
                              <span className="flex flex-wrap items-center gap-1.5 text-[10px] font-mono uppercase tracking-[0.04em] text-[#57534e]">
                                <span>{tagLabel(node.tag)}</span>
                                {node.originLabel && (
                                  <span
                                    className={
                                      isPersonal
                                        ? "text-[#4338ca] font-semibold"
                                        : ""
                                    }
                                  >
                                    · {node.originLabel}
                                  </span>
                                )}
                                {node.polarity === "bearish" && (
                                  <TrendingDown
                                    className="h-3 w-3 text-[#b91c1c]"
                                    aria-hidden="true"
                                  />
                                )}
                              </span>
                              <span
                                className={`block text-[13px] font-medium leading-snug break-words [overflow-wrap:anywhere] ${
                                  subtracted
                                    ? "line-through text-[#57534e]"
                                    : "text-[#171614]"
                                }`}
                              >
                                {node.title}
                              </span>
                            </div>
                          </div>

                          <span
                            className={`flex h-6 w-6 items-center justify-center rounded-full shrink-0 transition-colors ${
                              subtracted
                                ? "bg-stone-200/80 text-stone-700"
                                : isPersonal
                                  ? "bg-[#e0e7ff] text-[#4338ca]"
                                  : "bg-[#0f766e]/10 text-[#0f766e]"
                            }`}
                          >
                            {subtracted ? (
                              <Minus className="h-3 w-3" aria-hidden="true" />
                            ) : (
                              <Plus className="h-3 w-3" aria-hidden="true" />
                            )}
                          </span>
                        </button>

                        {isCustom && (
                          <button
                            type="button"
                            onClick={() => removeCustomNode(node.id)}
                            title="Remove custom node"
                            aria-label={`Remove custom node: ${node.title}`}
                            className="flex h-6 w-6 items-center justify-center rounded-full text-[#57534e] hover:bg-rose-50 hover:text-[#b91c1c] shrink-0 cursor-pointer"
                          >
                            <X className="h-3.5 w-3.5" aria-hidden="true" />
                          </button>
                        )}
                      </div>

                      {idx < chainNodes.length - 1 && (
                        <div className="flex justify-center text-[#a8a29e]">
                          <ArrowDown className="h-3 w-3" aria-hidden="true" />
                        </div>
                      )}
                    </li>
                  );
                })}
              </ol>
            )}

            {/* Inline + Add Your Own Node Composer (You Configure) */}
            <form
              onSubmit={handleAddNode}
              aria-label="Add your own node to the chain"
              className="rounded-lg border border-[#c7d2fe] bg-[#eef2ff]/45 intent-configure p-2.5 space-y-2"
            >
              <div className="flex flex-wrap items-center justify-between gap-2 text-[10.5px] font-mono uppercase text-[#4338ca]">
                <span className="inline-flex items-center gap-1.5 font-semibold">
                  <SlidersHorizontal className="h-3 w-3 shrink-0" aria-hidden="true" />
                  <span>You configure · add node</span>
                </span>
                <div className="flex items-center gap-2">
                  <span className="hidden sm:inline text-[#57534e] normal-case font-sans">
                    Click any node above to include or drop
                  </span>
                  <button
                    type="button"
                    onClick={() => setSquiggleOpen((v) => !v)}
                    aria-expanded={squiggleOpen}
                    className={`inline-flex items-center gap-1 rounded border px-2 py-0.5 text-[10.5px] font-mono normal-case font-medium transition-colors cursor-pointer ${
                      squiggleOpen
                        ? "border-[#4338ca] bg-[#4338ca] text-white"
                        : "border-[#c7d2fe] bg-white text-[#4338ca] hover:bg-[#eef2ff]"
                    }`}
                  >
                    <Sigma className="h-3 w-3 shrink-0" aria-hidden="true" />
                    <span>Squiggle prior</span>
                  </button>
                </div>
              </div>

              {squiggleOpen && (
                <SquigglePriorDrawer
                  onAddPrior={(summary, pol) => {
                    addChainNode({
                      tag: "prior",
                      polarity: pol,
                      title: summary,
                    });
                    setSquiggleOpen(false);
                  }}
                />
              )}

              <div className="flex flex-wrap sm:flex-nowrap items-center gap-1.5">
                <div className="flex items-center gap-1 shrink-0" role="group" aria-label="Node type">
                  {COMPOSER_TAGS.map((t) => (
                    <button
                      key={t}
                      type="button"
                      onClick={() => handleSelectComposerTag(t)}
                      title={tagLabel(t)}
                      aria-label={`Node type: ${tagLabel(t)}`}
                      aria-pressed={newTag === t}
                      className={`flex h-7 w-7 items-center justify-center rounded border transition-colors cursor-pointer ${
                        newTag === t
                          ? `${tagBoxStyle(t)} ring-1 ring-[#4338ca]`
                          : "border-transparent hover:bg-white"
                      }`}
                    >
                      <NodeIcon tag={t} size="sm" />
                    </button>
                  ))}
                </div>

                <button
                  type="button"
                  onClick={() =>
                    setNewPolarity((prev) =>
                      prev === "bullish"
                        ? "bearish"
                        : prev === "bearish"
                          ? "risk_cap"
                          : "bullish",
                    )
                  }
                  title="Toggle directional impact"
                  aria-label={`Impact: ${polarityLabel(newPolarity)}`}
                  className={`flex h-7 px-2 items-center gap-1 rounded border text-[11px] font-mono shrink-0 cursor-pointer ${
                    newPolarity === "bullish"
                      ? "border-[#0f766e]/30 bg-[#0f766e]/10 text-[#0f766e]"
                      : newPolarity === "bearish"
                        ? "border-rose-200 bg-rose-50 text-rose-800"
                        : "border-amber-200 bg-amber-50 text-amber-900"
                  }`}
                >
                  {newPolarity === "bullish" ? (
                    <>
                      <TrendingUp className="h-3 w-3" aria-hidden="true" />
                      <span>Bull</span>
                    </>
                  ) : newPolarity === "bearish" ? (
                    <>
                      <TrendingDown className="h-3 w-3" aria-hidden="true" />
                      <span>Bear</span>
                    </>
                  ) : (
                    <>
                      <ShieldAlert className="h-3 w-3" aria-hidden="true" />
                      <span>Cap</span>
                    </>
                  )}
                </button>

                <input
                  type="text"
                  value={newTitle}
                  onChange={(e) => setNewTitle(e.target.value)}
                  placeholder="Add your own prior, stop, or signal…"
                  aria-label="New node text"
                  className="flex-1 min-w-[140px] rounded border border-[#c7d2fe] bg-white px-2.5 py-1 text-base sm:text-[12.5px] text-[#171614] placeholder:text-[#57534e]"
                />

                <button
                  type="submit"
                  disabled={!newTitle.trim()}
                  aria-label="Add node to chain"
                  className="inline-flex h-8 sm:h-7 items-center gap-1 rounded bg-[#4338ca] px-2.5 text-[12px] font-medium text-white hover:bg-[#3730a3] disabled:opacity-40 cursor-pointer shrink-0"
                >
                  <Plus className="h-3.5 w-3.5" aria-hidden="true" />
                  <span>Add</span>
                </button>
              </div>
            </form>
          </div>

          {/* Right Rail: Dynamic Conclusion + Watch & React Prompts */}
          <div className="lg:col-span-5 min-w-0 space-y-3.5">
            <div className="rounded-lg border border-[rgba(15,118,110,0.22)] bg-[#fafaf8] p-4 space-y-4 min-w-0">
            <div className="flex items-center justify-between gap-2">
              <span className="inline-flex items-center gap-1.5 font-mono text-[11px] uppercase font-semibold text-[#0f766e]">
                <Target className="h-3.5 w-3.5" aria-hidden="true" />
                Conclusion
              </span>
              <CopyButton value={derived.cliCommand} label="Copy CLI" />
            </div>

            <div className="space-y-1.5 min-w-0">
              <h3 className="text-[17px] font-semibold tracking-[-0.015em] text-[#171614] break-words">
                {derived.headline}
              </h3>
              <p className="font-mono text-[11.5px] text-[#57534e] break-words">
                {derived.dslSummary}
              </p>
            </div>

            <div className="space-y-1">
              <div className="flex items-center justify-between text-[11px] font-mono tabular-nums">
                <span className="text-[#57534e] uppercase">Conviction</span>
                <span
                  className={`font-semibold ${
                    derived.tone === "bull"
                      ? "text-[#0f766e]"
                      : derived.tone === "bear"
                        ? "text-[#b91c1c]"
                        : "text-[#b45309]"
                  }`}
                >
                  {derived.conviction}%
                </span>
              </div>
              <div className="h-2 w-full rounded-full bg-stone-200/80 overflow-hidden">
                <div
                  className={`h-full rounded-full transition-all duration-200 ${
                    derived.tone === "bull"
                      ? "bg-[#0f766e]"
                      : derived.tone === "bear"
                        ? "bg-[#b91c1c]"
                        : "bg-amber-600"
                  }`}
                  style={{ width: `${derived.conviction}%` }}
                />
              </div>
            </div>

            {derived.diffChips.length > 0 && (
              <div className="flex flex-wrap items-center gap-1.5 min-w-0">
                {derived.diffChips.map((d, i) => (
                  <span
                    key={`${d.label}-${i}`}
                    className={`inline-flex items-center gap-1 rounded-md px-2 py-0.5 text-[11px] font-medium max-w-full break-words [overflow-wrap:anywhere] ${
                      d.kind === "add"
                        ? "bg-[#0f766e]/10 text-[#0f766e]"
                        : d.kind === "warn"
                          ? "bg-rose-100/80 text-rose-900"
                          : "bg-amber-100/80 text-amber-950"
                    }`}
                  >
                    {d.kind === "add" ? (
                      <Plus className="h-3 w-3 shrink-0" aria-hidden="true" />
                    ) : d.kind === "warn" ? (
                      <Flame className="h-3 w-3 shrink-0" aria-hidden="true" />
                    ) : (
                      <Minus className="h-3 w-3 shrink-0" aria-hidden="true" />
                    )}
                    <span className="min-w-0">{d.label}</span>
                  </span>
                ))}
              </div>
            )}

            {matchedTake ? (
              <div className="pt-3 border-t border-[rgba(28,25,23,0.08)] space-y-2">
                <span className="inline-flex items-center gap-1.5 font-mono text-[10.5px] uppercase text-[#57534e]">
                  <Sparkles className="h-3 w-3 text-[#0f766e]" aria-hidden="true" />
                  Matching Autotake
                </span>
                <Link
                  href={`/takes/${matchedTake.id}`}
                  className="flex items-center justify-between gap-3 rounded-md bg-white border border-[rgba(28,25,23,0.1)] hover:border-[#0f766e]/40 p-3 transition-colors"
                >
                  <div className="min-w-0">
                    <span className="block text-[13px] font-semibold text-[#171614] truncate">
                      {matchedTake.title}
                    </span>
                    <span className="block text-[11.5px] font-mono text-[#0f766e] font-medium">
                      {matchedTake.strategy
                        ? formatStrategyLabel(matchedTake.strategy.type)
                        : "Forecast"}{" "}
                      ·{" "}
                      {matchedTake.portfolio
                        ? formatSignedPct(
                            Number(matchedTake.portfolio.total_return_pct),
                          )
                        : "0 trades"}
                    </span>
                  </div>
                  <span className="flex h-7 w-7 items-center justify-center rounded-md bg-[#0f766e] text-white shrink-0">
                    <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
                  </span>
                </Link>
              </div>
            ) : (
              <div className="pt-3 border-t border-[rgba(28,25,23,0.08)] flex items-center justify-between gap-2 text-[12px] text-[#57534e]">
                <span className="inline-flex items-center gap-1.5">
                  <Brain className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
                  <span>Ready to publish as a Take</span>
                </span>
                <Link
                  href="/board"
                  className="font-medium text-[#0f766e] hover:underline shrink-0"
                >
                  Autotake →
                </Link>
              </div>
            )}
            </div>

            {/* Watch & React Card (Amber) */}
            <div
              aria-label="Watch and react agent prompts"
              className="rounded-lg border border-[#fde68a] bg-[#fffbeb]/65 intent-react p-4 space-y-3 min-w-0"
            >
              <div className="flex items-center justify-between gap-2">
                <span className="inline-flex items-center gap-1.5 font-mono text-[11px] uppercase font-semibold text-[#92400e]">
                  <BellRing
                    className="h-3.5 w-3.5 text-[#b45309] shrink-0"
                    aria-hidden="true"
                  />
                  <span>Watch &amp; React</span>
                </span>
                <span className="font-mono text-[10.5px] text-[#92400e]">
                  Prompt your agent
                </span>
              </div>

              <ul className="divide-y divide-[#fde68a]/80">
                {watchReactItems.map((item) => (
                  <li
                    key={item.id}
                    className="py-2 first:pt-0 last:pb-0 flex items-start justify-between gap-2.5 min-w-0"
                  >
                    <div className="flex items-start gap-2 min-w-0 flex-1">
                      <span className="mt-0.5 flex h-5 w-5 items-center justify-center rounded bg-amber-100/90 text-[#b45309] shrink-0">
                        {item.kind === "friend_take" ? (
                          <Users className="h-3 w-3" aria-hidden="true" />
                        ) : item.kind === "macro_alert" ? (
                          <BellRing className="h-3 w-3" aria-hidden="true" />
                        ) : (
                          <Zap className="h-3 w-3" aria-hidden="true" />
                        )}
                      </span>
                      <div className="min-w-0 flex-1 space-y-1">
                        <span className="block text-[12.5px] font-medium leading-snug text-[#171614] break-words [overflow-wrap:anywhere]">
                          {item.trigger}
                        </span>
                        <div className="flex flex-wrap items-center gap-1 font-mono text-[10.5px]">
                          <span className="text-[#92400e]">Affects</span>
                          {item.tickers.map((ticker) => (
                            <span
                              key={ticker}
                              className="rounded bg-white/90 border border-[#fde68a] px-1.5 py-0.2 text-[#171614] font-semibold"
                            >
                              {ticker}
                            </span>
                          ))}
                        </div>
                      </div>
                    </div>

                    <CopyButton value={item.prompt} label="Prompt" />
                  </li>
                ))}
              </ul>
            </div>
          </div>
        </div>
      </section>

      {/* Live Public Chains + Interactive Signal Lake */}
      <div className="grid grid-cols-1 xl:grid-cols-3 gap-5 items-start">
        <section className="xl:col-span-2 min-w-0 space-y-3">
          <div className="flex items-center justify-between gap-3">
            <div className="flex items-center gap-2">
              <GitBranch className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
              <h2 className="text-[15px] font-semibold text-[#171614]">
                Public Chains
              </h2>
            </div>
            {backendOk && (
              <a
                href={`${apiUrl}/explore`}
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1 text-[12px] font-medium text-[#0f766e] hover:underline"
              >
                <span>Canvas</span>
                <ExternalLink className="h-3 w-3" aria-hidden="true" />
              </a>
            )}
          </div>

          {chains.length === 0 ? (
            <div className="surface-card p-6 text-center space-y-2.5">
              <p className="text-[13px] text-[#57534e]">
                No public chains followed yet in blank-slate mode.
              </p>
              <button
                type="button"
                onClick={() => setPersona("user_1")}
                className="inline-flex items-center gap-1.5 rounded-md border border-[rgba(28,25,23,0.14)] bg-white px-3 py-1.5 text-[12px] font-medium text-[#171614] hover:bg-[#f5f4f0] cursor-pointer"
              >
                <User className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
                <span>Switch to User 1 · ALPHA</span>
              </button>
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              {chains.map((chain) => {
                const body = (
                  <>
                    <div className="space-y-1.5 min-w-0">
                      <div className="flex items-center justify-between gap-2 text-[11px] font-mono">
                        <span className="rounded bg-[#0f766e]/10 px-1.5 py-0.5 text-[#0f766e] capitalize font-medium">
                          {chain.mode}
                        </span>
                        <span className="text-[#57534e]">
                          r{chain.revision} ·{" "}
                          {formatShortDate(chain.published_at || chain.updated_at)}
                        </span>
                      </div>
                      <h3 className="text-[15px] font-semibold text-[#171614] flex items-start gap-1.5 min-w-0">
                        <span className="min-w-0 break-words [overflow-wrap:anywhere]">
                          {chain.title}
                        </span>
                        {backendOk && (
                          <ExternalLink
                            className="h-3.5 w-3.5 text-[#57534e] shrink-0 mt-1"
                            aria-hidden="true"
                          />
                        )}
                      </h3>
                      {chain.claim && (
                        <p className="text-[12.5px] text-[#57534e] line-clamp-2 break-words [overflow-wrap:anywhere]">
                          {chain.claim}
                        </p>
                      )}
                    </div>

                    <div className="flex items-center gap-3 pt-2 border-t border-[rgba(28,25,23,0.07)] text-[11.5px] font-mono tabular-nums text-[#57534e]">
                      <span className="inline-flex items-center gap-1">
                        <FileText className="h-3 w-3" aria-hidden="true" />
                        {chain.source_count}
                      </span>
                      <span className="inline-flex items-center gap-1 text-emerald-800">
                        <ThumbsUp className="h-3 w-3" aria-hidden="true" />
                        {chain.supporting_count}
                      </span>
                      <span className="inline-flex items-center gap-1 text-amber-800">
                        <ThumbsDown className="h-3 w-3" aria-hidden="true" />
                        {chain.disputing_count}
                      </span>
                    </div>
                  </>
                );

                return backendOk ? (
                  <a
                    key={chain.id}
                    href={`${apiUrl}/chains/${chain.id}`}
                    target="_blank"
                    rel="noreferrer"
                    className="surface-card surface-card-interactive p-4 flex flex-col justify-between gap-3 min-w-0"
                  >
                    {body}
                  </a>
                ) : (
                  <article
                    key={chain.id}
                    className="surface-card p-4 flex flex-col justify-between gap-3 min-w-0"
                  >
                    {body}
                  </article>
                );
              })}
            </div>
          )}
        </section>

        {/* Interactive Signal Lake (Watch & React) */}
        <aside className="surface-card intent-react p-4 space-y-3 min-w-0">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2 min-w-0">
              <Waves className="h-4 w-4 text-[#b45309] shrink-0" aria-hidden="true" />
              <h2 className="text-[15px] font-semibold text-[#171614]">
                Signal Lake
              </h2>
              <span className="font-mono text-[10.5px] uppercase text-[#92400e]">
                Watch
              </span>
            </div>
            {backendOk && (
              <a
                href={`${apiUrl}/lake`}
                target="_blank"
                rel="noreferrer"
                className="inline-flex items-center gap-1 text-[12px] font-medium text-[#0f766e] hover:underline"
              >
                <span>Open</span>
                <ExternalLink className="h-3 w-3" aria-hidden="true" />
              </a>
            )}
          </div>

          <div className="grid grid-cols-3 gap-2 font-mono tabular-nums text-[11px]">
            <button
              type="button"
              onClick={() =>
                setLakeFilter(lakeFilter === "fact" ? "all" : "fact")
              }
              aria-pressed={lakeFilter === "fact"}
              className={`rounded-md border p-2 flex flex-col items-center gap-0.5 cursor-pointer transition-colors ${
                lakeFilter === "fact"
                  ? "border-emerald-500 bg-emerald-50"
                  : "border-emerald-200 bg-emerald-50/50"
              }`}
            >
              <CheckCircle2 className="h-3.5 w-3.5 text-emerald-700" aria-hidden="true" />
              <span className="text-[10px] uppercase text-emerald-900">Fact</span>
              <span className="text-[14px] font-semibold text-emerald-950">
                {lakeCounts.fact}
              </span>
            </button>
            <button
              type="button"
              onClick={() =>
                setLakeFilter(lakeFilter === "signal" ? "all" : "signal")
              }
              aria-pressed={lakeFilter === "signal"}
              className={`rounded-md border p-2 flex flex-col items-center gap-0.5 cursor-pointer transition-colors ${
                lakeFilter === "signal"
                  ? "border-[#0f766e] bg-[#0f766e]/10"
                  : "border-[#0f766e]/25 bg-[#0f766e]/5"
              }`}
            >
              <Activity className="h-3.5 w-3.5 text-[#0f766e]" aria-hidden="true" />
              <span className="text-[10px] uppercase text-[#0f766e]">Signal</span>
              <span className="text-[14px] font-semibold text-[#171614]">
                {lakeCounts.signal}
              </span>
            </button>
            <button
              type="button"
              onClick={() =>
                setLakeFilter(lakeFilter === "hype" ? "all" : "hype")
              }
              aria-pressed={lakeFilter === "hype"}
              className={`rounded-md border p-2 flex flex-col items-center gap-0.5 cursor-pointer transition-colors ${
                lakeFilter === "hype"
                  ? "border-amber-500 bg-amber-50"
                  : "border-amber-200 bg-amber-50/50"
              }`}
            >
              <Flame className="h-3.5 w-3.5 text-amber-600" aria-hidden="true" />
              <span className="text-[10px] uppercase text-amber-900">Hype</span>
              <span className="text-[14px] font-semibold text-amber-950">
                {lakeCounts.hype}
              </span>
            </button>
          </div>

          {filteredLakeItems.length === 0 ? (
            <p className="text-[12px] text-[#57534e] text-center py-2">
              {allLakeItems.length === 0
                ? "Drop a headline below to auto-classify it."
                : "No items match this filter."}
            </p>
          ) : (
            <ul className="divide-y divide-[rgba(28,25,23,0.07)] max-h-64 overflow-y-auto overscroll-contain">
              {filteredLakeItems.map((item) => {
                const tag: ChainNodeTag =
                  item.label === "fact"
                    ? "fact"
                    : item.label === "hype"
                      ? "hype"
                      : "signal";
                const added = isLakeItemInChain(item.id);
                return (
                  <li
                    key={item.id}
                    className="py-2 first:pt-0 last:pb-0 flex items-center justify-between gap-2 min-w-0"
                  >
                    <div className="flex items-center gap-2 min-w-0 flex-1">
                      <span
                        className={`flex h-6 w-6 items-center justify-center rounded border shrink-0 ${tagBoxStyle(tag)}`}
                      >
                        <NodeIcon tag={tag} size="sm" />
                      </span>
                      <div className="min-w-0 flex-1">
                        <span
                          title={item.title || item.url}
                          className="block text-[12px] font-medium text-[#171614] line-clamp-2 break-words [overflow-wrap:anywhere]"
                        >
                          {item.title || item.url}
                        </span>
                        <span className="block text-[10.5px] font-mono text-[#57534e] truncate">
                          {item.publisher ?? tagLabel(tag)}
                        </span>
                      </div>
                    </div>
                    <button
                      type="button"
                      onClick={() => pushLakeItemToChain(item)}
                      disabled={added}
                      title={added ? "In chain" : "Add to chain"}
                      aria-label={
                        added
                          ? "Added to chain"
                          : `Add "${item.title || item.url}" to chain`
                      }
                      className={`flex h-6 w-6 items-center justify-center rounded-full shrink-0 transition-colors ${
                        added
                          ? "bg-emerald-100 text-emerald-800 cursor-default"
                          : "bg-[#f5f4f0] text-[#57534e] hover:bg-[#0f766e] hover:text-white cursor-pointer"
                      }`}
                    >
                      {added ? (
                        <Check className="h-3 w-3" aria-hidden="true" />
                      ) : (
                        <Plus className="h-3 w-3" aria-hidden="true" />
                      )}
                    </button>
                  </li>
                );
              })}
            </ul>
          )}

          {/* Drop a Headline Toy */}
          <div className="pt-2 border-t border-[rgba(28,25,23,0.08)] space-y-1">
            <form
              onSubmit={handleDropHeadline}
              className="flex items-center gap-1.5"
            >
              <input
                type="text"
                value={headlineInput}
                onChange={(e) => {
                  setHeadlineInput(e.target.value);
                  if (headlineHint) setHeadlineHint(null);
                }}
                placeholder="Drop headline to auto-tag…"
                aria-label="Drop a headline into Signal Lake"
                className="flex-1 min-w-0 rounded border border-[rgba(28,25,23,0.12)] bg-[#fafaf8] px-2.5 py-1 text-base sm:text-[12px] text-[#171614] placeholder:text-[#57534e]"
              />
              <button
                type="submit"
                disabled={!headlineInput.trim()}
                aria-label="Classify and drop headline"
                className="inline-flex h-8 sm:h-7 items-center gap-1 rounded bg-[#171614] px-2.5 text-[11.5px] font-medium text-white hover:bg-[#292524] disabled:opacity-40 cursor-pointer shrink-0"
              >
                <Plus className="h-3 w-3" aria-hidden="true" />
                <span>Drop</span>
              </button>
            </form>
            {headlineHint && (
              <p className="text-[11px] font-mono text-[#57534e]">
                {headlineHint}
              </p>
            )}
          </div>
        </aside>
      </div>

      {/* Autotake Progression Strip */}
      <section className="surface-card p-4 sm:p-5 space-y-3.5 min-w-0">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex items-center gap-2">
            <Sparkles className="h-4 w-4 text-[#0f766e]" aria-hidden="true" />
            <h2 className="text-[15px] font-semibold text-[#171614]">
              Autotake
            </h2>
            <span className="hidden sm:inline text-[12.5px] text-[#57534e]">
              Personal edge → paper portfolios
            </span>
          </div>

          <Link
            href="/board"
            className="inline-flex items-center gap-1.5 rounded-lg bg-[#0f766e] px-3 py-1.5 text-[12px] font-medium text-white hover:bg-[#115e59] shrink-0"
          >
            <span>All takes ({takes.length})</span>
            <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
          </Link>
        </div>

        {topTakes.length > 0 ? (
          <div className="grid grid-cols-1 md:grid-cols-3 gap-3">
            {topTakes.map((take, idx) => (
              <Link
                key={take.id}
                href={`/takes/${take.id}`}
                className="rounded-lg border border-[rgba(28,25,23,0.09)] bg-[#fafaf8] hover:bg-white hover:border-[rgba(28,25,23,0.18)] p-3.5 flex flex-col justify-between gap-2.5 transition-colors min-w-0"
              >
                <div className="space-y-1 min-w-0">
                  <div className="flex items-center justify-between gap-2 text-[11px] font-mono">
                    <span className="inline-flex items-center gap-1.5 min-w-0">
                      <span className="rounded bg-[#171614] px-1.5 py-0.5 text-[#fafaf8] font-semibold shrink-0">
                        #{idx + 1}
                      </span>
                      <span className="font-semibold text-[#171614] truncate">
                        {take.author_display_name}
                      </span>
                    </span>
                    <span
                      className={`font-semibold shrink-0 ${
                        Number(take.portfolio?.total_return_pct ?? 0) >= 0
                          ? "text-[#0f766e]"
                          : "text-[#b91c1c]"
                      }`}
                    >
                      {take.portfolio
                        ? formatSignedPct(
                            Number(take.portfolio.total_return_pct),
                          )
                        : "—"}
                    </span>
                  </div>
                  <h3
                    title={take.title}
                    className="text-[13.5px] font-semibold text-[#171614] leading-snug line-clamp-1 break-words"
                  >
                    {take.title}
                  </h3>
                </div>

                <TakePnlMiniChart
                  valuations={take.portfolio?.valuations ?? []}
                  width={220}
                  height={40}
                  label={`Paper return curve for ${take.title}`}
                />
              </Link>
            ))}
          </div>
        ) : (
          <div className="rounded-lg border border-dashed border-[rgba(28,25,23,0.15)] bg-[#fafaf8] p-4 flex flex-wrap items-center justify-between gap-3 text-[12.5px] text-[#57534e]">
            <span>No takes published yet in this blank workspace.</span>
            <Link
              href="/board"
              className="font-medium text-[#0f766e] hover:underline"
            >
              Draft your first Take →
            </Link>
          </div>
        )}
      </section>
    </div>
  );
}
