import { test } from "node:test";
import assert from "node:assert/strict";
import { authState } from "./support/auth-stubs";
import { getPlanCatalogue } from "../lib/plan-catalogue";
import { ALL_PLAN_COPY } from "../lib/plans";

// The landing page, /pricing and every SEO page read this. It used to throw
// "pricing_catalogue_unavailable", which turned a database blip into a 500 on
// the public front door.

test("a database error serves the offline catalogue instead of failing the page", async () => {
  authState.catalogue = { data: null, error: { code: "PGRST000", message: "connection refused" } };
  const originalError = console.error;
  const logged: unknown[][] = [];
  console.error = (...args: unknown[]) => { logged.push(args); };
  try {
    const plans = await getPlanCatalogue();
    assert.deepEqual(plans.map((plan) => plan.id), ALL_PLAN_COPY.map((copy) => copy.id));
    const free = plans.find((plan) => plan.id === "free");
    assert.equal(free?.price_usd_cents, 0);
    assert.ok(plans.filter((plan) => plan.price_usd_cents > 0).length >= 3, "paid plans keep their fallback price");
    assert.ok(plans.every((plan) => plan.credit_limit > 0));
    // The real cause is logged, not discarded.
    assert.match(JSON.stringify(logged), /PGRST000/);
  } finally { console.error = originalError; }
});

test("an empty active-plan table is treated as unusable too", async () => {
  authState.catalogue = { data: [], error: null };
  const originalError = console.error;
  console.error = () => {};
  try {
    assert.equal((await getPlanCatalogue()).length, ALL_PLAN_COPY.length);
  } finally { console.error = originalError; }
});

test("a healthy table is served as stored", async () => {
  const rows = [{ id: "pro", name: "Pro", price_usd_cents: 2999, credit_limit: 3000, usage_limit_minutes: 0, vision_tier: "advanced", max_profiles: 10, sort_order: 1 }];
  authState.catalogue = { data: rows, error: null };
  assert.deepEqual(await getPlanCatalogue(), rows);
});
