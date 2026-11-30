"use client";

import { usePathname } from "next/navigation";
import { useEffect, useRef } from "react";
import { getAssetForecast, getForecastBundle } from "@/lib/forecasts";
import { getSupportedAssetsPayload } from "@/lib/onchain-stocks";
import {
  buildWatchReactItems,
  classifyHeadlineText,
  computeChainConclusion,
  inferNodePolarity,
  parseDemoPersonaParam,
  PERSONA_SEED_NODES,
  type ChainNodePolarity,
  type ChainNodeTag,
  type DemoPersonaId,
} from "@/lib/sandbox-logic";
import { evaluateSquigglePrior } from "@/lib/squiggle-prior";
import manifest from "@/lib/tool-manifest.json";
import { useDemoSandbox } from "./demo-sandbox-provider";

interface WebMcpToolSpec {
  name: string;
  title?: string;
  description: string;
  inputSchema: Record<string, unknown>;
  annotations?: {
    readOnlyHint?: boolean;
    untrustedContentHint?: boolean;
    consequentialHint?: boolean;
    debugging?: boolean;
  };
  execute: (
    input: Record<string, unknown>,
    ctx: { signal: AbortSignal },
  ) => Promise<unknown>;
}

interface DocumentModelContext {
  registerTool: (
    tool: WebMcpToolSpec,
    options?: { signal?: AbortSignal },
  ) => Promise<void>;
  getTools?: () => Promise<Array<{ name: string }>> | Array<{ name: string }>;
}

function getModelContext(): DocumentModelContext | null {
  if (typeof document === "undefined") return null;
  if (!("modelContext" in document)) return null;
  const ctx = (document as Document & { modelContext?: DocumentModelContext })
    .modelContext;
  return ctx && typeof ctx.registerTool === "function" ? ctx : null;
}

const VALID_TAGS = new Set<ChainNodeTag>([
  "fact",
  "signal",
  "hype",
  "event",
  "prior",
  "constraint",
]);
const VALID_POLARITIES = new Set<ChainNodePolarity>([
  "bullish",
  "bearish",
  "risk_cap",
  "noise",
]);

/**
 * Registers Chainagent's manifest-driven WebMCP tools exclusively via
 * `document.modelContext.registerTool` with AbortController lifecycle cleanup.
 * Sets quiet `data-webmcp-status` on <html> (`connected` | `unsupported` | `error`).
 */
export function WebMcpBridge() {
  const pathname = usePathname();
  const { persona, chainNodes, addChainNode, isNodeSubtracted, isDirty } =
    useDemoSandbox();

  // Keep latest sandbox callbacks in a ref so site tools never re-register on state churn
  const sandboxRef = useRef({
    persona,
    chainNodes,
    addChainNode,
    isNodeSubtracted,
    isDirty,
  });
  sandboxRef.current = {
    persona,
    chainNodes,
    addChainNode,
    isNodeSubtracted,
    isDirty,
  };

  // Site-wide tools: register once per document, re-register on pageshow, abort on pagehide
  useEffect(() => {
    const modelContext = getModelContext();
    if (!modelContext) {
      if (typeof document !== "undefined") {
        document.documentElement.dataset.webmcpStatus = "unsupported";
      }
      return;
    }

    let scope: AbortController | null = null;

    const executors: Record<
      string,
      (input: Record<string, unknown>) => Promise<unknown>
    > = {
      chainagent_list_assets: async (input) => {
        const kind =
          input.kind === "crypto" || input.kind === "onchain_stocks"
            ? input.kind
            : "all";
        const chain =
          input.chain === "base" || input.chain === "robinhood"
            ? input.chain
            : "all";
        return getSupportedAssetsPayload({ kind, chain });
      },

      chainagent_get_forecasts: async (input) => {
        const bundle = getForecastBundle();
        const asset = typeof input.asset === "string" ? input.asset.trim() : "";
        if (asset) {
          const forecast = getAssetForecast(asset);
          if (!forecast) {
            return {
              isError: true,
              error: {
                code: "asset_not_found",
                message: `No Chronos-2 forecast found for "${asset}".`,
                hint: `Available assets: ${Object.keys(bundle.forecasts).join(", ")}.`,
              },
            };
          }
          return {
            schema: "chainagent-signal/1",
            as_of_semantics: "strict_causal",
            forecast,
          };
        }
        return {
          schema: "chainagent-signal/1",
          as_of_semantics: "strict_causal",
          ...bundle,
        };
      },

      chainagent_eval_squiggle_prior: async (input) => {
        const expr = typeof input.expression === "string" ? input.expression : "";
        const target =
          typeof input.target === "number" && Number.isFinite(input.target)
            ? input.target
            : null;
        const unit =
          input.unit === "$" || input.unit === "%" || input.unit === ""
            ? input.unit
            : "$";
        const out = await evaluateSquigglePrior(expr, target, unit);
        if (!out.ok) {
          return {
            isError: true,
            error: {
              code: "invalid_squiggle_expression",
              message: out.error,
              hint: 'Try "3800 to 5600" or "normal(5000, 600)".',
            },
          };
        }
        return {
          expression: out.expression,
          target: out.target,
          mean: out.mean,
          quantiles: { p10: out.p10, p50: out.p50, p90: out.p90 },
          prob_above_target: out.probAboveTarget,
          node_summary: out.nodeSummary,
        };
      },

      chainagent_get_watch_prompts: async (input) => {
        const targetPersona: DemoPersonaId =
          parseDemoPersonaParam(
            typeof input.persona === "string" ? input.persona : null,
          ) ?? sandboxRef.current.persona;
        const headline =
          typeof input.headline === "string" ? input.headline.trim() : "";
        const dropped = headline
          ? [
              {
                id: "webmcp-headline",
                url: "https://chainagent.ai/lake",
                title: headline.slice(0, 180),
                publisher: "WebMCP input",
                label: classifyHeadlineText(headline),
                label_reason: "live_classifier",
                label_state: "labelled",
                summary: null,
                excerpt: null,
                public_chain_count: 0,
                arrived_at: new Date().toISOString(),
              },
            ]
          : [];
        return {
          persona: targetPersona,
          data_origin: "untrusted_market_and_user_text",
          alerts: buildWatchReactItems({
            persona: targetPersona,
            customNodes: [],
            droppedLakeItems: dropped,
          }),
        };
      },

      chainagent_preview_chain_conclusion: async (input) => {
        const targetPersona: DemoPersonaId =
          parseDemoPersonaParam(
            typeof input.persona === "string" ? input.persona : null,
          ) ?? sandboxRef.current.persona;
        const seed = PERSONA_SEED_NODES[targetPersona];
        const subtractIds = new Set<string>(seed.subtractedIds);
        if (Array.isArray(input.subtract_ids)) {
          for (const id of input.subtract_ids) {
            if (typeof id === "string") subtractIds.add(id);
          }
        }
        const added = Array.isArray(input.add_nodes)
          ? input.add_nodes
              .slice(0, 12)
              .flatMap((entry, idx) => {
                if (!entry || typeof entry !== "object") return [];
                const rec = entry as Record<string, unknown>;
                const title =
                  typeof rec.title === "string" ? rec.title.trim().slice(0, 140) : "";
                if (!title) return [];
                const tag: ChainNodeTag =
                  typeof rec.tag === "string" &&
                  VALID_TAGS.has(rec.tag as ChainNodeTag)
                    ? (rec.tag as ChainNodeTag)
                    : "signal";
                const polarity: ChainNodePolarity =
                  typeof rec.polarity === "string" &&
                  VALID_POLARITIES.has(rec.polarity as ChainNodePolarity)
                    ? (rec.polarity as ChainNodePolarity)
                    : inferNodePolarity(title, tag);
                return [
                  {
                    id: `webmcp-n-${idx}`,
                    tag,
                    polarity,
                    origin: "custom" as const,
                    originLabel: "AGENT",
                    title,
                  },
                ];
              })
          : [];
        const all = [...seed.nodes, ...added];
        const activeNodes = all.filter((n) => !subtractIds.has(n.id));
        const subtractedNodes = all.filter((n) => subtractIds.has(n.id));
        return {
          persona: targetPersona,
          data_origin: "untrusted_chain_nodes",
          conclusion: computeChainConclusion({
            totalNodesCount: all.length,
            activeNodes,
            subtractedNodes,
            persona: targetPersona,
            isDirty: added.length > 0,
          }),
        };
      },
    };

    async function registerSiteTools() {
      scope?.abort();
      const nextScope = new AbortController();
      scope = nextScope;

      try {
        const siteTools = manifest.tools.filter((t) => t.scope === "site");
        for (const entry of siteTools) {
          const fn = executors[entry.name];
          if (!fn) continue;
          await modelContext!.registerTool(
            {
              name: entry.name,
              title: entry.title,
              description: entry.description,
              inputSchema: entry.input_schema,
              annotations: {
                readOnlyHint: Boolean(entry.annotations.readOnlyHint),
                untrustedContentHint: Boolean(entry.annotations.untrustedContentHint),
              },
              execute: async (input) => fn(input ?? {}),
            },
            { signal: nextScope.signal },
          );
        }
        document.documentElement.dataset.webmcpStatus = "connected";
      } catch {
        nextScope.abort();
        document.documentElement.dataset.webmcpStatus = "error";
      }
    }

    void registerSiteTools();

    const onPageShow = () => void registerSiteTools();
    const onPageHide = () => {
      scope?.abort();
      scope = null;
    };

    window.addEventListener("pageshow", onPageShow);
    window.addEventListener("pagehide", onPageHide);
    return () => {
      window.removeEventListener("pageshow", onPageShow);
      window.removeEventListener("pagehide", onPageHide);
      scope?.abort();
    };
  }, []);

  // Page-scoped tool: chainagent_add_sandbox_node only while on /chains
  useEffect(() => {
    if (pathname !== "/chains") return;
    const modelContext = getModelContext();
    if (!modelContext) return;

    const entry = manifest.tools.find(
      (t) => t.name === "chainagent_add_sandbox_node",
    );
    if (!entry) return;

    const scope = new AbortController();
    void modelContext
      .registerTool(
        {
          name: entry.name,
          title: entry.title,
          description: entry.description,
          inputSchema: entry.input_schema,
          annotations: {
            readOnlyHint: false,
            untrustedContentHint: true,
          },
          execute: async (input) => {
            const title =
              typeof input?.title === "string"
                ? input.title.trim().slice(0, 140)
                : "";
            if (!title) {
              return {
                isError: true,
                error: {
                  code: "missing_title",
                  message: "Node title is required.",
                  hint: "Pass a non-empty string for title (1-140 chars).",
                },
              };
            }
            const tag: ChainNodeTag =
              typeof input?.tag === "string" &&
              VALID_TAGS.has(input.tag as ChainNodeTag) &&
              input.tag !== "event"
                ? (input.tag as ChainNodeTag)
                : "prior";
            const polarity: ChainNodePolarity =
              typeof input?.polarity === "string" &&
              VALID_POLARITIES.has(input.polarity as ChainNodePolarity)
                ? (input.polarity as ChainNodePolarity)
                : inferNodePolarity(title, tag);

            sandboxRef.current.addChainNode({ tag, polarity, title });
            return {
              added: true,
              ephemeral_sandbox: true,
              tag,
              polarity,
              title,
            };
          },
        },
        { signal: scope.signal },
      )
      .catch(() => {
        scope.abort();
      });

    return () => {
      scope.abort();
    };
  }, [pathname]);

  return null;
}
