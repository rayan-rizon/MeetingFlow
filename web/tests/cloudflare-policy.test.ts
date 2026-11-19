import { test } from "node:test";
import assert from "node:assert/strict";
import { handleEdgeRequest, publicCacheTtl, type SecurityBindings, type EdgeCache } from "../lib/cloudflare/edge-policy";
import { verifyTurnstile } from "../lib/cloudflare/turnstile";

function fixtures() {
  const counts = new Map<string, number>();
  const limiter = { async limit({ key }: { key: string }) {
    counts.set(key, (counts.get(key) ?? 0) + 1);
    return { success: counts.get(key)! <= 2 };
  } };
  const env: SecurityBindings = {
    AUTH_RATE_LIMITER: limiter, AUTH_EMAIL_RATE_LIMITER: limiter,
    BILLING_IP_RATE_LIMITER: limiter, BILLING_RATE_LIMITER: limiter,
    TURNSTILE_SITE_KEY: "public-key", TURNSTILE_SECRET_KEY: "secret",
    CF_VERSION_METADATA: { id: "deployment-1" },
  };
  const entries = new Map<string, Response>();
  const cache: EdgeCache = {
    async match(request) { return entries.get(request.url)?.clone(); },
    async put(request, response) { entries.set(request.url, response.clone()); },
  };
  const tasks: Promise<unknown>[] = [];
  const ctx = { waitUntil(task: Promise<unknown>) { tasks.push(task); } };
  return { env, cache, ctx, tasks, entries, counts };
}

function htmlRequest(path = "/help", headers: Record<string, string> = {}) {
  return new Request(`https://www.meetingflowapp.com${path}`, {
    headers: { Accept: "text/html", "User-Agent": "Mac browser", ...headers },
  });
}

test("only anonymous full HTML on the public allowlist is eligible", () => {
  assert.equal(publicCacheTtl(htmlRequest()), 300);
  assert.equal(publicCacheTtl(htmlRequest("/")), 30);
  for (const path of ["/pricing", "/dashboard", "/admin", "/sign-in", "/api/billing/checkout", "/api/billing/change", "/billing/change", "/help?x=1", "/__mf_public_cache/a", "/help/"]) {
    assert.equal(publicCacheTtl(htmlRequest(path)), 0, path);
  }
  for (const header of ["cookie", "authorization", "rsc", "next-router-state-tree", "next-router-prefetch", "next-router-segment-prefetch", "x-nextjs-data", "next-url", "range", "next-action"]) {
    assert.equal(publicCacheTtl(htmlRequest("/help", { [header]: "anything" })), 0, header);
  }
  assert.equal(publicCacheTtl(htmlRequest("/help", { "cache-control": "no-cache" })), 0);
  assert.equal(publicCacheTtl(new Request("https://preview.workers.dev/help", { headers: { accept: "text/html" } })), 0);
  assert.equal(publicCacheTtl(new Request("https://www.meetingflowapp.com/help", { method: "HEAD", headers: { accept: "text/html" } })), 0);
});

test("all public allowlist routes retain their TTL and cache opt-outs", () => {
  for (const path of ["/help", "/changelog", "/security", "/privacy", "/terms", "/refunds"]) {
    assert.equal(publicCacheTtl(htmlRequest(path)), 300, path);
    assert.equal(publicCacheTtl(htmlRequest(path, { "cache-control": "public, NO-STORE" })), 0, path);
  }
  assert.equal(publicCacheTtl(htmlRequest("/help", { Accept: "application/json" })), 0);
});

test("missing deployment metadata bypasses storage and preserves request headers", async () => {
  const f = fixtures();
  f.env.CF_VERSION_METADATA.id = "";
  const request = htmlRequest("/help", { "x-forwarded-host": "original.example" });
  const response = await handleEdgeRequest(request, f.env, f.ctx, async (received) => {
    assert.equal(received, request);
    return new Response("public HTML", { headers: { "content-type": "text/html" } });
  }, f.cache);
  assert.equal(response.headers.get("X-MF-Cache"), "BYPASS");
  assert.match(response.headers.get("Cache-Control")!, /no-store/);
  assert.equal(f.entries.size, 0);
  assert.equal(f.tasks.length, 0);
});

test("cache hits skip rendering; HTML variants and new deployments are isolated", async () => {
  const f = fixtures();
  let rendered = 0;
  const origin = async (request: Request) => {
    rendered++;
    assert.equal(request.headers.get("x-forwarded-host"), null);
    return new Response(request.headers.get("user-agent"), { headers: { "Content-Type": "text/html", "Cache-Control": "private, no-store" } });
  };
  const run = (req: Request) => handleEdgeRequest(req, f.env, f.ctx, origin, f.cache);
  const first = await run(htmlRequest("/help", { "x-forwarded-host": "attacker.example" }));
  assert.equal(first.headers.get("X-MF-Cache"), "MISS");
  assert.match(first.headers.get("Cache-Control")!, /no-store/);
  await Promise.all(f.tasks);
  const hit = await run(htmlRequest());
  assert.equal(hit.headers.get("X-MF-Cache"), "HIT");
  assert.equal(await hit.text(), "Mac browser");
  assert.equal(rendered, 1);
  assert.equal([...f.entries.values()][0].headers.get("Cache-Control"), "public, max-age=300");
  await run(htmlRequest("/help", { "User-Agent": "Windows browser" }));
  assert.equal(rendered, 2);
  f.env.CF_VERSION_METADATA.id = "deployment-2";
  await run(htmlRequest());
  assert.equal(rendered, 3);
});

test("cookies, RSC and query responses never enter or read the HTML cache", async () => {
  const f = fixtures();
  let renders = 0;
  const origin = async () => { renders++; return new Response("private", { headers: { "Content-Type": "text/html" } }); };
  for (const req of [htmlRequest("/help", { cookie: "session=private" }), htmlRequest("/help", { rsc: "1" }), htmlRequest("/help?next=/admin")]) {
    const response = await handleEdgeRequest(req, f.env, f.ctx, origin, f.cache);
    assert.notEqual(response.headers.get("X-MF-Cache"), "HIT");
  }
  assert.equal(renders, 3);
  assert.equal(f.entries.size, 0);
});

test("Set-Cookie, errors, non-HTML and Vary star cannot poison the cache", async () => {
  for (const response of [
    new Response("html", { headers: { "Content-Type": "text/html", "Set-Cookie": "session=x" } }),
    new Response("error", { status: 500, headers: { "Content-Type": "text/html" } }),
    Response.json({ private: true }),
    new Response("html", { headers: { "Content-Type": "text/html", Vary: "*" } }),
  ]) {
    const f = fixtures();
    const result = await handleEdgeRequest(htmlRequest(), f.env, f.ctx, async () => response, f.cache);
    assert.equal(result.headers.get("X-MF-Cache"), "BYPASS");
    assert.equal(f.entries.size, 0);
  }
});

test("cache outages preserve availability; protected responses remain no-store", async () => {
  const f = fixtures();
  const brokenCache = { async match(): Promise<undefined> { throw new Error("offline"); }, async put() { throw new Error("offline"); } };
  const result = await handleEdgeRequest(htmlRequest(), f.env, f.ctx, async () => new Response("public", { headers: { "Content-Type": "text/html" } }), brokenCache);
  assert.equal(result.status, 200);
  await Promise.all(f.tasks);
  for (const path of ["/dashboard/profile", "/admin/users", "/sign-in", "/auth/callback", "/api/account/delete", "/billing/change"]) {
    const response = await handleEdgeRequest(htmlRequest(path), f.env, f.ctx, async () => Response.json({}), f.cache);
    assert.match(response.headers.get("Cache-Control")!, /no-store/);
  }
});

test("auth IP budget is shared across modes and rejected requests never reach Next", async () => {
  const f = fixtures();
  let requests = 0;
  const origin = async () => { requests++; return Response.json({ ok: true }); };
  const post = (path: string, headers: Record<string, string> = {}) => new Request(`https://www.meetingflowapp.com${path}`, {
    method: "POST", headers: { origin: "https://www.meetingflowapp.com", "cf-connecting-ip": "192.0.2.1", ...headers },
  });
  for (const action of ["signin", "signup"]) assert.equal((await handleEdgeRequest(post(`/api/auth/${action}`), f.env, f.ctx, origin, f.cache)).status, 200);
  const denied = await handleEdgeRequest(post("/api/auth/reset"), f.env, f.ctx, origin, f.cache);
  assert.equal(denied.status, 429);
  assert.equal(denied.headers.get("Retry-After"), "60");
  assert.match(denied.headers.get("Cache-Control")!, /no-store/);
  assert.equal(requests, 2);
  assert.equal((await handleEdgeRequest(post("/api/auth/signin", { origin: "https://attacker.example" }), f.env, f.ctx, origin, f.cache)).status, 403);
  assert.equal(requests, 2);
});

test("account deletion shares the per-IP auth budget and rejects cross-origin posts", async () => {
  const f = fixtures();
  let requests = 0;
  const origin = async () => { requests++; return Response.json({ ok: true }); };
  const post = (path: string, headers: Record<string, string> = {}) => new Request(`https://www.meetingflowapp.com${path}`, {
    method: "POST", headers: { origin: "https://www.meetingflowapp.com", "cf-connecting-ip": "192.0.2.77", ...headers },
  });
  assert.equal((await handleEdgeRequest(post("/api/account/delete"), f.env, f.ctx, origin, f.cache)).status, 200);
  assert.equal((await handleEdgeRequest(post("/api/account/delete"), f.env, f.ctx, origin, f.cache)).status, 200);
  assert.equal((await handleEdgeRequest(post("/api/account/delete"), f.env, f.ctx, origin, f.cache)).status, 429);
  assert.equal((await handleEdgeRequest(post("/api/account/delete", { origin: "https://attacker.example" }), f.env, f.ctx, origin, f.cache)).status, 403);
  assert.equal(requests, 2);
});

test("billing IP limits cannot be evaded by switching checkout, portal and plan-change actions", async () => {
  const f = fixtures();
  const run = (path: string) => handleEdgeRequest(new Request(`https://www.meetingflowapp.com/api/billing/${path}`, {
    method: "POST", headers: { origin: "https://www.meetingflowapp.com", "cf-connecting-ip": "192.0.2.9" },
  }), f.env, f.ctx, async () => Response.json({}), f.cache);
  assert.equal((await run("checkout")).status, 200);
  assert.equal((await run("portal")).status, 200);
  assert.equal((await run("change")).status, 429);
});

test("rate limiter outages, missing IP and missing Origin fail closed", async () => {
  const f = fixtures();
  f.env.AUTH_RATE_LIMITER = { async limit() { throw new Error("unavailable"); } };
  let calls = 0;
  const run = (headers: Record<string, string>) => handleEdgeRequest(new Request("https://www.meetingflowapp.com/api/auth/signin", { method: "POST", headers }), f.env, f.ctx,
    async () => { calls++; return Response.json({}); }, f.cache);
  assert.equal((await run({ origin: "https://www.meetingflowapp.com", "cf-connecting-ip": "192.0.2.8" })).status, 503);
  assert.equal((await run({ origin: "https://www.meetingflowapp.com" })).status, 503);
  assert.equal((await run({ "cf-connecting-ip": "192.0.2.8" })).status, 403);
  assert.equal(calls, 0);
});

test("Turnstile checks success, action and hostname before allowing auth", async () => {
  for (const result of [
    { success: false, "error-codes": ["timeout-or-duplicate"] },
    { success: true, action: "reset", hostname: "www.meetingflowapp.com" },
    { success: true, action: "signin", hostname: "attacker.example" },
    { success: true },
  ]) {
    const denied = await verifyTurnstile("secret", "token", "signin", "www.meetingflowapp.com", null,
      async () => Response.json(result));
    assert.equal(denied?.status, 400);
  }
  let sent: Record<string, unknown> = {};
  const accepted = await verifyTurnstile("secret", "token", "signin", "www.meetingflowapp.com", "192.0.2.8",
    async (_url, options) => { sent = JSON.parse(options!.body as string); return Response.json({ success: true, action: "signin", hostname: "www.meetingflowapp.com" }); });
  assert.equal(accepted, null);
  assert.deepEqual(sent, { secret: "secret", response: "token", remoteip: "192.0.2.8" });
});

test("Cloudflare test-key results pass outside production only", async () => {
  const testKeyResult = async () => Response.json({
    success: true, hostname: "example.com", metadata: { result_with_testing_key: true },
  });
  const env = process.env as Record<string, string | undefined>;
  const previous = env.NODE_ENV;
  try {
    env.NODE_ENV = "development";
    assert.equal(await verifyTurnstile("secret", "token", "signin", "localhost", null, testKeyResult), null);
    env.NODE_ENV = "production";
    assert.equal((await verifyTurnstile("secret", "token", "signin", "www.meetingflowapp.com", null, testKeyResult))?.status, 400);
  } finally {
    env.NODE_ENV = previous;
  }
  // A failed test-key challenge still fails.
  env.NODE_ENV = "development";
  try {
    assert.equal((await verifyTurnstile("secret", "token", "signin", "localhost", null,
      async () => Response.json({ success: false, metadata: { result_with_testing_key: true } })))?.status, 400);
  } finally {
    env.NODE_ENV = previous;
  }
});

test("missing/oversized tokens and Siteverify failures fail closed", async () => {
  let calls = 0;
  const unavailable = async () => { calls++; throw new Error("timeout"); };
  for (const token of [null, "", "x".repeat(2049)]) assert.equal((await verifyTurnstile("secret", token, "signin", "www.meetingflowapp.com", null, unavailable))?.status, 400);
  assert.equal(calls, 0);
  assert.equal((await verifyTurnstile("", "token", "signin", "www.meetingflowapp.com", null, unavailable))?.status, 503);
  assert.equal((await verifyTurnstile("secret", "token", "signin", "www.meetingflowapp.com", null, unavailable))?.status, 503);
  assert.equal((await verifyTurnstile("secret", "token", "signin", "www.meetingflowapp.com", null, async () => new Response("error", { status: 500 })))?.status, 503);
});
