import { NextRequest, NextResponse } from "next/server";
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
  type SandboxChainNode,
} from "@/lib/sandbox-logic";
import { evaluateSquigglePrior } from "@/lib/squiggle-prior";
import manifest from "@/lib/tool-manifest.json";

export const dynamic = "force-dynamic";

const MCP_PROTOCOL_VERSION = "2025-03-26";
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

function mcpToolList() {
  return manifest.tools
    .filter((t) => t.mcp_exposed)
    .map((t) => ({
      name: t.name,
      title: t.title,
      description: t.description,
      inputSchema: t.input_schema,
      annotations: {
        readOnlyHint: Boolean(t.annotations.readOnlyHint),
      },
    }));
}

function toolError(code: string, message: string, hint: string) {
  const payload = { error: { code, message, hint } };
  return {
    isError: true,
    structuredContent: payload,
    content: [{ type: "text", text: `${message} ${hint}` }],
  };
}

function toolOk(data: unknown) {
  return {
    isError: false,
    structuredContent: data,
    content: [{ type: "text", text: JSON.stringify(data, null, 2) }],
  };
}

async function runToolCall(name: string, args: Record<string, unknown>) {
  switch (name) {
    case "chainagent_list_assets": {
      const kind =
        args.kind === "crypto" || args.kind === "onchain_stocks"
          ? args.kind
          : "all";
      const chain =
        args.chain === "base" || args.chain === "robinhood"
          ? args.chain
          : "all";
      return toolOk(getSupportedAssetsPayload({ kind, chain }));
    }

    case "chainagent_get_forecasts": {
      const bundle = getForecastBundle();
      const asset = typeof args.asset === "string" ? args.asset.trim() : "";
      if (asset) {
        const forecast = getAssetForecast(asset);
        if (!forecast) {
          return toolError(
            "asset_not_found",
            `No Chronos-2 forecast found for "${asset}".`,
            `Use one of: ${Object.keys(bundle.forecasts).join(", ")}.`,
          );
        }
        return toolOk({
          schema: "chainagent-signal/1",
          as_of_semantics: "strict_causal",
          forecast,
        });
      }
      return toolOk({
        schema: "chainagent-signal/1",
        as_of_semantics: "strict_causal",
        ...bundle,
      });
    }

    case "chainagent_eval_squiggle_prior": {
      const expr = typeof args.expression === "string" ? args.expression : "";
      const target =
        typeof args.target === "number" && Number.isFinite(args.target)
          ? args.target
          : null;
      const unit =
        args.unit === "$" || args.unit === "%" || args.unit === ""
          ? args.unit
          : "$";
      const out = await evaluateSquigglePrior(expr, target, unit);
      if (!out.ok) {
        return toolError(
          "invalid_squiggle_expression",
          out.error,
          'Try a valid Squiggle expression like "3800 to 5600" or "normal(5000, 600)".',
        );
      }
      return toolOk({
        expression: out.expression,
        target: out.target,
        mean: out.mean,
        quantiles: { p10: out.p10, p50: out.p50, p90: out.p90 },
        prob_above_target: out.probAboveTarget,
        node_summary: out.nodeSummary,
      });
    }

    case "chainagent_get_watch_prompts": {
      const persona: DemoPersonaId =
        parseDemoPersonaParam(
          typeof args.persona === "string" ? args.persona : null,
        ) ?? "user_1";
      const headline =
        typeof args.headline === "string" ? args.headline.trim() : "";
      const dropped = headline
        ? [
            {
              id: "mcp-headline",
              url: "https://chainagent.ai/lake",
              title: headline.slice(0, 180),
              publisher: "MCP input",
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
      const items = buildWatchReactItems({
        persona,
        customNodes: [],
        droppedLakeItems: dropped,
      });
      return toolOk({
        persona,
        data_origin: "untrusted_market_and_user_text",
        alerts: items,
      });
    }

    case "chainagent_preview_chain_conclusion": {
      const persona: DemoPersonaId =
        parseDemoPersonaParam(
          typeof args.persona === "string" ? args.persona : null,
        ) ?? "user_1";
      const seed = PERSONA_SEED_NODES[persona];
      const rawAdd = Array.isArray(args.add_nodes) ? args.add_nodes : [];
      const customNodes: SandboxChainNode[] = [];
      for (let i = 0; i < Math.min(rawAdd.length, 12); i++) {
        const entry = rawAdd[i];
        if (!entry || typeof entry !== "object") continue;
        const rec = entry as Record<string, unknown>;
        const tag =
          typeof rec.tag === "string" && VALID_TAGS.has(rec.tag as ChainNodeTag)
            ? (rec.tag as ChainNodeTag)
            : "signal";
        const title =
          typeof rec.title === "string" ? rec.title.trim().slice(0, 140) : "";
        if (!title) continue;
        const polarity =
          typeof rec.polarity === "string" &&
          VALID_POLARITIES.has(rec.polarity as ChainNodePolarity)
            ? (rec.polarity as ChainNodePolarity)
            : inferNodePolarity(title, tag);
        customNodes.push({
          id: `mcp-n-${i + 1}`,
          tag,
          polarity,
          origin: "custom",
          originLabel: "MCP",
          title,
        });
      }

      const subtractIds = new Set<string>(seed.subtractedIds);
      if (Array.isArray(args.subtract_ids)) {
        for (const id of args.subtract_ids) {
          if (typeof id === "string") subtractIds.add(id);
        }
      }

      const allNodes = [...seed.nodes, ...customNodes];
      const activeNodes = allNodes.filter((n) => !subtractIds.has(n.id));
      const subtractedNodes = allNodes.filter((n) => subtractIds.has(n.id));

      const conclusion = computeChainConclusion({
        totalNodesCount: allNodes.length,
        activeNodes,
        subtractedNodes,
        persona,
        isDirty: customNodes.length > 0 || subtractIds.size !== seed.subtractedIds.length,
      });

      return toolOk({
        persona,
        data_origin: "untrusted_chain_nodes",
        active_count: activeNodes.length,
        subtracted_count: subtractedNodes.length,
        conclusion,
      });
    }

    default:
      return toolError(
        "unknown_tool",
        `Unknown MCP tool "${name}".`,
        `Available tools: ${mcpToolList()
          .map((t) => t.name)
          .join(", ")}.`,
      );
  }
}

export function GET() {
  return NextResponse.json({
    name: "chainagent-board-mcp",
    version: "2.0.0",
    protocol_version: MCP_PROTOCOL_VERSION,
    transport: "streamable-http-jsonrpc-2.0",
    read_only: true,
    endpoint: "/api/mcp",
    tools: mcpToolList(),
    usage_examples: {
      list_tools:
        'curl -sS -X POST https://chainagent.ai/api/mcp -H "Content-Type: application/json" -d \'{"jsonrpc":"2.0","id":1,"method":"tools/list"}\'',
      get_forecasts:
        'curl -sS -X POST https://chainagent.ai/api/mcp -H "Content-Type: application/json" -d \'{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"chainagent_get_forecasts","arguments":{"asset":"ETH-USD"}}}\'',
    },
  });
}

export async function POST(request: NextRequest) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json(
      {
        jsonrpc: "2.0",
        id: null,
        error: { code: -32700, message: "Parse error: expected valid JSON body." },
      },
      { status: 400 },
    );
  }

  if (!body || typeof body !== "object") {
    return NextResponse.json(
      {
        jsonrpc: "2.0",
        id: null,
        error: { code: -32600, message: "Invalid JSON-RPC request object." },
      },
      { status: 400 },
    );
  }

  const rpc = body as {
    jsonrpc?: string;
    id?: string | number | null;
    method?: string;
    params?: Record<string, unknown>;
  };
  const id = rpc.id ?? null;
  const method = rpc.method ?? "";

  if (method === "notifications/initialized") {
    return new NextResponse(null, { status: 202 });
  }

  if (method === "initialize") {
    return NextResponse.json({
      jsonrpc: "2.0",
      id,
      result: {
        protocolVersion: MCP_PROTOCOL_VERSION,
        capabilities: { tools: {} },
        serverInfo: { name: "chainagent-board-mcp", version: "2.0.0" },
      },
    });
  }

  if (method === "ping") {
    return NextResponse.json({ jsonrpc: "2.0", id, result: {} });
  }

  if (method === "tools/list") {
    return NextResponse.json({
      jsonrpc: "2.0",
      id,
      result: { tools: mcpToolList() },
    });
  }

  if (method === "tools/call") {
    const params = rpc.params ?? {};
    const name = typeof params.name === "string" ? params.name : "";
    const args =
      params.arguments && typeof params.arguments === "object"
        ? (params.arguments as Record<string, unknown>)
        : {};
    const result = await runToolCall(name, args);
    return NextResponse.json({ jsonrpc: "2.0", id, result });
  }

  return NextResponse.json(
    {
      jsonrpc: "2.0",
      id,
      error: {
        code: -32601,
        message: `Method "${method}" not found.`,
      },
    },
    { status: 404 },
  );
}
