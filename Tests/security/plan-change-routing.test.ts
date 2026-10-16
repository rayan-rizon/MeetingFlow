import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";
for (
  const key of [
    "SUPABASE_URL",
    "SUPABASE_SERVICE_ROLE_KEY",
    "STRIPE_SECRET_KEY",
  ]
) Deno.env.set(key, "test");
Deno.env.set("SITE_URL", "https://www.meetingflowapp.com");
let handler: (r: Request) => Promise<Response>;
Deno.serve = ((fn: typeof handler) => {
  handler = fn;
}) as typeof Deno.serve;
await import("../../supabase/functions/create-checkout/index.ts");
let currentOrder = 3,
  writes: Array<{ path: string; params: URLSearchParams }> = [];
function reset(order: number) {
  currentOrder = order;
  writes = [];
  setClient({
    auth: {
      getUser: async () => ({
        data: { user: { id: "user", email: "test@example.org" } },
        error: null,
      }),
    },
    from(table: string) {
      let id: any;
      return {
        select() {
          return this;
        },
        eq(key: string, value: any) {
          if (key === "id") id = value;
          return this;
        },
        limit() {
          return this;
        },
        async maybeSingle() {
          return { data: { plan_id: "current" }, error: null };
        },
        async single() {
          return {
            error: null,
            data: table === "profiles"
              ? { country: "US" }
              : table === "subscription_plans"
              ? (id === "current" ? { credit_limit: currentOrder } : {
                id: "pro",
                name: "Pro",
                credit_limit: 2,
                price_usd_cents: 1499,
                price_usd_annual_cents: 14999,
                stripe_price_id_usd: "price_target",
                stripe_price_id_usd_annual: "price_year",
              })
              : {
                stripe_customer_id: "cus_own",
                stripe_subscription_id: "sub_own",
                status: "active",
                plan_id: "current",
              },
          };
        },
        then(resolve: any) {
          return Promise.resolve({
            data: table === "subscription_plans"
              ? [{ stripe_price_id_usd: "price_target" }]
              : null,
            error: null,
          }).then(resolve);
        },
      };
    },
    rpc: async (name: string) => ({
      error: null,
      data: name === "claim_checkout_intent" ? [{ allowed: true }] : true,
    }),
  });
  globalThis.fetch = async (input, init) => {
    const path = new URL(String(input)).pathname.replace("/v1", "");
    if (init?.method === "POST") {
      const params = new URLSearchParams(String(init.body));
      writes.push({ path, params });
      return Response.json(
        path === "/billing_portal/configurations"
          ? { id: "bpc_selected" }
          : { id: "bps_confirm", url: "https://billing.stripe.com/confirm" },
      );
    }
    if (path === "/customers/cus_own") return Response.json({ id: "cus_own" });
    if (path === "/subscriptions/sub_own") {
      return Response.json({
        id: "sub_own",
        items: {
          data: [{
            id: "si_own",
            quantity: 1,
            price: {
              id: "price_current",
              currency: "usd",
              unit_amount: currentOrder === 3 ? 1999 : 999,
              recurring: { interval: "month" },
            },
          }],
        },
      });
    }
    if (path === "/prices/price_target") {
      return Response.json({
        id: "price_target",
        active: true,
        currency: "usd",
        unit_amount: 1499,
        product: "prod_pro",
        recurring: { interval: "month", interval_count: 1 },
      });
    }
    if (path === "/billing_portal/configurations") {
      return Response.json({ data: [] });
    }
    throw new Error("Unexpected " + path);
  };
}
const call = () =>
  handler(
    new Request("https://test/checkout", {
      method: "POST",
      headers: {
        Authorization: "Bearer user",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        plan_id: "pro",
        billing_interval: "monthly",
        request_id: crypto.randomUUID(),
      }),
    }),
  );
Deno.test("existing subscribers selecting a lower tier reach read-only confirmation without a new subscription", async () => {
  reset(3);
  const res = await call();
  assert.equal(res.status, 200, await res.clone().text());
  const payload = await res.json();
  assert.equal(new URL(payload.url).pathname, "/billing/change");
  assert.equal(new URL(payload.url).searchParams.get("plan"), "pro");
  assert.equal(writes.length, 0);
});
Deno.test("upgrade confirmation is bound to the exact selected Stripe item and target price", async () => {
  reset(1);
  const res = await call();
  assert.equal(res.status, 200, await res.clone().text());
  const session = writes.find((w) => w.path === "/billing_portal/sessions")!;
  assert.equal(
    session.params.get("flow_data[type]"),
    "subscription_update_confirm",
  );
  assert.equal(
    session.params.get(
      "flow_data[subscription_update_confirm][items][0][price]",
    ),
    "price_target",
  );
  assert.equal(
    session.params.get("flow_data[subscription_update_confirm][items][0][id]"),
    "si_own",
  );
  assert.equal(writes.some((w) => w.path === "/checkout/sessions"), false);
});
