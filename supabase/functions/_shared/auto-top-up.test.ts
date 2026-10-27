import { assertEquals } from "jsr:@std/assert@1";
import { autoChargeOutcome, chargeableCard, pauseReasonFor } from "./auto-top-up.ts";

Deno.test("a succeeded charge grants credits and keeps auto top-up on", () => {
  const outcome = autoChargeOutcome({ ok: true, status: 200, data: { id: "pi_1", status: "succeeded" } });
  assertEquals(outcome.kind, "succeeded");
  assertEquals(pauseReasonFor(outcome), null);
});

Deno.test("a bank asking for 3-D Secure pauses auto top-up instead of retrying", () => {
  const outcome = autoChargeOutcome({ ok: false, status: 402, data: { error: {
    type: "card_error", code: "authentication_required", payment_intent: { id: "pi_2", status: "requires_payment_method" },
  } } });
  assertEquals(outcome, { kind: "authentication_required", intentId: "pi_2" });
  assertEquals(pauseReasonFor(outcome), "authentication_required");
});

Deno.test("a declined card pauses auto top-up", () => {
  const withIntent = autoChargeOutcome({ ok: false, status: 402, data: { error: {
    type: "card_error", code: "card_declined", payment_intent: { id: "pi_3", status: "requires_payment_method" },
  } } });
  assertEquals(pauseReasonFor(withIntent), "card_declined");
  const withoutIntent = autoChargeOutcome({ ok: false, status: 402, data: { error: { type: "card_error" } } });
  assertEquals(pauseReasonFor(withoutIntent), "card_declined");
});

Deno.test("an unknown transport result is left to reconciliation, never retried", () => {
  assertEquals(autoChargeOutcome({ ok: false, status: 500, data: {} }).kind, "processing");
  assertEquals(autoChargeOutcome({ ok: true, status: 200, data: { id: "pi_4", status: "processing" } }).kind, "processing");
});

Deno.test("expired or non-card payment methods are not charged", () => {
  const now = new Date(Date.UTC(2026, 9, 28));
  assertEquals(chargeableCard({ type: "card", card: { last4: "4242", brand: "visa", exp_year: 2026, exp_month: 9 } }, now), null);
  assertEquals(chargeableCard({ type: "sepa_debit" }, now), null);
  assertEquals(chargeableCard({ type: "card", card: { last4: "4242", brand: "visa", exp_year: 2027, exp_month: 1 } }, now),
    { brand: "visa", last4: "4242" });
});
