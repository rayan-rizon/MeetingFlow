import { strict as assert } from "node:assert";
import { confirmedPurchase } from "./purchase.ts";
import {
  googlePurchase,
  metaPurchase,
} from "../purchase-event-worker/payload.ts";

const base = {
  livemode: true,
  id: "in_123",
  paid: true,
  status: "paid",
  amount_paid: 1990,
  currency: "usd",
  billing_reason: "subscription_create",
};
const created = 1791890000;
const first = confirmedPurchase(base, "invoice", "user", "pro", created)!;
assert.equal(first.transaction_id, "in_123");
assert.equal(first.purchase_type, "subscription");
assert.equal(
  confirmedPurchase(
    { ...base, billing_reason: "subscription_cycle" },
    "invoice",
    "user",
    "pro",
    created,
  )!.purchase_type,
  "renewal",
);
for (
  const change of [
    { livemode: false },
    { amount_paid: 0 },
    { amount_paid: -1 },
    { amount_paid: 19.5 },
    { paid: false },
    { status: "open" },
  ]
) {
  assert.equal(
    confirmedPurchase(
      { ...base, ...change },
      "invoice",
      "user",
      "pro",
      created,
    ),
    null,
  );
}
const pack = {
  livemode: true,
  id: "cs_123",
  payment_intent: "pi_123",
  payment_status: "paid",
  amount_total: 900,
  currency: "usd",
};
const packPurchase = confirmedPurchase(
  pack,
  "checkout",
  "user",
  "pack",
  created,
)!;
assert.equal(packPurchase.transaction_id, "pi_123");
assert.equal(
  confirmedPurchase(
    { ...pack, payment_status: "unpaid" },
    "checkout",
    "user",
    "pack",
    created,
  ),
  null,
);
assert.equal(
  confirmedPurchase(
    {
      livemode: true,
      id: "pi_123",
      status: "succeeded",
      amount_received: 900,
      currency: "usd",
    },
    "topup",
    "user",
    "pack",
    created,
  )!.transaction_id,
  packPurchase.transaction_id,
);
assert.throws(() =>
  confirmedPurchase(
    { ...base, currency: "jpy" },
    "invoice",
    "user",
    "pro",
    created,
  )
);
assert.throws(() =>
  confirmedPurchase(
    { ...base, id: "cs_123" },
    "invoice",
    "user",
    "pro",
    created,
  )
);
const ga = googlePurchase(
  first,
  { client_id: "123.456", session_id: "456" },
  first.occurred_at,
);
assert.equal(ga.events[0].params.value, 19.9);
assert.equal(ga.events[0].params.transaction_id, "in_123");
assert.equal(ga.events[0].params.session_id, "456");
assert.equal(
  googlePurchase(
    first,
    { client_id: "123.456", session_id: "456" },
    new Date((created - 90000) * 1000).toISOString(),
  ).events[0].params.session_id,
  undefined,
);
const meta = metaPurchase(first, { fbp: "fb.1.1791890000000.123" });
assert.equal(meta.data[0].event_name, "Purchase");
assert.equal(meta.data[0].event_id, ga.events[0].params.transaction_id);
assert.equal(meta.data[0].custom_data.value, 19.9);
for (const payload of [ga, meta]) {
  for (const field of ["user_id", "email", "name", "card", "transcript"]) {
    assert.equal(Object.hasOwn(payload, field), false);
  }
}
console.log("Confirmed purchase and provider payload tests passed");
