import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";
for (
  const key of [
    "SUPABASE_URL",
    "SUPABASE_SERVICE_ROLE_KEY",
    "STRIPE_SECRET_KEY",
  ]
) Deno.env.set(key, "test");
let handler: (req: Request) => Promise<Response>;
Deno.serve = ((fn: typeof handler) => {
  handler = fn;
}) as typeof Deno.serve;
await import("../../supabase/functions/change-subscription/index.ts");
const now = Math.floor(Date.now() / 1000), end = now + 3600;
let throttleWait = 0;
const rpcLog: { name: string; args: any }[] = [];
let sub: any,
  schedule: any,
  plans: any[],
  writes: any[],
  authenticated: boolean;
function reset() {
  authenticated = true;
  throttleWait = 0;
  rpcLog.length = 0;
  writes = [];
  schedule = null;
  sub = {
    id: "sub_own",
    customer: "cus_own",
    status: "active",
    cancel_at_period_end: false,
    items: {
      data: [{
        id: "si_own",
        quantity: 1,
        price: {
          id: "price_high",
          currency: "usd",
          unit_amount: 1999,
          recurring: { interval: "month" },
        },
        current_period_start: now - 100,
        current_period_end: end,
      }],
    },
  };
  plans = [
    { id: "unlimited", name: "Premium", credit_limit: 3, is_active: true },
    {
      id: "starter",
      name: "Starter",
      credit_limit: 1,
      is_active: true,
      stripe_price_id_usd: "price_low",
      price_usd_cents: 999,
    },
  ];
  setClient({
    auth: {
      getUser: async () => ({
        data: { user: authenticated ? { id: "own" } : null },
        error: null,
      }),
    },
    from(table: string) {
      return {
        select() {
          return this;
        },
        eq() {
          return this;
        },
        async single() {
          return {
            data: {
              stripe_customer_id: "cus_own",
              stripe_subscription_id: "sub_own",
            },
            error: null,
          };
        },
        async maybeSingle() {
          return { data: { plan_id: "unlimited" }, error: null };
        },
        then(resolve: any) {
          return Promise.resolve({ data: plans, error: null }).then(resolve);
        },
      };
    },
    rpc: async (name: string, args: any) => { rpcLog.push({ name, args }); return { data: name === "throttle_user_action" ? throttleWait : 0, error: null }; },
  });
  globalThis.fetch = async (input, init) => {
    const path = new URL(String(input)).pathname.replace("/v1", "");
    if (init?.method === "POST") {
      const params = Object.fromEntries(new URLSearchParams(String(init.body)));
      writes.push({
        path,
        params,
        key: new Headers(init.headers).get("Idempotency-Key"),
      });
      if (path === "/subscription_schedules") {
        schedule = {
          id: "sched_own",
          current_phase: { start_date: now - 100 },
          phases: [{ start_date: now - 100 }],
          metadata: {},
        };
        sub.schedule = schedule.id;
        return Response.json(schedule);
      }
      if (path === "/subscription_schedules/sched_own") {
        schedule.metadata.app = "meeting-flow-plan-change";
        schedule.phases.push({
          start_date: end,
          items: [{ price: "price_low" }],
        });
        return Response.json(schedule);
      }
      return Response.json({ id: "ok" });
    }
    if (path === "/subscriptions/sub_own") return Response.json(sub);
    if (path === "/prices/price_low") {
      return Response.json({
        id: "price_low",
        active: true,
        currency: "usd",
        unit_amount: 999,
        recurring: { interval: "month", interval_count: 1 },
      });
    }
    if (path === "/subscription_schedules/sched_own") {
      return Response.json(schedule);
    }
    throw new Error("Unexpected " + path);
  };
}
const call = (body: any) =>
  handler(
    new Request("https://test/change", {
      method: "POST",
      headers: { Authorization: "Bearer own" },
      body: JSON.stringify({
        plan_id: "starter",
        interval: "monthly",
        request_id: crypto.randomUUID(),
        ...body,
      }),
    }),
  );
const preview = async () => {
  const res = await call({ action: "preview" });
  assert.equal(res.status, 200);
  return res.json();
};
Deno.test("preview is read-only; confirmation schedules only after the reviewed provider state matches", async () => {
  reset();
  const p = await preview();
  assert.equal(p.can_schedule, true);
  assert.equal(writes.length, 0);
  let res = await call({ action: "schedule", version: "stale" });
  assert.equal(res.status, 409);
  assert.equal(writes.length, 0);
  res = await call({ action: "schedule", version: p.version });
  assert.equal(res.status, 200, await res.text());
  assert.equal(writes[1].params["phases[0][items][0][price]"], "price_high");
  assert.equal(writes[1].params["phases[1][items][0][price]"], "price_low");
  assert.equal(sub.items.data[0].price.id, "price_high");
  res = await call({ action: "schedule", version: p.version });
  assert.equal(res.status, 409);
  assert.equal(writes.length, 2);
});
Deno.test("previews are throttled before any Stripe call", async () => {
  reset();
  throttleWait = 2;
  const res = await call({ action: "preview" });
  assert.equal(res.status, 429);
  assert.equal(rpcLog.find((c) => c.name === "throttle_user_action")?.args.p_action, "change-subscription-preview");
  assert.equal(writes.length, 0);
});

Deno.test("pending downgrade can be undone or released before cancellation; foreign schedules are protected", async () => {
  for (const action of ["undo", "cancel"]) {
    reset();
    let p = await preview();
    await call({ action: "schedule", version: p.version });
    p = await preview();
    assert.equal(p.can_undo, true);
    assert.equal(p.can_schedule, false);
    const res = await call({ action, version: p.version });
    assert.equal(res.status, 200, await res.text());
    assert.equal(writes[2].path, "/subscription_schedules/sched_own/release");
    if (action === "cancel") {
      assert.equal(writes[3].params.cancel_at_period_end, "true");
    }
  }
  reset();
  schedule = { id: "sched_own", metadata: { app: "foreign" }, phases: [] };
  sub.schedule = schedule.id;
  const p = await preview();
  assert.equal(p.can_undo, false);
  assert.equal(
    (await call({ action: "cancel", version: p.version })).status,
    409,
  );
  assert.equal(writes.length, 0);
});
Deno.test("authentication, subscription ownership and expired state reject every mutation", async () => {
  reset();
  assert.equal((await call({action:"preview",expected_user_id:"another-user"})).status,403);
  reset();
  authenticated = false;
  assert.equal((await call({ action: "preview" })).status, 401);
  reset();
  sub.customer = "cus_foreign";
  assert.equal((await call({ action: "preview" })).status, 409);
  reset();
  sub.status = "canceled";
  assert.equal((await call({ action: "preview" })).status, 409);
  assert.equal(writes.length, 0);
});
