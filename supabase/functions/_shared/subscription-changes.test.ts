import { strict as assert } from "node:assert";
import {
  deferredPlanChange,
  scheduleParameters,
} from "./subscription-changes.ts";
const month = (amount: number) => ({
  unit_amount: amount,
  recurring: { interval: "month" },
});
Deno.test("lower tiers, lower same-interval prices and annual-to-monthly changes defer; upgrades do not", () => {
  assert.equal(deferredPlanChange(month(1999), month(999), 3, 1), true);
  assert.equal(deferredPlanChange(month(1499), month(1599), 2, 1), true);
  assert.equal(
    deferredPlanChange(
      { unit_amount: 19999, recurring: { interval: "year" } },
      month(1999),
      3,
      3,
    ),
    true,
  );
  assert.equal(
    deferredPlanChange(
      month(1499),
      { unit_amount: 14999, recurring: { interval: "year" } },
      2,
      2,
    ),
    false,
  );
  assert.equal(deferredPlanChange(month(999), month(1999), 1, 3), false);
});
Deno.test("cross-product schedule keeps the paid price and discount expiry until renewal with no proration", () => {
  const now = Math.floor(Date.now() / 1000), end = now + 3600;
  const sub = {
    discounts: ["di_existing"],
    items: {
      data: [{
        price: { id: "price_high" },
        quantity: 1,
        current_period_start: now - 100,
        current_period_end: end,
      }],
    },
  };
  const schedule = {
    current_phase: { start_date: now - 100 },
    phases: [{
      start_date: now - 100,
      discounts: [{ coupon: "coupon_existing", discount: null }],
      automatic_tax: { enabled: true },
      default_payment_method: "pm_existing",
    }],
  };
  const params = scheduleParameters(sub, schedule, {
    id: "price_other_product",
    recurring: { interval: "month" },
  });
  assert.equal(params["phases[0][items][0][price]"], "price_high");
  assert.equal(params["phases[0][end_date]"], String(end));
  assert.equal(params["phases[1][start_date]"], String(end));
  assert.equal(params["phases[1][items][0][price]"], "price_other_product");
  assert.equal(params.proration_behavior, "none");
  assert.equal(params.end_behavior, "release");
  assert.equal(params["phases[1][discounts][0][discount]"], "di_existing");
  assert.equal(params["phases[0][default_payment_method]"], "pm_existing");
  assert.equal(params["phases[1][automatic_tax][enabled]"], "true");
  assert.throws(() =>
    scheduleParameters({ ...sub, items: { data: [] } }, schedule, { id: "x" })
  );
});
