import { strict as assert } from "node:assert";
import {
  invoiceSubscriptionId,
  subscriptionPeriod,
} from "./stripe-subscription.ts";

// Current API (basil and later): the period lives on the item.
assert.deepEqual(
  subscriptionPeriod({
    items: { data: [{ current_period_start: 1_760_000_000, current_period_end: 1_762_678_400 }] },
  }),
  {
    current_period_start: new Date(1_760_000_000_000).toISOString(),
    current_period_end: new Date(1_762_678_400_000).toISOString(),
  },
);

// Legacy API: the period lives on the subscription.
assert.deepEqual(
  subscriptionPeriod({ current_period_start: 1_760_000_000, current_period_end: 1_762_678_400, items: { data: [{}] } }),
  {
    current_period_start: new Date(1_760_000_000_000).toISOString(),
    current_period_end: new Date(1_762_678_400_000).toISOString(),
  },
);

assert.deepEqual(subscriptionPeriod({}), {
  current_period_start: null,
  current_period_end: null,
});

assert.equal(
  invoiceSubscriptionId({ parent: { subscription_details: { subscription: "sub_new" } } }),
  "sub_new",
);
assert.equal(invoiceSubscriptionId({ subscription: "sub_old" }), "sub_old");
assert.equal(invoiceSubscriptionId({ subscription: { id: "sub_obj" } }), "sub_obj");
assert.equal(invoiceSubscriptionId({ parent: null }), null);
