import { strict as assert } from "node:assert";
import { deferToWebhook } from "./subscription-sync.ts";

const promo = (over = {}) => ({ id: "sub_new", status: "active", metadata: { promo_code_id: "p1" }, ...over });

Deno.test("a new promotional subscription waits for the webhook's promo checks", () => {
  assert.equal(deferToWebhook(promo(), null), true);
  assert.equal(deferToWebhook(promo({ status: "trialing" }), "sub_other"), true);
});

Deno.test("subscriptions without a promo, already recorded ones, and ended ones sync as before", () => {
  assert.equal(deferToWebhook({ id: "s", status: "active", metadata: {} }, null), false);
  assert.equal(deferToWebhook({ id: "s", status: "active" }, null), false);
  assert.equal(deferToWebhook(promo(), "sub_new"), false);
  assert.equal(deferToWebhook(promo({ status: "canceled" }), null), false);
});
