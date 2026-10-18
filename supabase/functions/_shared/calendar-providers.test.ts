import { strict as assert } from "node:assert";
import { exchangeCode, fetchEvents, refreshAccessToken, ReauthRequired, revokeToken } from "./calendar-providers.ts";

const creds = { clientId: "cid", clientSecret: "csecret" };

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

/** A fake fetch that records every call and answers from a queue. */
function fakeFetch(...answers: Response[]) {
  const calls: { url: string; init?: RequestInit }[] = [];
  const impl = ((input: RequestInfo | URL, init?: RequestInit) => {
    calls.push({ url: String(input), init });
    return Promise.resolve(answers.shift() ?? jsonResponse({}, 500));
  }) as typeof fetch;
  return { impl, calls };
}

Deno.test("code exchange returns the tokens and posts the client secret in the body", async () => {
  const { impl, calls } = fakeFetch(jsonResponse({ access_token: "at", refresh_token: "rt", id_token: "id", scope: "s" }));
  const out = await exchangeCode("google", "the-code", creds, "https://x/cb", impl);
  assert.deepEqual(out, { accessToken: "at", refreshToken: "rt", idToken: "id", scope: "s" });
  const body = String(calls[0].init?.body);
  assert.ok(body.includes("grant_type=authorization_code"));
  assert.ok(body.includes("client_secret=csecret"));
  assert.ok(!calls[0].url.includes("csecret"), "the secret must never be in a URL");
});

Deno.test("a failed exchange throws without leaking the code", async () => {
  const { impl } = fakeFetch(jsonResponse({ error: "invalid_grant" }, 400));
  await assert.rejects(() => exchangeCode("microsoft", "secret-code", creds, "https://x/cb", impl), (e: Error) => {
    assert.ok(!e.message.includes("secret-code"));
    return true;
  });
});

Deno.test("refresh returns an access token and reports no rotation when unchanged", async () => {
  const { impl } = fakeFetch(jsonResponse({ access_token: "at2", refresh_token: "same" }));
  const out = await refreshAccessToken("google", "same", creds, impl);
  assert.deepEqual(out, { accessToken: "at2", rotatedRefreshToken: null });
});

Deno.test("a rotated Microsoft refresh token is surfaced and the scope is resent", async () => {
  const { impl, calls } = fakeFetch(jsonResponse({ access_token: "at2", refresh_token: "new" }));
  const out = await refreshAccessToken("microsoft", "old", creds, impl);
  assert.equal(out.rotatedRefreshToken, "new");
  assert.ok(String(calls[0].init?.body).includes("scope="));
});

Deno.test("a revoked refresh token asks the user to reconnect", async () => {
  const { impl } = fakeFetch(jsonResponse({ error: "invalid_grant" }, 400));
  await assert.rejects(() => refreshAccessToken("google", "rt", creds, impl), ReauthRequired);
});

Deno.test("Google events are requested for the window and normalised", async () => {
  const { impl, calls } = fakeFetch(jsonResponse({
    items: [
      { id: "1", summary: "Sync", start: { dateTime: "2026-10-19T10:00:00Z" }, end: { dateTime: "2026-10-19T10:30:00Z" } },
      { id: "2", status: "cancelled", start: { dateTime: "2026-10-19T11:00:00Z" }, end: { dateTime: "2026-10-19T11:30:00Z" } },
    ],
  }));
  const window = { from: new Date("2026-10-19T00:00:00Z"), to: new Date("2026-10-20T00:00:00Z") };
  const events = await fetchEvents("google", "at", "me@x.com", window, impl);
  assert.deepEqual(events.map((e) => e.id), ["google:1"]);
  const url = new URL(calls[0].url);
  assert.equal(url.searchParams.get("singleEvents"), "true");
  assert.equal(url.searchParams.get("timeMin"), "2026-10-19T00:00:00.000Z");
  assert.equal((calls[0].init?.headers as Record<string, string>).Authorization, "Bearer at");
});

Deno.test("Graph events ask for UTC and are normalised", async () => {
  const { impl, calls } = fakeFetch(jsonResponse({
    value: [{ id: "a", subject: "Review", start: { dateTime: "2026-10-19T10:00:00.0000000" }, end: { dateTime: "2026-10-19T10:30:00.0000000" } }],
  }));
  const window = { from: new Date("2026-10-19T00:00:00Z"), to: new Date("2026-10-20T00:00:00Z") };
  const events = await fetchEvents("microsoft", "at", "me@x.com", window, impl);
  assert.deepEqual(events.map((e) => e.id), ["microsoft:a"]);
  assert.equal((calls[0].init?.headers as Record<string, string>).Prefer, 'outlook.timezone="UTC"');
});

Deno.test("an unauthorised events call asks the user to reconnect; a server error does not", async () => {
  const window = { from: new Date("2026-10-19T00:00:00Z"), to: new Date("2026-10-20T00:00:00Z") };
  await assert.rejects(() => fetchEvents("google", "at", "a", window, fakeFetch(jsonResponse({}, 401)).impl), ReauthRequired);
  await assert.rejects(
    () => fetchEvents("google", "at", "a", window, fakeFetch(jsonResponse({}, 503)).impl),
    (e: Error) => !(e instanceof ReauthRequired),
  );
});

Deno.test("revoke calls Google, skips Microsoft, and never throws", async () => {
  const google = fakeFetch(jsonResponse({}));
  await revokeToken("google", "rt", google.impl);
  assert.equal(google.calls.length, 1);
  const microsoft = fakeFetch();
  await revokeToken("microsoft", "rt", microsoft.impl);
  assert.equal(microsoft.calls.length, 0);
  const failing = (() => Promise.reject(new Error("offline"))) as typeof fetch;
  await revokeToken("google", "rt", failing);
});
