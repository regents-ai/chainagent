import { NextRequest, NextResponse } from "next/server";
import { getSupportedAssetsPayload } from "@/lib/onchain-stocks";

export const dynamic = "force-dynamic";

export function GET(request: NextRequest) {
  const rawKind = request.nextUrl.searchParams.get("kind");
  const rawChain = request.nextUrl.searchParams.get("chain");

  const kind =
    rawKind === "crypto" || rawKind === "onchain_stocks" ? rawKind : "all";
  const chain =
    rawChain === "base" || rawChain === "robinhood" ? rawChain : "all";

  return NextResponse.json(getSupportedAssetsPayload({ kind, chain }), {
    headers: {
      "Cache-Control": "public, max-age=60",
    },
  });
}
