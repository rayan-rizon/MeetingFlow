// Reading a remaining balance out of three providers that each model it
// differently — and being honest about the one that does not expose it at all.

export type BalanceState =
  | "ok" // funded
  | "low" // funded, but close enough to plan a top-up
  | "empty" // nothing left; this provider is down or about to be
  | "unavailable" // the provider does not publish a balance
  | "error"; // we could not reach it, which is not the same as empty

export type ProviderAccount = {
  provider: string;
  /** What this account pays for, in the product's own terms. */
  covers: string;
  state: BalanceState;
  /** Remaining balance in `currency`, or null when not published. */
  remaining: number | null;
  currency: string | null;
  /** One line an operator can act on. */
  detail: string;
};

type Deps = { fetchImpl?: typeof fetch };

/**
 * Below this, a top-up is a planned task rather than an emergency. Deliberately
 * generous: the failure mode of warning early is a glance at a billing page,
 * and the failure mode of warning late is every user's meeting breaking at once.
 */
const LOW_BALANCE_USD = 10;

function classify(remaining: number): BalanceState {
  if (remaining <= 0) return "empty";
  return remaining < LOW_BALANCE_USD ? "low" : "ok";
}

async function openRouter(key: string, fetchImpl: typeof fetch): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "OpenRouter",
    covers: "AI answers and batch transcription",
    state: "error",
    remaining: null,
    currency: "USD",
    detail: "Could not read the balance.",
  };
  if (!key) return { ...base, detail: "No API key is configured for this provider." };

  try {
    const res = await fetchImpl("https://openrouter.ai/api/v1/credits", {
      headers: { Authorization: `Bearer ${key}` },
    });
    if (res.status === 401 || res.status === 403) {
      return { ...base, state: "empty", detail: "OpenRouter rejected our API key. Replace it." };
    }
    if (!res.ok) return { ...base, detail: `OpenRouter returned HTTP ${res.status}.` };

    const body = await res.json();
    const granted = Number(body?.data?.total_credits);
    const used = Number(body?.data?.total_usage);
    if (!Number.isFinite(granted) || !Number.isFinite(used)) {
      return { ...base, detail: "OpenRouter returned an unrecognised balance shape." };
    }
    const remaining = granted - used;
    return {
      ...base,
      state: classify(remaining),
      remaining,
      detail: remaining <= 0
        ? "Out of credit. Answers and batch transcription are failing until this is topped up."
        : `$${used.toFixed(2)} of $${granted.toFixed(2)} used.`,
    };
  } catch {
    return base;
  }
}

async function deepgram(key: string, fetchImpl: typeof fetch): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "Deepgram",
    covers: "Live streaming transcription (Flux and Nova-3)",
    state: "error",
    remaining: null,
    currency: "USD",
    detail: "Could not read the balance.",
  };
  if (!key) return { ...base, detail: "No API key is configured for this provider." };

  try {
    const headers = { Authorization: `Token ${key}` };
    const projects = await fetchImpl("https://api.deepgram.com/v1/projects", { headers });
    if (projects.status === 401 || projects.status === 403) {
      return { ...base, state: "empty", detail: "Deepgram rejected our API key. Replace it." };
    }
    if (!projects.ok) return { ...base, detail: `Deepgram returned HTTP ${projects.status}.` };

    const projectId = (await projects.json())?.projects?.[0]?.project_id;
    if (typeof projectId !== "string" || !projectId) {
      return { ...base, detail: "The Deepgram key has no project attached." };
    }

    const res = await fetchImpl(`https://api.deepgram.com/v1/projects/${projectId}/balances`, {
      headers,
    });
    if (!res.ok) return { ...base, detail: `Deepgram returned HTTP ${res.status}.` };

    const entries = (await res.json())?.balances;
    // Contract and enterprise projects are not metered by balance. Reporting a
    // confident $0 for one of those would send an operator to top up an account
    // that does not take top-ups.
    if (!Array.isArray(entries) || entries.length === 0) {
      return {
        ...base,
        state: "unavailable",
        detail: "This project is not metered by balance (contract or enterprise plan).",
      };
    }

    const remaining = entries.reduce((sum: number, entry: { amount?: unknown }) => {
      const amount = Number(entry?.amount);
      return sum + (Number.isFinite(amount) ? amount : 0);
    }, 0);
    return {
      ...base,
      state: classify(remaining),
      remaining,
      detail: remaining <= 0
        ? "Out of credit. Live transcription will fail to connect until this is topped up."
        : "Pay-as-you-go balance remaining.",
    };
  } catch {
    return base;
  }
}

/**
 * Google publishes no balance or quota endpoint for an AI Studio / Gemini API
 * key, so there is nothing to read. Saying so plainly matters more than it
 * looks: this is the provider that took a 100% outage in production, and an
 * operator who assumes a missing row means "fine" will look straight past the
 * one account that cannot warn them in advance.
 */
function gemini(key: string): ProviderAccount {
  return {
    provider: "Google (Gemini)",
    covers: "AI answers on the Gemini models",
    state: key ? "unavailable" : "error",
    remaining: null,
    currency: null,
    detail: key
      ? "Google publishes no balance or quota endpoint for this key. A sustained rate limit in the incidents list above is the only warning you get — check the tier and quota in Google AI Studio."
      : "No API key is configured for this provider.",
  };
}

export function readProviderBalances(
  keys: { openRouterKey: string; deepgramKey: string; geminiKey: string },
  deps: Deps = {},
): Promise<ProviderAccount[]> {
  const fetchImpl = deps.fetchImpl ?? fetch;
  // One slow provider must not hide the other two.
  return Promise.all([
    openRouter(keys.openRouterKey, fetchImpl),
    deepgram(keys.deepgramKey, fetchImpl),
    Promise.resolve(gemini(keys.geminiKey)),
  ]);
}
