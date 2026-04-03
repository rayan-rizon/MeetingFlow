import { NextRequest, NextResponse } from "next/server";

export const runtime = "edge";

export async function GET(req: NextRequest) {
  // Vercel provides x-vercel-ip-country automatically in production.
  // In development, we fall back to timezone-based detection on the client.
  const country = req.headers.get("x-vercel-ip-country") ?? null;
  return NextResponse.json({ country });
}
