import assert from "node:assert/strict";
import { test } from "node:test";
import { channelFromCookie, classifySignupChannel, countryIdentity, normalizeChannel } from "../lib/signup-acquisition";
const site = "https://www.meetingflowapp.com/";
test("signup acquisition identifies tagged channels and advertising evidence", () => {
  for (const [query, expected] of [
    ["utm_source=google&utm_medium=cpc", "paid_search"],
    ["utm_source=facebook&utm_medium=cpc", "paid_social"],
    ["utm_medium=paid_social", "paid_social"], ["gclid=123", "paid_search"],
    ["msclkid=123", "paid_search"], ["fbclid=123", "social"],
    ["utm_medium=email", "email"], ["utm_medium=organic", "organic_search"],
    ["utm_source=chatgpt.com", "ai"], ["utm_medium=affiliate", "affiliate"],
    ["utm_medium=display", "display"], ["utm_source=partner", "other"],
  ]) assert.equal(classifySignupChannel(`${site}?${query}`, ""), expected, query);
});
test("referrer classification uses exact host boundaries and ignores authentication", () => {
  for (const [host, expected] of [
    ["www.google.com", "organic_search"], ["www.google.co.uk", "organic_search"],
    ["bing.com", "organic_search"], ["chatgpt.com", "ai"],
    ["gemini.google.com", "ai"], ["claude.ai", "ai"],
    ["l.facebook.com", "social"], ["t.co", "social"], ["mail.google.com", "email"],
    ["accounts.google.com", "unknown"], ["www.meetingflowapp.com", "unknown"],
    ["accounts.google.com.evil.test", "referral"], ["google.com.evil.test", "referral"],
  ]) assert.equal(classifySignupChannel(site, `https://${host}/private?email=private`), expected, host);
  assert.equal(classifySignupChannel(site, ""), "direct");
  assert.equal(classifySignupChannel(site, "invalid"), "unknown");
});
test("unknown values never become direct traffic or arbitrary badge copy", () => {
  assert.equal(normalizeChannel("<script>"), "unknown");
  assert.equal(normalizeChannel("constructor"), "unknown");
  assert.equal(channelFromCookie(null), "unknown");
  assert.equal(channelFromCookie("other=123; mf-signup-channel-v1=ai; session=private"), "ai");
});
test("country flags accept actual region codes and provide accessible names", () => {
  assert.deepEqual(countryIdentity("bd"), { code: "BD", name: "Bangladesh", flag: "🇧🇩" });
  assert.equal(countryIdentity("US")?.name, "United States");
  for (const code of [null, "Unknown", "XX", "ZZ", "T1", "USA", "QQ"]) assert.equal(countryIdentity(code), null);
});

test("capture preserves first touch across navigation, respects rejection and tolerates blocked storage", async () => {
  const { captureSignupChannel } = await import("../lib/signup-acquisition-client");
  const cookies = new Map<string, string>();
  const documentStub = {
    referrer: "https://www.google.com/",
    get cookie() { return [...cookies].map(([key, value]) => `${key}=${value}`).join("; "); },
    set cookie(raw: string) {
      const [pair] = raw.split(";");
      const [key, value] = pair.split("=");
      if (raw.includes("Max-Age=0")) cookies.delete(key); else cookies.set(key, value);
    },
  };
  const prior = ["document", "location", "localStorage"].map((key) => [key, Object.getOwnPropertyDescriptor(globalThis, key)] as const);
  try {
    Object.defineProperty(globalThis, "document", { configurable: true, value: documentStub });
    Object.defineProperty(globalThis, "location", { configurable: true, value: { href: site, protocol: "https:" } });
    Object.defineProperty(globalThis, "localStorage", { configurable: true, value: { getItem: () => null } });
    captureSignupChannel();
    assert.equal(channelFromCookie(documentStub.cookie), "organic_search");
    documentStub.referrer = "https://chatgpt.com/";
    captureSignupChannel();
    assert.equal(channelFromCookie(documentStub.cookie), "organic_search");
    captureSignupChannel(false);
    assert.equal(documentStub.cookie, "");
    Object.defineProperty(globalThis, "localStorage", { configurable: true, value: { getItem() { throw new Error("blocked"); } } });
    assert.doesNotThrow(() => captureSignupChannel());
    assert.equal(documentStub.cookie, "");
  } finally {
    for (const [key, descriptor] of prior) {
      if (descriptor) Object.defineProperty(globalThis, key, descriptor);
      else Reflect.deleteProperty(globalThis, key);
    }
  }
});
