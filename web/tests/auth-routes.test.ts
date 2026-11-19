import { POST as captureDesktopCountry } from "../app/api/account/country/route";
import { captureAccountCountry } from "../lib/account-country";
import { test, beforeEach, afterEach } from "node:test";
import assert from "node:assert/strict";
import { POST } from "../app/api/auth/[action]/route";
import { GET as authCallback } from "../app/auth/callback/route";
import { POST as resetAccount } from "../app/api/account/reset-password/route";
import { POST as deleteAccount } from "../app/api/account/delete/route";
import { authState } from "./support/auth-stubs";
import { guardBillingMutation, readAuthBody } from "../lib/cloudflare/security";
import type { SecurityBindings } from "../lib/cloudflare/edge-policy";

const originalFetch = globalThis.fetch;

test("cancelled social login returns a safe retry message and retains the requested plan", async () => {
  const response = await authCallback(new Request("https://www.meetingflowapp.com/auth/callback?error=access_denied&error_description=private-provider-detail&next=%2Fdashboard%2Fbilling&plan=pro"));
  const location = new URL(response.headers.get("location")!);
  assert.equal(location.pathname, "/sign-in");
  assert.equal(location.searchParams.get("auth_error"), "oauth");
  assert.equal(location.searchParams.get("next"), "/dashboard/billing?plan=pro#plans");
  assert.doesNotMatch(location.href, /private-provider-detail/);
  assert.equal(authState.calls.length, 0);
});

beforeEach(() => {
  const limiter = { async limit() { return { success: true }; } };
  authState.env = { AUTH_RATE_LIMITER: limiter, AUTH_EMAIL_RATE_LIMITER: limiter,
    BILLING_RATE_LIMITER: limiter, BILLING_IP_RATE_LIMITER: limiter,
    TURNSTILE_SITE_KEY: "site", TURNSTILE_SECRET_KEY: "secret", CF_VERSION_METADATA: { id: "test" } } as SecurityBindings;
  authState.cf = undefined; authState.countryWrites = []; authState.adminAvailable = true;
  authState.calls = []; authState.session = false; authState.error = null; authState.claims = null; authState.rpcError = null; authState.accessToken = null;
  authState.user = { id: "test-user", email: "test@example.com" };
  globalThis.fetch = async () => Response.json({ success: true, action: "signin", hostname: "www.meetingflowapp.com" });
});
afterEach(() => { globalThis.fetch = originalFetch; });

const validBody = { email: "test@example.com", password: "password123", fullName: "Test user", turnstileToken: "valid" };
function request(action: string, body: unknown = validBody, origin = "https://www.meetingflowapp.com") {
  return new Request(`https://www.meetingflowapp.com/api/auth/${action}`, { method: "POST",
    headers: { origin, "Content-Type": "application/json" }, body: JSON.stringify(body) });
}
function run(action: string, body?: unknown, origin?: string) {
  return POST(request(action, body, origin), { params: Promise.resolve({ action }) });
}

test("auth rejects CSRF, invalid input, missing captcha and account limits before Supabase", async () => {
  assert.equal((await run("signin", validBody, "https://attacker.example")).status, 403);
  assert.equal((await run("signup", { ...validBody, fullName: "" })).status, 400);
  assert.equal((await run("signin", { ...validBody, email: "invalid" })).status, 400);
  assert.equal((await run("signin", { ...validBody, turnstileToken: null })).status, 400);
  authState.env.AUTH_EMAIL_RATE_LIMITER = { async limit() { return { success: false }; } };
  assert.equal((await run("signin")).status, 429);
  assert.equal(authState.calls.length, 0);
});

test("valid signin reaches Supabase and returns no tokens in private JSON", async () => {
  const response = await run("signin");
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { signedIn: true });
  assert.match(response.headers.get("Cache-Control")!, /no-store/);
  assert.deepEqual(authState.calls, [{ method: "signin", input: { email: "test@example.com", password: "password123" } }]);
});

test("signup keeps confirmation flow and rejects an external callback destination", async () => {
  globalThis.fetch = async () => Response.json({ success: true, action: "signup", hostname: "www.meetingflowapp.com" });
  const response = await run("signup", { ...validBody, next: "https://attacker.example" });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { signedIn: false });
  const input = authState.calls[0].input as { options: { emailRedirectTo: string } };
  const callback = new URL(input.options.emailRedirectTo);
  assert.equal(callback.origin, "https://www.meetingflowapp.com");
  assert.equal(callback.pathname, "/auth/callback");
  assert.equal(callback.searchParams.get("next"), "/dashboard");
});

test("signed-out reset uses validated captcha and the PKCE callback", async () => {
  globalThis.fetch = async () => Response.json({ success: true, action: "reset", hostname: "www.meetingflowapp.com" });
  const response = await run("reset", { email: "test@example.com", turnstileToken: "valid" });
  assert.equal(response.status, 200);
  assert.deepEqual(authState.calls, [{ method: "reset", input: { email: "test@example.com", redirectTo: "https://www.meetingflowapp.com/auth/callback?next=/reset-password" } }]);
});

test("replayed token and verification outage do not create an auth session", async () => {
  let limitedEmails = 0;
  authState.env.AUTH_EMAIL_RATE_LIMITER = { async limit() { limitedEmails++; return { success: true }; } };
  globalThis.fetch = async () => Response.json({ success: false, "error-codes": ["timeout-or-duplicate"] });
  assert.equal((await run("signin")).status, 400);
  globalThis.fetch = async () => { throw new Error("offline"); };
  assert.equal((await run("signin")).status, 503);
  assert.equal(authState.calls.length, 0);
  assert.equal(limitedEmails, 0);
});

test("Supabase authentication errors do not leak account existence", async () => {
  authState.error = { status: 400 };
  const response = await run("signin");
  assert.equal(response.status, 400);
  assert.match((await response.json()).error, /Check your email and password/);
});

test("billing user budget is keyed by verified user, with retry and fail-closed responses", async () => {
  let key = "";
  authState.env.BILLING_RATE_LIMITER = { async limit(options) { key = options.key; return { success: false }; } };
  const response = await guardBillingMutation(request("signin"), "verified-user");
  assert.equal(key, "billing:user:verified-user");
  assert.equal(response?.status, 429);
  assert.equal(response?.headers.get("Retry-After"), "60");
  authState.env.BILLING_RATE_LIMITER = { async limit() { throw new Error("offline"); } };
  assert.equal((await guardBillingMutation(request("signin"), "verified-user"))?.status, 503);
});

test("body reader rejects oversized, malformed and non-JSON bodies", async () => {
  assert.equal(await readAuthBody(request("signin", { value: "x".repeat(16_385) })), null);
  assert.equal(await readAuthBody(request("signin", [validBody])), null);
  assert.equal(await readAuthBody(new Request("https://example.com", { method: "POST", body: "invalid" })), null);
});

test("account recovery requires a session, ignores client email and shares reset email budget", async () => {
  const resetRequest = () => new Request("https://www.meetingflowapp.com/api/account/reset-password", { method: "POST", headers: { origin: "https://www.meetingflowapp.com" }, body: JSON.stringify({ email: "victim@example.com" }) });
  authState.user = null;
  assert.equal((await resetAccount(resetRequest())).status, 401);
  assert.equal(authState.calls.length, 0);
  authState.user = { id: "test-user", email: "test@example.com" };
  assert.equal((await resetAccount(resetRequest())).status, 200);
  assert.equal((authState.calls[0].input as { email: string }).email, "test@example.com");
  authState.env.AUTH_EMAIL_RATE_LIMITER = { async limit() { return { success: false }; } };
  assert.equal((await resetAccount(resetRequest())).status, 429);
  assert.equal(authState.calls.length, 1);
});

test("account deletion requires same origin and a recent real sign-in", async () => {
  const now = Math.floor(Date.now() / 1000);
  const deleteRequest = (origin = "https://www.meetingflowapp.com") =>
    new Request("https://www.meetingflowapp.com/api/account/delete", { method: "POST", headers: { origin } });

  authState.claims = { sub: "test-user", amr: [{ method: "password", timestamp: now - 60 }] };
  assert.equal((await deleteAccount(deleteRequest("https://attacker.example"))).status, 403);
  assert.equal(authState.calls.length, 0);

  authState.user = null;
  assert.equal((await deleteAccount(deleteRequest())).status, 401);

  // A long-lived refreshed session is not proof the owner is present.
  authState.user = { id: "test-user", email: "test@example.com" };
  authState.claims = { sub: "test-user", amr: [{ method: "password", timestamp: now - 3_600 }] };
  const stale = await deleteAccount(deleteRequest());
  assert.equal(stale.status, 403);
  assert.equal((await stale.json()).reauth_required, true);
  authState.claims = { sub: "test-user" };
  assert.equal((await deleteAccount(deleteRequest())).status, 403);
  authState.claims = { sub: "test-user", amr: [{ method: "password", timestamp: now + 60 }] };
  assert.equal((await deleteAccount(deleteRequest())).status, 403);
  authState.claims = { sub: "test-user", amr: [{ method: "refresh_token", timestamp: now }] };
  assert.equal((await deleteAccount(deleteRequest())).status, 403);
  authState.claims = { sub: "someone-else", amr: [{ method: "password", timestamp: now }] };
  assert.equal((await deleteAccount(deleteRequest())).status, 403);
  assert.equal(authState.calls.length, 0);

  // The newest method counts: an OAuth sign-in after an old password one.
  authState.claims = { sub: "test-user", amr: [{ method: "password", timestamp: now - 9_000 }, { method: "oauth", timestamp: now - 30 }] };
  const ok = await deleteAccount(deleteRequest());
  assert.equal(ok.status, 200);
  assert.deepEqual(authState.calls.map((call) => call.method), ["rpc", "signout"]);

  authState.cf = undefined; authState.countryWrites = []; authState.adminAvailable = true;
  authState.calls = [];
  authState.rpcError = { code: "P0004", message: "live subscription" };
  assert.equal((await deleteAccount(deleteRequest())).status, 409);
  authState.rpcError = { code: "PT403", message: "recent authentication required" };
  const rpcRefusal = await deleteAccount(deleteRequest());
  assert.equal(rpcRefusal.status, 403);
  assert.equal((await rpcRefusal.json()).reauth_required, true);
  authState.rpcError = null;
});

test("account deletion revokes calendar access at the provider first, and never depends on it", async () => {
  const now = Math.floor(Date.now() / 1000);
  const deleteRequest = () => new Request("https://www.meetingflowapp.com/api/account/delete", { method: "POST", headers: { origin: "https://www.meetingflowapp.com" } });
  authState.claims = { sub: "test-user", amr: [{ method: "password", timestamp: now - 30 }] };
  authState.accessToken = "user-jwt";
  const seen: { url: string; auth: string | null; body: string }[] = [];
  globalThis.fetch = async (input, init) => {
    seen.push({ url: String(input), auth: new Headers(init?.headers).get("Authorization"), body: String(init?.body) });
    authState.calls.push({ method: "fetch", input: String(input) });
    return Response.json({ ok: true });
  };
  assert.equal((await deleteAccount(deleteRequest())).status, 200);
  assert.deepEqual(authState.calls.map((call) => call.method), ["fetch", "rpc", "signout"]);
  assert.match(seen[0].url, /\/functions\/v1\/calendar-oauth$/);
  assert.equal(seen[0].auth, "Bearer user-jwt");
  assert.deepEqual(JSON.parse(seen[0].body), { action: "disconnect_all" });

  // A calendar service that is down must not keep anyone from deleting their account.
  authState.calls = [];
  globalThis.fetch = async () => { throw new Error("calendar service offline"); };
  assert.equal((await deleteAccount(deleteRequest())).status, 200);
  assert.deepEqual(authState.calls.map((call) => call.method), ["rpc", "signout"]);
  authState.accessToken = null;
});

test("email signup passes only the validated acquisition channel into Auth metadata", async () => {
  globalThis.fetch = async () => Response.json({ success: true, action: "signup", hostname: "www.meetingflowapp.com" });
  const req = request("signup");
  req.headers.set("cookie", "mf-signup-channel-v1=organic_search; private=secret");
  assert.equal((await POST(req, { params: Promise.resolve({ action: "signup" }) })).status, 200);
  const input = authState.calls[0].input as { options: { data: Record<string, string> } };
  assert.deepEqual(input.options.data, { full_name: "Test user", signup_channel: "organic_search" });
});


test("OAuth callback records a known channel without blocking login on analytics failure", async () => {
  authState.rpcError = { code: "PGRST202", message: "migration pending" };
  const response = await authCallback(new Request("https://www.meetingflowapp.com/auth/callback?code=valid&next=/dashboard", {
    headers: { cookie: "mf-signup-channel-v1=ai" },
  }));
  assert.equal(response.status, 307);
  assert.equal(response.headers.get("location"), "https://www.meetingflowapp.com/dashboard");
  assert.deepEqual(authState.calls.map(call => call.method), ["exchange", "rpc"]);
});

test("OAuth callback skips analytics for absent evidence and unsuccessful authentication", async () => {
  await authCallback(new Request("https://www.meetingflowapp.com/auth/callback?code=valid"));
  assert.deepEqual(authState.calls.map(call => call.method), ["exchange"]);
  authState.cf = undefined; authState.countryWrites = []; authState.adminAvailable = true;
  authState.calls = [];
  authState.error = { status: 400 };
  const response = await authCallback(new Request("https://www.meetingflowapp.com/auth/callback?code=expired", {
    headers: { cookie: "mf-signup-channel-v1=paid_search" },
  }));
  assert.match(response.headers.get("location")!, /auth_error=link/);
  assert.deepEqual(authState.calls.map(call => call.method), ["exchange"]);
});

test("country capture uses Cloudflare metadata and skips unknown or unavailable sources", async () => {
  authState.cf = { country: "BD" };
  await captureAccountCountry("test-user");
  assert.deepEqual(authState.countryWrites, [{ country_code: "BD" }]);
  authState.countryWrites = [];
  authState.cf = { country: "XX" };
  await captureAccountCountry("test-user");
  authState.cf = undefined;
  await captureAccountCountry("test-user");
  authState.cf = { country: "BD" };
  authState.adminAvailable = false;
  await captureAccountCountry("test-user");
  assert.deepEqual(authState.countryWrites, []);
});

test("successful web signup captures the account country without requiring an email-confirmed session", async () => {
  globalThis.fetch = async () => Response.json({ success: true, action: "signup", hostname: "www.meetingflowapp.com" });
  authState.cf = { country: "BD" };
  const response = await run("signup");
  assert.equal(response.status, 200);
  assert.deepEqual(authState.countryWrites, [{ country_code: "BD" }]);
});

test("failed web sign-in cannot record a country", async () => {
  authState.cf = { country: "BD" };
  authState.error = { status: 400 };
  const response = await run("signin");
  assert.equal(response.status, 400);
  assert.deepEqual(authState.countryWrites, []);
});


test("desktop country capture requires a verified bearer and ignores client country and identity", async () => {
  const url = "https://www.meetingflowapp.com/api/account/country";
  assert.equal((await captureDesktopCountry(new Request(url, { method: "POST" }))).status, 401);
  authState.cf = { country: "BD" };
  const request = () => new Request(url, { method: "POST",
    headers: { authorization: "Bearer desktop-token", "cf-ipcountry": "US" },
    body: JSON.stringify({ userId: "someone-else", country: "US" }),
  });
  const response = await captureDesktopCountry(request());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { captured: true });
  assert.match(response.headers.get("cache-control")!, /no-store/);
  assert.deepEqual(authState.calls, [{ method: "getUser", input: "desktop-token" }]);
  assert.deepEqual(authState.countryWrites, [{ country_code: "BD" }]);
  authState.countryWrites = [];
  authState.error = { status: 401 };
  assert.equal((await captureDesktopCountry(request())).status, 401);
  assert.deepEqual(authState.countryWrites, []);
});

test("desktop capture reports missing trusted geo for retry instead of accepting client headers", async () => {
  const response = await captureDesktopCountry(new Request("https://www.meetingflowapp.com/api/account/country", {
    method: "POST", headers: { authorization: "Bearer desktop-token", "cf-ipcountry": "US" },
  }));
  assert.deepEqual(await response.json(), { captured: false });
  assert.deepEqual(authState.countryWrites, []);
});
