import { NextResponse } from "next/server";
import { fetchBackendHealth, getChainagentApiUrl } from "@/lib/chainagent-api";

export const dynamic = "force-dynamic";

export async function GET() {
  const backend = await fetchBackendHealth();
  return NextResponse.json({
    service: "chainagent-board",
    mode: "read-only",
    data_source: backend.ok ? "live" : "demo_snapshot",
    chainagent_api: getChainagentApiUrl(),
    backend_ok: backend.ok,
  });
}
