import { strict as assert } from "node:assert";
import { reconcileTopUp, type TopUpAttempt } from "./credit-pack-purchases.ts";

const user = "11111111-1111-4111-8111-111111111111";
const request = "22222222-2222-4222-8222-222222222222";
function attempt(ageHours = 25): TopUpAttempt {
  return { user_id: user, request_id: request, pack_id: "boost", customer_id: "cus_test", amount_cents: 499,
    payment_intent_id: null, created_at: new Date(Date.now() - ageHours * 3600000).toISOString() };
}
function fixture() {
  const writes: Array<{ name: string; args: any }> = [];
  const db = {
    rpc: (name: string, args: any) => { writes.push({ name, args }); return Promise.resolve({ data: true, error: null }); },
    from: () => {
      const q: any = {};
      q.update = q.eq = q.is = q.select = () => q;
      q.single = () => Promise.resolve({ data: { user_id: user, pack_id: "boost", credits_granted: 660 }, error: null });
      q.then = (yes: any, no: any) => Promise.resolve({ error: null }).then(yes, no);
      return q;
    },
  };
  return { db, writes };
}
function paid() {
  return { id: "pi_test", customer: "cus_test", amount: 499, amount_received: 499, currency: "usd", status: "succeeded",
    metadata: { app: "meeting-flow", source: "quick_top_up", request_id: request, supabase_user_id: user, pack_id: "boost", order_id: request } };
}

Deno.test("recovery exhausts pagination before resolving an absent old payment", async () => {
  const { db, writes } = fixture(); const paths: string[] = [];
  const result = await reconcileTopUp(db, async (path) => {
    paths.push(path);
    return paths.length === 1 ? { data: [{ id: "pi_foreign", metadata: {} }], has_more: true } : { data: [], has_more: false };
  }, async () => { throw new Error("Must not create or cancel an absent payment"); }, attempt());
  assert.equal(result.status, "declined");
  assert.ok(paths[1].includes("starting_after=pi_foreign"));
  assert.equal(writes[0].args.p_state, "canceled");
});
Deno.test("recent, incomplete and unavailable payment lookup keep the attempt occupied", async () => {
  for (const age of [1, 25]) {
    const { db, writes } = fixture();
    const result = await reconcileTopUp(db, async () => age === 1 ? { data: [], has_more: false } : { data: [{ id: "pi_other" }], has_more: true }, async () => null, attempt(age));
    assert.equal(result.status, "processing"); assert.equal(writes.length, 0);
  }
  const { db, writes } = fixture();
  await assert.rejects(reconcileTopUp(db, async () => { throw new Error("Stripe unavailable"); }, async () => null, attempt()));
  assert.equal(writes.length, 0);
});
Deno.test("recovery grants a found payment exactly through the frozen order contract", async () => {
  const { db, writes } = fixture();
  const result = await reconcileTopUp(db, async () => ({ data: [paid()], has_more: false }), async () => { throw new Error("Do not cancel paid payments"); }, attempt());
  assert.deepEqual(result, { status: "succeeded", credits: 660 });
  assert.equal(writes.find((x) => x.name === "fulfill_credit_pack_order")?.args.p_order_id, request);
});
Deno.test("known intents must match customer, owner, request and exact paid amount", async () => {
  for (const change of [{ customer: "cus_other" }, { amount_received: 498 }, { amount: 999 }, { currency: "eur" }, { metadata: { ...paid().metadata, supabase_user_id: "other" } }]) {
    const { db, writes } = fixture();
    await assert.rejects(reconcileTopUp(db, async () => ({ ...paid(), ...change }), async () => null, { ...attempt(), payment_intent_id: "pi_test" }));
    assert.equal(writes.length, 0);
  }
});
Deno.test("processing and unconfirmed cancellation never release a payable attempt", async () => {
  for (const status of ["processing", "requires_action"]) {
    const { db, writes } = fixture();
    const result = await reconcileTopUp(db, async () => ({ ...paid(), status }), async () => ({ status: "processing" }), { ...attempt(), payment_intent_id: "pi_test" });
    assert.equal(result.status, "processing"); assert.equal(writes.length, 0);
  }
});
