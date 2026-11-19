import { MAX_ENVELOPE_BYTES, resolveTunnelTarget } from "@/lib/sentry-tunnel";

export const dynamic = "force-dynamic";

const NO_STORE = { "Cache-Control": "no-store" };

/** Browser Sentry events, relayed without the visitor's cookies or headers. */
export async function POST(request: Request) {
  const dsn = process.env.NEXT_PUBLIC_SENTRY_DSN;
  if (!dsn) return new Response(null, { status: 404, headers: NO_STORE });

  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > MAX_ENVELOPE_BYTES) return new Response(null, { status: 413, headers: NO_STORE });

  const body = new Uint8Array(await request.arrayBuffer());
  if (body.byteLength === 0 || body.byteLength > MAX_ENVELOPE_BYTES) {
    return new Response(null, { status: body.byteLength === 0 ? 400 : 413, headers: NO_STORE });
  }

  const upstream = resolveTunnelTarget(body, dsn);
  if (!upstream) return new Response(null, { status: 400, headers: NO_STORE });

  try {
    const response = await fetch(upstream, {
      method: "POST",
      // Content-Type only: no Cookie, Authorization or forwarded client headers.
      headers: { "Content-Type": "application/x-sentry-envelope" },
      body,
      signal: AbortSignal.timeout(5_000),
    });
    return new Response(null, { status: response.status, headers: NO_STORE });
  } catch {
    // Telemetry must never surface as an application error.
    return new Response(null, { status: 502, headers: NO_STORE });
  }
}
