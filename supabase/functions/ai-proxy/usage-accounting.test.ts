import { strict as assert } from "node:assert";
import { UsageAccounting } from "./usage-accounting.ts";
Deno.test("ambiguous completion retries the same request and payload", async () => {
  const keys: unknown[] = [];
  const accounting = new UsageAccounting({ rpc: (_: string, args: Record<string, unknown>) => {
    keys.push(args); return Promise.resolve(keys.length === 1 ? { error: { message: "lost ack" }, data: null } : { error: null, data: { pending: false } });
  } }, "user", "openrouter_stream", "model");
  await accounting.complete({ outcome: "settled", model: "model", credits: 4, tokensIn: 100, tokensOut: 8, durationSeconds: 2 });
  assert.equal(keys.length, 2); assert.deepEqual(keys[0], keys[1]);
});
Deno.test("dispatch requires a durable checkpoint before paid provider work", async () => {
  for (const data of [false, null]) {
    const accounting = new UsageAccounting({ rpc: () => Promise.resolve({ data, error: null }) }, "user", "route", "model");
    await assert.rejects(() => accounting.dispatch(), /checkpoint unavailable/);
  }
});
