import assert from "node:assert/strict";
import { afterEach, test } from "node:test";
import { basicSyncRpc } from "../lib/basic-sync-client";
import { newSyncProfile, syncConflictFields } from "../lib/basic-sync";
import { ALL_PLAN_COPY } from "../lib/plans";
import { syncClientState } from "./support/basic-sync-client-stub";
const originalFetch = globalThis.fetch;
afterEach(() => { globalThis.fetch = originalFetch; syncClientState.session = { user: { id: "account-a" }, access_token: "token-a" }; });

test("sync pricing is included only on paid plans without changing prices", () => {
  for (const plan of ALL_PLAN_COPY) assert.equal(plan.features.find(f => f.label === "Profile, context & settings sync")?.included, plan.id !== "free");
  assert.deepEqual(ALL_PLAN_COPY.map(p => p.fallbackUsdCents), [0, 999, 1499, 1999]);
});
test("web profile uses the cross-platform contract and has no device or session data", () => {
  const profile = newSyncProfile("d0b20000-0000-4000-8000-000000000001");
  assert.equal(profile.length, "Detailed & Thorough"); assert.equal(profile.responseLength, undefined);
  assert.deepEqual(profile.meetingContext, { goal: "", agenda: "", reference: "", boundaries: "" });
  for (const key of ["accessToken", "microphone", "audio", "transcript", "overlayWidth"]) assert.equal(profile[key], undefined);
});
test("signed-out and switched-account requests are rejected before private text leaves the client", async () => {
  let calls = 0; globalThis.fetch = async () => { calls++; return Response.json({}); };
  syncClientState.session = null;
  await assert.rejects(basicSyncRpc("write_basic_sync", "account-a", { p_payload: { resumeText: "Private" } }), /account changed/);
  syncClientState.session = { user: { id: "account-b" }, access_token: "token-b" };
  await assert.rejects(basicSyncRpc("write_basic_sync", "account-a"), /account changed/);
  assert.equal(calls, 0);
});
test("private requests pin the expected account token and preserve optimistic revision", async () => {
  const body = { p_key: "setting:onboardingMeetingAudioLanguage", p_expected_revision: 3, p_payload: { value: "Bengali" }, p_deleted: false };
  globalThis.fetch = async (url, options) => {
    syncClientState.session = { user: { id: "account-b" }, access_token: "token-b" };
    assert.match(String(url), /\/rest\/v1\/rpc\/write_basic_sync$/);
    assert.equal((options?.headers as Record<string, string>).Authorization, "Bearer token-a");
    assert.equal(options?.cache, "no-store"); assert.deepEqual(JSON.parse(String(options?.body)), body);
    return Response.json({ record_key: body.p_key, revision: 4, payload: body.p_payload, deleted: false });
  };
  const result = await basicSyncRpc("write_basic_sync", "account-a", body);
  assert.equal(result.error, null); assert.equal((result.data as { revision: number }).revision, 4);
});
test("conflicts retain their server code so the editor can offer both versions", async () => {
  globalThis.fetch = async () => Response.json({ code: "40001", message: "Review both versions" }, { status: 409 });
  const result = await basicSyncRpc("write_basic_sync", "account-a");
  assert.equal(result.data, null); assert.equal(result.error?.code, "40001");
});

test("conflict review presents changed human fields without opaque identifiers", () => {
  assert.deepEqual(syncConflictFields({ id: "uuid", profileName: "Interview", extraContext: "Local", meetingContext: { goal: "Prepare" } }, { id: "uuid", profileName: "Interview", extraContext: "Cloud", meetingContext: { goal: "Prepare" } }), [{ label: "Additional context", local: "Local", remote: "Cloud" }]);
});
