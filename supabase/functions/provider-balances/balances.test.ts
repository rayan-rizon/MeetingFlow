import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { readProviderBalances } from "./balances.ts";

function stub(
  routes: Record<string, { status: number; body?: unknown }>,
): typeof fetch {
  return ((input: string | URL | Request) => {
    const url = typeof input === "string" ? input : input.toString();
    const key = Object.keys(routes).find((candidate) =>
      url.includes(candidate)
    );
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

function by(
  accounts: Awaited<ReturnType<typeof readProviderBalances>>,
  provider: string,
) {
  return accounts.find((a) => a.provider.startsWith(provider))!;
}

Deno.test("a funded OpenRouter account reports what is left, not what was spent", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 8.25 } },
      },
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
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 46 } },
      },
      "/balances": { status: 200, body: { balances: [{ amount: 42 }] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "low");
});

Deno.test("an empty Deepgram balance is reported as empty", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 1 } },
      },
      "/balances": { status: 200, body: { balances: [{ amount: 0 }] } },
      "/projects": { status: 200, body: DG_PROJECT },
    }),
  });
  assertEquals(by(accounts, "Deepgram").state, "empty");
});

Deno.test("an unmetered Deepgram project is unavailable, never a false zero", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 1 } },
      },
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
    fetchImpl: stub({
      "openrouter.ai": { status: 401 },
      "/projects": { status: 401 },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "empty");
  assertEquals(by(accounts, "Deepgram").state, "empty");
});

Deno.test("a provider with no key configured is an error, not silently absent", async () => {
  const accounts = await readProviderBalances(
    { openRouterKey: "", deepgramKey: "" },
    { fetchImpl: stub({}) },
  );
  assertEquals(accounts.length, 4);
  assertEquals(by(accounts, "AssemblyAI").state, "setup_required");
  assertEquals(by(accounts, "OpenRouter").state, "error");
  assertEquals(by(accounts, "Deepgram").state, "error");
  assertEquals(by(accounts, "Soniox").state, "setup_required");
});

Deno.test("one slow provider does not hide the others", async () => {
  const accounts = await readProviderBalances(KEYS, {
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 1 } },
      },
      "/projects": { status: 500 },
    }),
  });
  assertEquals(by(accounts, "OpenRouter").state, "ok");
  assertEquals(by(accounts, "Deepgram").state, "error");
});

Deno.test("Soniox without an organization key reports setup required and keeps usage", async () => {
  const accounts = await readProviderBalances({ ...KEYS, sonioxKey: "sx" }, {
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 1 } },
      },
      "/projects": { status: 500 },
      "api.soniox.com/v1/usage/summary": {
        status: 200,
        body: { total: { total_cost_usd: "1.2345" } },
      },
    }),
  });
  const sx = by(accounts, "Soniox");
  assertEquals(sx.state, "setup_required");
  assertEquals(sx.remaining, null);
  assertEquals(sx.detail.startsWith("$1.23 spent this month."), true);
});

Deno.test("a Soniox refusal for credit turns the card empty", async () => {
  const accounts = await readProviderBalances({ ...KEYS, sonioxKey: "sx" }, {
    sonioxOutOfCreditAt: "2026-09-27T11:00:00Z",
    fetchImpl: stub({
      "openrouter.ai": {
        status: 200,
        body: { data: { total_credits: 50, total_usage: 1 } },
      },
      "/projects": { status: 500 },
      "api.soniox.com/v1/usage/summary": {
        status: 200,
        body: { total: { total_cost_usd: "3" } },
      },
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

const SONIOX_BALANCE = {
  available_balance_usd: "25.50",
  free_balance_usd: "0",
  used_balance_usd: "1",
  invoice_billing_enabled: false,
  balance_exhausted: false,
  autopay_enabled: true,
  has_payment_method: true,
  has_payment_error: false,
};
async function sonioxBalance(
  patch: Record<string, unknown> = {},
  status = 200,
  incident: string | null = null,
) {
  return by(
    await readProviderBalances({
      ...KEYS,
      sonioxKey: "project-key",
      sonioxOrgKey: "organization-key",
    }, {
      sonioxOutOfCreditAt: incident,
      fetchImpl: stub({
        "api.soniox.com/v1/organization/balance": {
          status,
          body: { ...SONIOX_BALANCE, ...patch },
        },
        "api.soniox.com/v1/usage/summary": {
          status: 200,
          body: { total: { total_cost_usd: "1.23" } },
        },
      }),
    }),
    "Soniox",
  );
}
Deno.test("Soniox reads actual prepaid funds, warns below five dollars, and clears after top-up", async () => {
  for (
    const [value, state] of [
      ["25.50", "ok"],
      ["9.11", "ok"],
      ["5.00", "ok"],
      ["4.99", "low"],
      ["0", "empty"],
      ["-1", "empty"],
    ]
  ) {
    const sx = await sonioxBalance({ available_balance_usd: value });
    assertEquals(sx.remaining, Number(value));
    assertEquals(sx.state, state);
  }
  const funded = await sonioxBalance({}, 200, "2026-10-16T10:00:00Z");
  assertEquals(funded.state, "ok");
  assertEquals(funded.remaining, 25.5);
  assertEquals(funded.detail.includes("recent stream"), true);
});
Deno.test("Soniox preserves explicit exhaustion and payment failures without confusing invoice billing with empty funds", async () => {
  assertEquals(
    (await sonioxBalance({ balance_exhausted: true })).state,
    "empty",
  );
  const invoiced = await sonioxBalance({
    invoice_billing_enabled: true,
    available_balance_usd: "0",
  });
  assertEquals(invoiced.state, "ok");
  assertEquals(invoiced.remaining, null);
  assertEquals(invoiced.detail.includes("Invoice billing enabled"), true);
  const failed = await sonioxBalance({ has_payment_error: true });
  assertEquals(failed.state, "low");
  assertEquals(failed.detail.includes("last payment failed"), true);
  assertEquals(
    (await sonioxBalance({ autopay_enabled: false })).detail.includes(
      "Autopay off",
    ),
    true,
  );
});
Deno.test("Soniox rejects malformed balances instead of inventing zero or a healthy state", async () => {
  for (const value of [null, "", " ", "NaN", {}, true]) {
    const sx = await sonioxBalance({ available_balance_usd: value });
    assertEquals(sx.state, "error");
    assertEquals(sx.remaining, null);
  }
  assertEquals(
    (await sonioxBalance({ invoice_billing_enabled: null })).state,
    "error",
  );
});
Deno.test("organization permission errors require setup and transport errors do not invent exhausted funds", async () => {
  for (const status of [401, 403]) {
    const sx = await sonioxBalance({}, status);
    assertEquals(sx.state, "setup_required");
    assertEquals(sx.remaining, null);
    assertEquals(sx.detail.includes("Balance permission"), true);
  }
  for (const status of [429, 500, 503]) {
    assertEquals((await sonioxBalance({}, status)).state, "error");
  }
  assertEquals(
    (await sonioxBalance({}, 503, "2026-10-16T10:00:00Z")).state,
    "empty",
  );
});
Deno.test("organization and transcription credentials are isolated; usage failure does not hide valid funds", async () => {
  const calls: string[] = [];
  const fetchImpl: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push(url);
    if (url.includes("/organization/balance")) {
      assertEquals(
        new Headers(init?.headers).get("Authorization"),
        "Bearer organization-key",
      );
      return Response.json(SONIOX_BALANCE);
    }
    if (url.includes("soniox.com")) {
      assertEquals(
        new Headers(init?.headers).get("Authorization"),
        "Bearer project-key",
      );
      return new Response("", { status: 503 });
    }
    return new Response("", { status: 500 });
  };
  const sx = by(
    await readProviderBalances({
      ...KEYS,
      sonioxKey: "project-key",
      sonioxOrgKey: "organization-key",
    }, { fetchImpl }),
    "Soniox",
  );
  assertEquals(sx.remaining, 25.5);
  assertEquals(sx.state, "ok");
  assertEquals(
    calls.filter((url) => url.includes("/organization/balance")).length,
    1,
  );
});

Deno.test("AssemblyAI has no balance: an accepted key is unavailable, never a false zero", async () => {
  const accounts = await readProviderBalances({ ...KEYS, assemblyAIKey: "aa" }, {
    fetchImpl: stub({ "streaming.assemblyai.com": { status: 200, body: { token: "t" } } }),
  });
  const account = by(accounts, "AssemblyAI");
  assertEquals(account.state, "unavailable");
  assertEquals(account.remaining, null);
});

Deno.test("a rejected AssemblyAI key is blocking", async () => {
  const accounts = await readProviderBalances({ ...KEYS, assemblyAIKey: "aa" }, {
    fetchImpl: stub({ "streaming.assemblyai.com": { status: 401 } }),
  });
  assertEquals(by(accounts, "AssemblyAI").state, "empty");
});

Deno.test("an AssemblyAI refusal for credit turns the card empty even when the key works", async () => {
  const accounts = await readProviderBalances({ ...KEYS, assemblyAIKey: "aa" }, {
    fetchImpl: stub({ "streaming.assemblyai.com": { status: 200, body: { token: "t" } } }),
    assemblyAIIncident: { code: "PROVIDER_OUT_OF_CREDIT", at: "2026-11-01T10:00:00Z" },
  });
  assertEquals(by(accounts, "AssemblyAI").state, "empty");
});

Deno.test("AssemblyAI rate limiting is explained but is not an outage", async () => {
  const accounts = await readProviderBalances({ ...KEYS, assemblyAIKey: "aa" }, {
    fetchImpl: stub({ "streaming.assemblyai.com": { status: 200, body: { token: "t" } } }),
    assemblyAIIncident: { code: "PROVIDER_RATE_LIMITED", at: "2026-11-01T10:00:00Z" },
  });
  const account = by(accounts, "AssemblyAI");
  assertEquals(account.state, "unavailable");
  assertEquals(account.detail.includes("new-sessions-per-minute"), true);
});
