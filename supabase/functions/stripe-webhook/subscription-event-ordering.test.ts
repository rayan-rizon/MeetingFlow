import { strict as assert } from "node:assert";
import {
  compareStripeEventCursor,
  stripeEventCursor,
} from "./subscription-event-ordering.ts";

assert.deepEqual(
  stripeEventCursor({ id: "evt_1", type: "customer.subscription.updated", created: 100 }),
  { id: "evt_1", type: "customer.subscription.updated", created: 100 },
);
assert.throws(() => stripeEventCursor({ id: "evt_1", created: 100 }));

assert.equal(compareStripeEventCursor(null, null, 100, "evt_100"), 1);
assert.equal(compareStripeEventCursor(200, "evt_200", 100, "evt_100"), -1);
assert.equal(compareStripeEventCursor(100, "evt_100", 100, "evt_100"), 0);
assert.equal(compareStripeEventCursor(100, "evt_a", 100, "evt_b"), 1);
assert.equal(compareStripeEventCursor(100, "evt_b", 100, "evt_a"), -1);

let cursor: { created: number; id: string; status: string } | null = null;
for (const incoming of [
  { created: 200, id: "evt_updated", status: "active" },
  { created: 100, id: "evt_failed", status: "past_due" },
  { created: 300, id: "evt_renewed", status: "active" },
  { created: 300, id: "evt_renewed", status: "canceled" },
]) {
  if (
    compareStripeEventCursor(
      cursor?.created ?? null,
      cursor?.id ?? null,
      incoming.created,
      incoming.id,
    ) === 1
  ) {
    cursor = incoming;
  }
}
assert.deepEqual(cursor, { created: 300, id: "evt_renewed", status: "active" });

console.log("Stripe event ordering tests passed");
