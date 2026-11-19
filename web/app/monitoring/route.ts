import { MAX_ENVELOPE_BYTES, resolveTunnelTarget } from "@/lib/sentry-tunnel";

export const dynamic = "force-dynamic";

const NO_STORE = { "Cache-Control": "no-store" };

/**
 * Reads the body as a stream, stopping at the cap. Under OpenNext on Workers,
 * `request.arrayBuffer()` returned an empty body for requests that declare a
 * Content-Length, while the stream carries the bytes, so the stream is the only
 * reliable way to read it (the auth routes do the same).
 */
async function readCapped(request: Request, limit: number): Promise<Uint8Array<ArrayBuffer> | "too_large"> {
  const reader = request.body?.getReader();
  if (!reader) return new Uint8Array(new ArrayBuffer(0));
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      return "too_large";
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(new ArrayBuffer(size));
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes;
}

/** Browser Sentry events, relayed without the visitor's cookies or headers. */
export async function POST(request: Request) {
  const dsn = process.env.NEXT_PUBLIC_SENTRY_DSN;
  if (!dsn) return new Response(null, { status: 404, headers: NO_STORE });

  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > MAX_ENVELOPE_BYTES) return new Response(null, { status: 413, headers: NO_STORE });

  const body = await readCapped(request, MAX_ENVELOPE_BYTES);
  if (body === "too_large") return new Response(null, { status: 413, headers: NO_STORE });
  if (body.byteLength === 0) return new Response(null, { status: 400, headers: NO_STORE });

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
