import { strict as assert } from "node:assert";
import { stripeApiError, stripeCallError, stripeClient } from "./stripe-client.ts";

Deno.env.set("STRIPE_SECRET_KEY", "sk_test_only");
Deno.env.delete("STRIPE_API_VERSION");

function respondingWith(status: number, body: unknown) {
  const calls: { url: string; init: RequestInit }[] = [];
  const original = globalThis.fetch;
  globalThis.fetch = ((url: string, init: RequestInit) => {
    calls.push({ url, init });
    return Promise.resolve(new Response(JSON.stringify(body), { status }));
  }) as typeof fetch;
  return { calls, restore: () => { globalThis.fetch = original; } };
}

const header = (init: RequestInit, name: string) => new Headers(init.headers).get(name);

Deno.test("a read carries the key and API version and no body", async () => {
  const stub = respondingWith(200, { id: "cus_1" });
  try {
    assert.deepEqual(await stripeClient({ deadlineMs: 50 }).get("/customers/cus_1"), { id: "cus_1" });
    const { url, init } = stub.calls[0];
    assert.equal(url, "https://api.stripe.com/v1/customers/cus_1");
    assert.equal(init.method, "GET");
    assert.equal(header(init, "Authorization"), "Bearer sk_test_only");
    assert.equal(header(init, "Stripe-Version"), "2026-02-25.clover");
    assert.equal(header(init, "Content-Type"), null);
    assert.equal(init.body, undefined);
  } finally { stub.restore(); }
});

Deno.test("a write is form encoded and idempotent when given a key", async () => {
  const stub = respondingWith(200, {});
  try {
    await stripeClient({ deadlineMs: 50 }).post("/refunds", { amount: "5", "metadata[a]": "b c" }, "key-1");
    const { init } = stub.calls[0];
    assert.equal(init.method, "POST");
    assert.equal(init.body, "amount=5&metadata%5Ba%5D=b+c");
    assert.equal(header(init, "Content-Type"), "application/x-www-form-urlencoded");
    assert.equal(header(init, "Idempotency-Key"), "key-1");
  } finally { stub.restore(); }
});

Deno.test("a post with no params sends no body", async () => {
  const stub = respondingWith(200, {});
  try {
    await stripeClient({ deadlineMs: 50 }).post("/payment_intents/pi_1/cancel");
    assert.equal(stub.calls[0].init.body, undefined);
    assert.equal(header(stub.calls[0].init, "Content-Type"), null);
  } finally { stub.restore(); }
});

Deno.test("call reads without params and writes with them", async () => {
  const stub = respondingWith(200, {});
  try {
    const { call } = stripeClient({ deadlineMs: 50 });
    await call("/prices/p");
    await call("/prices", {});
    assert.deepEqual(stub.calls.map((c) => c.init.method), ["GET", "POST"]);
  } finally { stub.restore(); }
});

Deno.test("a delete carries its idempotency key", async () => {
  const stub = respondingWith(200, {});
  try {
    await stripeClient({ deadlineMs: 50 }).delete("/subscriptions/sub_1", "key-2");
    assert.equal(stub.calls[0].init.method, "DELETE");
    assert.equal(header(stub.calls[0].init, "Idempotency-Key"), "key-2");
  } finally { stub.restore(); }
});

Deno.test("a refusal throws the caller's error and the raw request does not", async () => {
  const stub = respondingWith(402, { error: { message: "Card declined", code: "card_declined" } });
  try {
    const client = stripeClient({
      deadlineMs: 50,
      failure: ({ method, status, data }) => new Error(`${method} ${status} ${data.error.code}`),
    });
    await assert.rejects(() => client.post("/x", {}), /POST 402 card_declined/);
    const raw = await client.request("POST", "/x", {});
    assert.deepEqual([raw.ok, raw.status], [false, 402]);
  } finally { stub.restore(); }
});

Deno.test("the stock errors read as they always have", () => {
  const failure = { method: "GET", path: "/x", status: 500, data: { error: { message: "Down" } } };
  assert.equal(stripeApiError(failure).message, "Stripe API error (500): Down");
  assert.equal(stripeCallError(failure).message, "Stripe GET /x error (500): Down");
  assert.equal(stripeApiError({ ...failure, data: { a: 1 } }).message, 'Stripe API error (500): {"a":1}');
});
