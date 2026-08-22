import { NextResponse } from "next/server";
import { requestRegion } from "@/lib/region";

/**
 * The single place the public marketing pages learn which currency to price in.
 *
 * The answer is computed here, on the server, from the platform's geo-IP header
 * — the client sends nothing and gets no say. The pages stay statically
 * cacheable and only this response varies, which is why the currency lives
 * behind a fetch instead of being rendered into the HTML.
 */
export const dynamic = "force-dynamic";

export async function GET() {
  const { country, currency } = await requestRegion();
  return NextResponse.json(
    { country, currency },
    { headers: { "Cache-Control": "no-store" } },
  );
}
