import assert from "node:assert/strict";
import test from "node:test";
import { contentSecurityPolicy } from "../csp.mjs";

const policy = (options = {}) => {
  const directives = new Map<string, string[]>();
  for (const part of contentSecurityPolicy({ supabaseUrl: "https://abc.supabase.co", ...options }).split("; ")) {
    const [name, ...sources] = part.split(" ");
    directives.set(name, sources);
  }
  return directives;
};

function assertAllowed(csp: Map<string, string[]>, directive: string, source: string, message: string) {
  assert.ok(csp.get(directive)?.includes(source), message);
}

test("every third party the site loads today is allowed where it loads", () => {
  const csp = policy({ sentryDsn: "https://key@o1.ingest.us.sentry.io/2" });
  assertAllowed(csp, "script-src", "https://challenges.cloudflare.com", "Turnstile script");
  assertAllowed(csp, "script-src", "https://www.googletagmanager.com", "GTM script");
  assertAllowed(csp, "script-src", "https://connect.facebook.net", "Meta Pixel script, loaded by the GTM container");
  assertAllowed(csp, "frame-src", "https://challenges.cloudflare.com", "Turnstile frame");
  assertAllowed(csp, "connect-src", "https://abc.supabase.co", "Supabase REST/auth");
  assertAllowed(csp, "connect-src", "wss://abc.supabase.co", "Supabase realtime");
  assertAllowed(csp, "connect-src", "https://*.google-analytics.com", "GA4 collect");
  assertAllowed(csp, "connect-src", "https://www.facebook.com", "Meta Pixel collect");
  assertAllowed(csp, "worker-src", "blob:", "Sentry Replay worker");
  assertAllowed(csp, "script-src", "https://static.cloudflareinsights.com", "Cloudflare Web Analytics beacon, injected by Cloudflare");
  assertAllowed(csp, "connect-src", "https://cloudflareinsights.com", "Cloudflare Web Analytics report");
  assertAllowed(csp, "script-src", "'unsafe-inline'", "Next bootstrap and GTM custom HTML run inline");
});

test("the directives that need no inline allowance are locked down", () => {
  const csp = policy();
  assert.deepEqual(csp.get("object-src"), ["'none'"]);
  assert.deepEqual(csp.get("frame-ancestors"), ["'none'"]);
  assert.deepEqual(csp.get("base-uri"), ["'self'"]);
  assert.deepEqual(csp.get("form-action"), ["'self'"]);
  assert.deepEqual(csp.get("default-src"), ["'self'"]);
});

test("eval is allowed only for `next dev`", () => {
  assert.ok(!policy().get("script-src")?.includes("'unsafe-eval'"));
  assert.ok(policy({ development: true }).get("script-src")?.includes("'unsafe-eval'"));
});

test("a missing or malformed Supabase URL never produces a broken source", () => {
  for (const supabaseUrl of [undefined, "", "not a url"]) {
    const connect = contentSecurityPolicy({ supabaseUrl }).match(/connect-src ([^;]*)/)?.[1] ?? "";
    assert.ok(!/undefined|null|not a url/.test(connect), connect);
  }
});
