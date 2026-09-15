import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { __resetProbeCache, classifyDeepgramOutage } from "./provider-status.ts";

/**
 * Deepgram's failure modes reach us only as a dead socket, so these pin the
 * translation from its management API back to the health codes the admin
 * panel's "Act now" banner keys on. Without them the relay reports every cause
 * — dead key, empty balance, capacity — as one indistinguishable code.
 */

type Route = { status: number; body?: unknown };

function stubFetch(routes: Record<string, Route>): { fetchImpl: typeof fetch; calls: string[] } {
  const calls: string[] = [];
  const fetchImpl = ((input: string | URL | Request) => {
    const url = typeof input === "string" ? input : input.toString();
    calls.push(url);
    const key = Object.keys(routes).find((candidate) => url.includes(candidate));
    const route = key ? routes[key] : { status: 404 };
    return Promise.resolve(
      new Response(route.body === undefined ? "" : JSON.stringify(route.body), {
        status: route.status,
      }),
    );
  }) as typeof fetch;
  return { fetchImpl, calls };
}

const PROJECTS = { projects: [{ project_id: "p1" }] };
let clock = 0;
const now = () => clock;

function fresh() {
  __resetProbeCache();
  clock += 10 * 60_000;
}

Deno.test("a rejected key is an auth failure, not a dropped connection", async () => {
  fresh();
  const { fetchImpl } = stubFetch({ "/projects": { status: 401 } });
  assertEquals(
    await classifyDeepgramOutage("key", { now, fetchImpl }),
    "PROVIDER_AUTH_FAILED",
  );
});

Deno.test("a spent balance is reported as out of credit", async () => {
  fresh();
  // The exact production shape this exists for: the key authenticates fine, so
  // nothing before the balance check can tell that the account cannot pay.
  const { fetchImpl } = stubFetch({
    "/balances": { status: 200, body: { balances: [{ amount: 0 }] } },
    "/projects": { status: 200, body: PROJECTS },
  });
  assertEquals(
    await classifyDeepgramOutage("key", { now, fetchImpl }),
    "PROVIDER_OUT_OF_CREDIT",
  );
});

Deno.test("a funded account keeps the unclassified code", async () => {
  fresh();
  const { fetchImpl } = stubFetch({
    "/balances": { status: 200, body: { balances: [{ amount: 12.5 }] } },
    "/projects": { status: 200, body: PROJECTS },
  });
  assertEquals(
    await classifyDeepgramOutage("key", { now, fetchImpl }),
    "UPSTREAM_CLOSED_BEFORE_READY",
  );
});

Deno.test("a project with no balance records raises nothing", async () => {
  fresh();
  // Enterprise/contract projects are not metered by balance. Silence beats a
  // false "top it up now" that sends an operator to a billing page.
  const { fetchImpl } = stubFetch({
    "/balances": { status: 200, body: { balances: [] } },
    "/projects": { status: 200, body: PROJECTS },
  });
  assertEquals(
    await classifyDeepgramOutage("key", { now, fetchImpl }),
    "UPSTREAM_CLOSED_BEFORE_READY",
  );
});

Deno.test("an unreachable management API never invents an incident", async () => {
  fresh();
  const fetchImpl = (() => Promise.reject(new Error("network down"))) as typeof fetch;
  assertEquals(
    await classifyDeepgramOutage("key", { now, fetchImpl }),
    "UPSTREAM_CLOSED_BEFORE_READY",
  );
});

Deno.test("an outage is probed once, not once per dead socket", async () => {
  fresh();
  const { fetchImpl, calls } = stubFetch({
    "/balances": { status: 200, body: { balances: [{ amount: 0 }] } },
    "/projects": { status: 200, body: PROJECTS },
  });
  for (let i = 0; i < 5; i++) {
    assertEquals(
      await classifyDeepgramOutage("key", { now, fetchImpl }),
      "PROVIDER_OUT_OF_CREDIT",
    );
  }
  // One provider failure closes every live socket at once; the verdict is the
  // same for all of them and must not cost two API calls each.
  assertEquals(calls.length, 2);
});

Deno.test("a missing key is an auth failure without any network call", async () => {
  fresh();
  const { fetchImpl, calls } = stubFetch({});
  assertEquals(
    await classifyDeepgramOutage("", { now, fetchImpl }),
    "PROVIDER_AUTH_FAILED",
  );
  assertEquals(calls.length, 0);
});
