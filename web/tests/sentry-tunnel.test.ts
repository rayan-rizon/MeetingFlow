import { test, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { POST } from "../app/monitoring/route";
import { parseSentryDsn, resolveTunnelTarget } from "../lib/sentry-tunnel";

const DSN = "https://publickey@o123456.ingest.us.sentry.io/7890";
const envelope = (dsn: string) => new TextEncoder().encode(`${JSON.stringify({ dsn, sent_at: "2026-01-01T00:00:00Z" })}\n{"type":"event"}\n{}`);

const originalFetch = globalThis.fetch;
const originalDsn = process.env.NEXT_PUBLIC_SENTRY_DSN;
let calls: { url: string; init: RequestInit }[] = [];

beforeEach(() => {
  calls = [];
  process.env.NEXT_PUBLIC_SENTRY_DSN = DSN;
  globalThis.fetch = (async (url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    return new Response("{}", { status: 200 });
  }) as typeof fetch;
});
afterEach(() => {
  globalThis.fetch = originalFetch;
  if (originalDsn === undefined) delete process.env.NEXT_PUBLIC_SENTRY_DSN; else process.env.NEXT_PUBLIC_SENTRY_DSN = originalDsn;
});

test("the relay forwards only the body, to the project in our own DSN", async () => {
  const request = new Request("https://www.meetingflowapp.com/monitoring?o=999&p=1&r=evil", {
    method: "POST", body: envelope(DSN),
    headers: { cookie: "sb-abc-auth-token=secret-session", authorization: "Bearer secret", "x-forwarded-for": "203.0.113.9" },
  });
  const response = await POST(request);
  assert.equal(response.status, 200);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "https://o123456.ingest.us.sentry.io/api/7890/envelope/?hsts=0");
  assert.deepEqual(calls[0].init.headers, { "Content-Type": "application/x-sentry-envelope" });
  assert.doesNotMatch(JSON.stringify(calls[0].init.headers), /cookie|authorization|secret/i);
});

test("an envelope for another Sentry project is refused, not proxied", async () => {
  for (const other of ["https://k@o1.ingest.sentry.io/2", "https://k@o123456.ingest.us.sentry.io/1", "https://k@evil.example/7890"]) {
    const response = await POST(new Request("https://www.meetingflowapp.com/monitoring", { method: "POST", body: envelope(other) }));
    assert.equal(response.status, 400, other);
  }
  assert.equal(calls.length, 0);
});

test("empty, oversized and malformed bodies never reach Sentry", async () => {
  assert.equal((await POST(new Request("https://x.test/monitoring", { method: "POST", body: "" }))).status, 400);
  assert.equal((await POST(new Request("https://x.test/monitoring", { method: "POST", body: "not json\nbody" }))).status, 400);
  const big = new Request("https://x.test/monitoring", { method: "POST", body: new Uint8Array(5 * 1024 * 1024 + 1) });
  assert.equal((await POST(big)).status, 413);
  assert.equal(calls.length, 0);
});

test("the relay is inert when Sentry is not configured, and a Sentry outage is not an app error", async () => {
  delete process.env.NEXT_PUBLIC_SENTRY_DSN;
  assert.equal((await POST(new Request("https://x.test/monitoring", { method: "POST", body: envelope(DSN) }))).status, 404);
  process.env.NEXT_PUBLIC_SENTRY_DSN = DSN;
  globalThis.fetch = (async () => { throw new Error("network down"); }) as typeof fetch;
  assert.equal((await POST(new Request("https://x.test/monitoring", { method: "POST", body: envelope(DSN) }))).status, 502);
});

test("DSN parsing accepts only https sentry.io projects", () => {
  assert.deepEqual(parseSentryDsn(DSN), { host: "o123456.ingest.us.sentry.io", projectId: "7890" });
  for (const bad of ["", undefined, "http://k@o1.ingest.sentry.io/1", "https://k@sentry.io.evil.test/1", "https://k@o1.ingest.sentry.io/abc"]) {
    assert.equal(parseSentryDsn(bad as string | undefined), null, String(bad));
  }
  assert.equal(resolveTunnelTarget(envelope(DSN), undefined), null);
});

test("a body that streams past the cap without declaring a length is refused", async () => {
  const chunk = new Uint8Array(1024 * 1024);
  let sent = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) { if (sent++ < 7) controller.enqueue(chunk); else controller.close(); },
  });
  const request = new Request("https://x.test/monitoring", { method: "POST", body: stream, duplex: "half" } as RequestInit);
  assert.equal((await POST(request)).status, 413);
  assert.equal(calls.length, 0);
});
