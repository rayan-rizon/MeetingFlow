import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { readProviderBalances } from "./balances.ts";

function stub(routes: Record<string, { status: number; body?: unknown }>): typeof fetch {
  return ((input: string | URL | Request) => {
    const url = typeof input === "string" ? input : input.toString();
    const key = Object.keys(routes).find((candidate) => url.includes(candidate));
    const route = key ? routes[key] : { status: 404 };
    return Promise.resolve(
      new Response(route.body === undefined ? "" : JSON.stringify(route.body), {
        status: route.status,
      }),
    );
  }) as typeof fetch;
}

const KEYS = { openRouterKey: "or", deepgramKey: "dg" };
const DG_PROJECT = { projects: [{ project_id: "p1" }] };

function by(accounts: Awaited<ReturnType<typeof readProviderBalances>>, provider: string) {
  return accounts.find((a) => a.provider.startsWith(provider))!;
}

Deno.test("a funded OpenRouter account reports what is left, not what was spent", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 8.25 } } },
      "/balances": { status: 200, body: { balances: [{ amount: 42 }] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  const or = by(accounts, "OpenRouter");
  assertEquals(or.state, "ok");
  assertEquals(or.remaining, 41.75);
});

Deno.test("a nearly-spent account warns before it is empty", async () => {
  // The whole point of reading a balance rather than waiting for failures.
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 46 } } },
      "/balances": { status: 200, body: { balances: [{ amount: 42 }] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "low");
});

Deno.test("an empty Deepgram balance is reported as empty", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 1 } } },
      "/balances": { status: 200, body: { balances: [{ amount: 0 }] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  assertEquals(by(accounts, "Deepgram").state, "empty");
});

Deno.test("an unmetered Deepgram project is unavailable, never a false zero", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 1 } } },
      "/balances": { status: 200, body: { balances: [] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  const dg = by(accounts, "Deepgram");
  assertEquals(dg.state, "unavailable");
  assertEquals(dg.remaining, null);
});

Deno.test("an unreachable provider is an error, not an empty account", async () => {
  // These must stay distinct: one sends an operator to a billing page, the
  // other to a status page, and confusing them wastes an outage.
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 503 },
      "/projects": { status: 500 },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "error");
  assertEquals(by(accounts, "Deepgram").state, "error");
});

Deno.test("a rejected key is surfaced as blocking, not as a read failure", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({ "openrouter.ai": { status: 401 }, "/projects": { status: 401 } }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "empty");
  assertEquals(by(accounts, "Deepgram").state, "empty");
});

Deno.test("a provider with no key configured is an error, not silently absent", async () => {
  const accounts = await readProviderBalances(
    { openRouterKey: "", deepgramKey: "" },
    { fetchImpl: stub({}) },
  );
  assertEquals(accounts.length, 3);
  for (const account of accounts) assertEquals(account.state, "error");
});

Deno.test("one slow provider does not hide the others", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 1 } } },
      "/projects": { status: 500 },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "ok");
  assertEquals(by(accounts, "Deepgram").state, "error");
});

Deno.test("Soniox reports month-to-date spend, never a made-up balance", async () => {
  const accounts = await readProviderBalances({ ...KEYS, sonioxKey: "sx" }, {
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 1 } } },
      "/projects": { status: 500 },
      "api.soniox.com/v1/usage/summary": { status: 200, body: { total: { total_cost_usd: "1.2345" } } },
    }),
  });
  const sx = by(accounts, "Soniox");
  assertEquals(sx.state, "unavailable");
  assertEquals(sx.remaining, null);
  assertEquals(sx.detail.startsWith("$1.23 spent this month."), true);
});

Deno.test("a Soniox refusal for credit turns the card empty", async () => {
  const accounts = await readProviderBalances({ ...KEYS, sonioxKey: "sx" }, {
    sonioxOutOfCreditAt: "2026-09-27T11:00:00Z",
    fetchImpl: stub({
      "openrouter.ai": { status: 200, body: { data: { total_credits: 50, total_usage: 1 } } },
      "/projects": { status: 500 },
      "api.soniox.com/v1/usage/summary": { status: 200, body: { total: { total_cost_usd: "3" } } },
    }),
  });
  const sx = by(accounts, "Soniox");
  assertEquals(sx.state, "empty");
  assertEquals(sx.detail.includes("exhausted balance"), true);
});

Deno.test("a rejected Soniox key is blocking", async () => {
  const accounts = await readProviderBalances({ ...KEYS, sonioxKey: "sx" }, {
    fetchImpl: stub({ "api.soniox.com": { status: 401 } }),
  });
  assertEquals(by(accounts, "Soniox").state, "empty");
});
