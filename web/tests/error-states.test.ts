import { test } from "node:test";
import assert from "node:assert/strict";
import { readUserResponse, userFailure, UserRequestError, type UserOperation } from "../lib/user-errors";
import { adminActionFailure, fieldFailure } from "../lib/admin-errors";
import { billingErrorResponse } from "../lib/billing-errors";

async function failureOf(response: Response, operation: UserOperation) {
  try { await readUserResponse(response, operation); }
  catch (error) { assert.ok(error instanceof UserRequestError); return error; }
  assert.fail("Expected a recoverable request failure");
}

test("unknown provider, transport and non-JSON failures never become user copy", async () => {
  for (const operation of ["checkout", "portal", "profile", "reset-email", "password", "delete", "google", "apple"] as const) {
    assert.doesNotMatch(userFailure(operation, new Error("private SQL token=secret Failed to fetch")).message, /private|SQL|secret|Failed to fetch/);
  }
  await assert.rejects(readUserResponse(new Response("<html>provider stack trace</html>", { status: 502 }), "checkout"), (error) => {
    assert.ok(error instanceof UserRequestError);
    assert.match(error.message, /checkout/);
    assert.doesNotMatch(error.message, /html|stack trace/);
    return true;
  });
});

test("session and password errors lead to a usable recovery path", () => {
  assert.equal(userFailure("checkout", undefined, 401).recovery, "signin");
  assert.equal(userFailure("profile", { code: "session_not_found" }).recovery, "signin");
  assert.equal(userFailure("password", { name: "AuthSessionMissingError" }).recovery, "reset");
  assert.equal(userFailure("password", { code: "otp_expired" }).recovery, "reset");
  assert.equal(userFailure("password", { code: "same_password" }).recovery, "edit");
  assert.match(userFailure("password", { code: "weak_password" }).message, /stronger password/);
  assert.match(userFailure("reset-email", undefined, 429).message, /Wait a minute/);
  assert.equal(userFailure("delete", undefined, 409).recovery, "billing");
  assert.equal(userFailure("delete", undefined, 501).recovery, "support");
  assert.equal(userFailure("delete", undefined, 501).support, true);
  assert.equal(userFailure("portal", undefined, 404).recovery, "reload");
  assert.equal(userFailure("checkout", undefined, 400, "unknown internal detail").recovery, "reload");
  assert.equal(userFailure("delete", undefined, 503).recovery, "reload");
  assert.equal(userFailure("delete", undefined, 503).support, true);
  assert.equal(userFailure("delete", new Error("network timeout")).support, undefined);
  assert.equal(userFailure("checkout", undefined, 502).support, true);
  assert.equal(userFailure("checkout", undefined, 429).support, undefined);
  assert.equal(userFailure("profile", undefined, 500).support, undefined);
  assert.equal(userFailure("signin", { code: "user_banned" }).support, true);
});

test("promo and security-check problems retain specific safe instructions", async () => {
  for (const message of ["Invalid promo code.", "Promo code has expired.", "Promo code does not apply to this plan.", "You have already used this code."]) {
    const error = await failureOf(Response.json({ error: message }, { status: 400 }), "checkout");
    assert.equal(error.failure.recovery, "edit");
    assert.ok(error.message.includes(message));
  }
  assert.match(userFailure("signin", undefined, 400, "Security check expired or failed. Please try again.").message, /Security check/);
  assert.doesNotMatch(userFailure("signin", undefined, 400, "private credential rejected").message, /private/);
});

test("shared failure rules take precedence over operation-specific recovery", () => {
  const cases = [
    { operation: "checkout", status: 403, message: "Invalid promo code.", recovery: "reload" },
    { operation: "checkout", status: 429, message: "Invalid promo code.", recovery: "retry" },
    { operation: "checkout", status: 401, message: "Invalid promo code.", recovery: "signin" },
    { operation: "delete", status: 401, recovery: "signin" },
    { operation: "password", status: 401, recovery: "reset" },
  ] as const;
  for (const row of cases) {
    assert.equal(userFailure(row.operation, undefined, row.status, "message" in row ? row.message : undefined).recovery, row.recovery);
  }
  assert.equal(userFailure("checkout", { status: 401 }, 400).recovery, "reload", "explicit HTTP status wins over SDK status");
  assert.equal(userFailure("checkout", { code: "user_banned" }, 429).recovery, "support", "account restriction wins over rate limit");
  const existing = { message: "Safe existing failure", recovery: "edit" } as const;
  assert.equal(userFailure("checkout", new UserRequestError(existing), 401), existing);
});

test("only validated support references survive failed responses", async () => {
  for (const reference of ["private SQL", 12, "MF-not-a-uuid"]) {
    assert.equal((await failureOf(Response.json({ error: "private", reference }, { status: 500 }), "portal")).failure.reference, undefined);
  }
  for (const body of [null, false, "private"]) {
    const error = await failureOf(Response.json(body), "checkout");
    assert.equal(error.failure.recovery, "retry");
  }
  assert.deepEqual(await readUserResponse(Response.json({ url: "/safe" }), "checkout"), { url: "/safe" });
});

test("billing responses keep private diagnostics in logs and carry a matching reference", async () => {
  const logged: unknown[][] = [];
  const original = console.error;
  console.error = (...args) => { logged.push(args); };
  try {
    const response = billingErrorResponse("checkout", 502, { error: "provider secret SQL details" });
    const body = await response.clone().json();
    assert.doesNotMatch(body.error, /secret|SQL|provider/);
    assert.match(body.reference, /^MF-/);
    assert.equal((logged[0][1] as { reference: string }).reference, body.reference);
    const caught = await failureOf(response, "checkout");
    assert.equal(caught.failure.reference, body.reference);
    const promo = billingErrorResponse("checkout", 400, { error: "Invalid promo code." });
    assert.equal((await failureOf(promo, "checkout")).failure.recovery, "edit");
  } finally { console.error = original; }
});

test("admin failures show a safe code, permission hint and traceable reference", () => {
  const original = console.error;
  const logged: unknown[][] = [];
  console.error = (...args) => { logged.push(args); };
  try {
    const result = adminActionFailure("save this plan", { code: "42501", message: "secret database policy" });
    assert.equal(result.code, "42501");
    assert.equal(result.support, true);
    assert.match(result.message, /permission|administrator/);
    assert.doesNotMatch(result.message, /secret|database policy|Nothing was updated/);
    assert.equal((logged[0][1] as { reference: string }).reference, result.reference);
    assert.equal(adminActionFailure("save", { code: "unsafe <code>", message: "private" }).code, undefined);
    assert.equal(adminActionFailure("save", { code: "23505", message: "duplicate" }).support, false);
    assert.match(adminActionFailure("save", { code: "RECORD_NOT_FOUND", message: "private" }).message, /no longer available/);
    assert.equal(adminActionFailure("save", { code: "RECORD_NOT_FOUND", message: "private" }).support, false);
    assert.deepEqual(fieldFailure("email", "Enter a valid email." ).fieldErrors, { email: "Enter a valid email." });
  } finally { console.error = original; }
});

test("an Auth or database outage is not treated as being signed out", async () => {
  const { isAuthOutage, isDataOutage } = await import("../lib/service-outage");
  // Signed out, or a rejected session: the normal sign-in redirect.
  assert.equal(isAuthOutage(null), false);
  assert.equal(isAuthOutage({ name: "AuthSessionMissingError", status: 400 }), false);
  assert.equal(isAuthOutage({ name: "AuthApiError", status: 401, code: "bad_jwt" }), false);
  assert.equal(isAuthOutage({ name: "AuthApiError", status: 403 }), false);
  // Our outage: keep the visitor signed in and say so.
  assert.equal(isAuthOutage({ name: "AuthRetryableFetchError", status: 0 }), true);
  assert.equal(isAuthOutage({ name: "AuthApiError", status: 503 }), true);
  assert.equal(isAuthOutage({ name: "AuthApiError", status: 402 }), true, "Supabase org over quota");
  assert.equal(isDataOutage({ message: "TypeError: fetch failed" }), true);
  assert.equal(isDataOutage({ code: "42501", message: "permission denied for table user_subscriptions" }), false);
  assert.equal(isDataOutage(null), false);
});
