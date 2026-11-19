import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { NextRequest } from "next/server";
import { updateSession, PATHNAME_HEADER } from "../lib/supabase/middleware";
import { ssrState } from "./support/ssr-stub";

beforeEach(() => { ssrState.refresh = null; ssrState.throwOnClaims = false; });

/** What a downstream server component sees: the headers Next forwards. */
function forwardedCookie(response: Response) {
  return response.headers.get("x-middleware-request-cookie");
}

test("a refreshed session reaches downstream handlers, not the expired cookie", async () => {
  ssrState.refresh = [{ name: "sb-test-auth-token", value: "NEW-TOKEN" }];
  const request = new NextRequest("https://www.meetingflowapp.com/dashboard?tab=usage", { headers: { cookie: "sb-test-auth-token=OLD-EXPIRED; theme=dark" } });
  const response = await updateSession(request);
  const downstream = forwardedCookie(response) ?? "";
  assert.match(downstream, /sb-test-auth-token=NEW-TOKEN/);
  assert.doesNotMatch(downstream, /OLD-EXPIRED/);
  assert.match(downstream, /theme=dark/);
  assert.equal(response.headers.get(`x-middleware-request-${PATHNAME_HEADER}`), "/dashboard?tab=usage");
  assert.match(response.headers.get("set-cookie") ?? "", /sb-test-auth-token=NEW-TOKEN/);
});

test("without a refresh the request passes through untouched", async () => {
  const request = new NextRequest("https://www.meetingflowapp.com/", { headers: { cookie: "sb-test-auth-token=CURRENT" } });
  const response = await updateSession(request);
  assert.match(forwardedCookie(response) ?? "", /CURRENT/);
  assert.equal(response.headers.get("set-cookie"), null);
});

test("an auth outage keeps public pages available", async () => {
  ssrState.throwOnClaims = true;
  const originalWarn = console.warn; console.warn = () => {};
  try {
    const response = await updateSession(new NextRequest("https://www.meetingflowapp.com/pricing"));
    assert.equal(response.status, 200);
    assert.equal(response.headers.get(`x-middleware-request-${PATHNAME_HEADER}`), "/pricing");
  } finally { console.warn = originalWarn; }
});
