import { strict as assert } from "node:assert";
import { setClient } from "./supabase-stub.ts";
import { Webhook } from "npm:svix@1.76.1";
for (
  const k of [
    "SUPABASE_URL",
    "SUPABASE_SERVICE_ROLE_KEY",
    "RESEND_API_KEY",
    "LIFECYCLE_EMAIL_WORKER_SECRET",
  ]
) Deno.env.set(k, "test-only");
Deno.env.set(
  "RESEND_FROM_EMAIL",
  "Meeting Flow <notifications@meetingflowapp.com>",
);
const signingSecret = "whsec_" + btoa("01234567890123456789012345678901");
Deno.env.set("RESEND_WEBHOOK_SECRET", signingSecret);
type Handler = (r: Request) => Promise<Response>;
const handlers: Handler[] = [];
const serve = Deno.serve;
Deno.serve = ((h: Handler) => {
  handlers.push(h);
}) as typeof Deno.serve;
await import("../../supabase/functions/lifecycle-email-worker/index.ts");
await import("../../supabase/functions/resend-webhook/index.ts");
Deno.serve = serve;
const [worker, webhook] = handlers;
let updates: Record<string, unknown>[],
  rpcCalls: string[],
  fetches: number,
  suppressed: boolean,
  providerStatus: number;
const job = {
  id: "fixed-job-id",
  user_id: "test-user",
  kind: "credits_purchased",
  payload: { credits: 400, amount_cents: 499, currency: "USD" },
  lease_token: "lease",
  attempts: 1,
  send_payload: null,
};
function setup() {
  updates = [];
  rpcCalls = [];
  fetches = 0;
  suppressed = false;
  providerStatus = 200;
  setClient({
    auth: {
      admin: {
        getUserById: () =>
          Promise.resolve({
            data: {
              user: {
                email: "delivered@resend.dev",
                email_confirmed_at: "2026-01-01",
              },
            },
            error: null,
          }),
      },
    },
    rpc: (name: string) => {
      rpcCalls.push(name);
      return Promise.resolve({
        data: name === "claim_lifecycle_emails" ? [job] : null,
        error: null,
      });
    },
    from: (table: string) => {
      const q: Record<string, unknown> = {};
      let values: Record<string, unknown> | null = null;
      for (const n of ["select", "eq"]) q[n] = () => q;
      q.update = (v: Record<string, unknown>) => {
        values = v;
        updates.push(v);
        return q;
      };
      q.maybeSingle = () =>
        Promise.resolve({
          data: table === "lifecycle_email_suppressions" && suppressed
            ? { email: "delivered@resend.dev" }
            : null,
          error: null,
        });
      q.order = () => Promise.resolve({ data: [], error: null });
      q.insert = () => Promise.resolve({ error: null });
      q.then = (resolve: (value: unknown) => unknown) =>
        resolve({ data: values, error: null });
      return q;
    },
  });
  globalThis.fetch = ((_: unknown, init?: RequestInit) => {
    fetches++;
    assert.equal(
      new Headers(init?.headers).get("Idempotency-Key"),
      "meeting-flow/fixed-job-id",
    );
    const p = JSON.parse(String(init?.body));
    assert.equal(p.to[0], "delivered@resend.dev");
    assert.ok(p.text && p.html);
    return Promise.resolve(
      providerStatus === 200
        ? Response.json({ id: "provider-id" })
        : new Response("{}", { status: providerStatus }),
    );
  }) as typeof fetch;
}
function req(auth = true) {
  return new Request("https://test.invalid", {
    method: "POST",
    headers: auth ? { "x-worker-secret": "test-only" } : {},
    body: "{}",
  });
}
Deno.test("private worker rejects anonymous requests before database access", async () => {
  setup();
  assert.equal((await worker(req(false))).status, 401);
  assert.equal(rpcCalls.length, 0);
  assert.equal(fetches, 0);
});
Deno.test("worker persists immutable provider payload and distinguishes transient errors", async () => {
  for (const status of [200, 429, 422]) {
    setup();
    providerStatus = status;
    assert.equal((await worker(req())).status, 200);
    assert.equal(fetches, 1);
    assert.ok(updates.some((x) => x.send_payload));
    assert.equal(
      updates.find((x) => x.status)?.status,
      status === 200 ? "sent" : status === 429 ? "pending" : "failed",
    );
  }
  setup();
  suppressed = true;
  await worker(req());
  assert.equal(fetches, 0);
  assert.equal(updates.find((x) => x.status)?.status, "suppressed");
});
Deno.test("delivery webhook verifies raw signatures and retries database failures", async () => {
  setup();
  const payload = JSON.stringify({
    type: "email.delivered",
    created_at: new Date().toISOString(),
    data: { email_id: "provider-id" },
  });
  const date = new Date(),
    id = "msg_test",
    signature = new Webhook(signingSecret).sign(id, date, payload);
  const headers = {
    "svix-id": id,
    "svix-timestamp": String(Math.floor(date.getTime() / 1000)),
    "svix-signature": signature,
  };
  assert.equal(
    (await webhook(
      new Request("https://test.invalid", {
        method: "POST",
        headers,
        body: payload,
      }),
    )).status,
    200,
  );
  assert.ok(rpcCalls.includes("record_lifecycle_delivery"));
  const count = rpcCalls.length;
  assert.equal(
    (await webhook(
      new Request("https://test.invalid", {
        method: "POST",
        headers,
        body: payload + " ",
      }),
    )).status,
    400,
  );
  assert.equal(rpcCalls.length, count);
  setClient({
    rpc: () => Promise.resolve({ error: { message: "database down" } }),
  });
  assert.equal(
    (await webhook(
      new Request("https://test.invalid", {
        method: "POST",
        headers,
        body: payload,
      }),
    )).status,
    500,
  );
});
