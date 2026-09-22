import { assertEquals, assertMatch, assertNotEquals } from "jsr:@std/assert";
import {
  checkoutIntentFingerprint,
  isRequestUUID,
  resolveCheckoutRequestId,
  stripeIdempotencyKey,
} from "./security.ts";

Deno.test("checkout request ids preserve valid UUIDs and bound legacy retries", async () => {
  const supplied = "550e8400-e29b-41d4-a716-446655440000";
  assertEquals(isRequestUUID(supplied), true);
  assertEquals(await resolveCheckoutRequestId(supplied, "ignored"), supplied);

  const first = await resolveCheckoutRequestId(
    null,
    "user:starter:monthly",
    1_000_000,
  );
  const retry = await resolveCheckoutRequestId(
    undefined,
    "user:starter:monthly",
    1_000_001,
  );
  const later = await resolveCheckoutRequestId(
    undefined,
    "user:starter:monthly",
    1_600_001,
  );
  assertEquals(first, retry);
  assertNotEquals(first, later);
  assertMatch(first, /^[0-9a-f-]{36}$/);
});

Deno.test("fingerprints bind parameters and Stripe keys remain scoped", async () => {
  const monthly = await checkoutIntentFingerprint({
    plan: "starter",
    interval: "monthly",
  });
  const annual = await checkoutIntentFingerprint({
    interval: "annual",
    plan: "starter",
  });
  assertNotEquals(monthly, annual);
  assertEquals(monthly.length, 64);
  assertEquals(
    (await stripeIdempotencyKey(
      "checkout",
      "user-a",
      "550e8400-e29b-41d4-a716-446655440000",
      monthly,
    )).startsWith("meeting-flow-checkout-"),
    true,
  );
  assertNotEquals(
    await stripeIdempotencyKey(
      "checkout",
      "user-a",
      "550e8400-e29b-41d4-a716-446655440000",
      monthly,
    ),
    await stripeIdempotencyKey(
      "checkout",
      "user-b",
      "550e8400-e29b-41d4-a716-446655440000",
      monthly,
    ),
  );
});
