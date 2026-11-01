import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";

// Provider balances use separate management credentials where required.

export type BalanceState =
  | "ok" // funded
  | "low" // funded, but close enough to plan a top-up
  | "empty" // nothing left; this provider is down or about to be
  | "unavailable" // the provider does not publish a balance
  | "setup_required" // balance monitoring needs an organization key/permission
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

async function openRouter(
  key: string,
  fetchImpl: typeof fetch,
): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "OpenRouter",
    covers:
      "AI answers (GPT-6 Luna, DeepSeek fallback), screen vision and batch transcription",
    state: "error",
    remaining: null,
    currency: "USD",
    detail: "Could not read the balance.",
  };
  if (!key) {
    return { ...base, detail: "No API key is configured for this provider." };
  }

  try {
    const res = await fetchImpl("https://openrouter.ai/api/v1/credits", {
      headers: { Authorization: `Bearer ${key}` },
    });
    if (res.status === 401 || res.status === 403) {
      return {
        ...base,
        state: "empty",
        detail: "OpenRouter rejected our API key. Replace it.",
      };
    }
    if (!res.ok) {
      return { ...base, detail: `OpenRouter returned HTTP ${res.status}.` };
    }

    const body = await res.json();
    const granted = Number(body?.data?.total_credits);
    const used = Number(body?.data?.total_usage);
    if (!Number.isFinite(granted) || !Number.isFinite(used)) {
      return {
        ...base,
        detail: "OpenRouter returned an unrecognised balance shape.",
      };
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

async function deepgram(
  key: string,
  fetchImpl: typeof fetch,
): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "Deepgram",
    covers: "Live streaming transcription (Flux and Nova-3)",
    state: "error",
    remaining: null,
    currency: "USD",
    detail: "Could not read the balance.",
  };
  if (!key) {
    return { ...base, detail: "No API key is configured for this provider." };
  }

  try {
    const headers = { Authorization: `Token ${key}` };
    const projects = await fetchImpl("https://api.deepgram.com/v1/projects", {
      headers,
    });
    if (projects.status === 401 || projects.status === 403) {
      return {
        ...base,
        state: "empty",
        detail: "Deepgram rejected our API key. Replace it.",
      };
    }
    if (!projects.ok) {
      return { ...base, detail: `Deepgram returned HTTP ${projects.status}.` };
    }

    const projectId = (await projects.json())?.projects?.[0]?.project_id;
    if (typeof projectId !== "string" || !projectId) {
      return { ...base, detail: "The Deepgram key has no project attached." };
    }

    const res = await fetchImpl(
      `https://api.deepgram.com/v1/projects/${projectId}/balances`,
      {
        headers,
      },
    );
    if (!res.ok) {
      return { ...base, detail: `Deepgram returned HTTP ${res.status}.` };
    }

    const entries = (await res.json())?.balances;
    // Contract and enterprise projects are not metered by balance. Reporting a
    // confident $0 for one of those would send an operator to top up an account
    // that does not take top-ups.
    if (!Array.isArray(entries) || entries.length === 0) {
      return {
        ...base,
        state: "unavailable",
        detail:
          "This project is not metered by balance (contract or enterprise plan).",
      };
    }

    const remaining = entries.reduce(
      (sum: number, entry: { amount?: unknown }) => {
        const amount = Number(entry?.amount);
        return sum + (Number.isFinite(amount) ? amount : 0);
      },
      0,
    );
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

/** Project keys read usage; only organization keys can read prepaid funds. */
async function soniox(
  projectKey: string,
  organizationKey: string,
  fetchImpl: typeof fetch,
  lastOutOfCreditAt: string | null,
  now: Date,
): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "Soniox",
    covers:
      "Live streaming transcription (Soniox; Smart Saver interviewer lane)",
    state: "error",
    remaining: null,
    currency: "USD",
    detail: "Could not read the Soniox balance. Try again shortly.",
  };
  const setup =
    "Add SONIOX_ORG_API_KEY from the same Soniox organization with Balance permission to enable low-balance alerts.";
  const incident = lastOutOfCreditAt
    ? `Soniox refused a stream for an exhausted balance or project budget at ${lastOutOfCreditAt}. Review the Soniox console.`
    : "";

  async function usage(): Promise<{ detail: string; rejected?: boolean }> {
    if (!projectKey) return { detail: "" };
    const start = new Date(
      Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1),
    );
    const end = new Date(
      Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 1),
    );
    try {
      const response = await fetchImpl(
        `https://api.soniox.com/v1/usage/summary?start_time=${start.toISOString()}&end_time=${end.toISOString()}`,
        {
          headers: { Authorization: `Bearer ${projectKey}` },
        },
      );
      if (response.status === 401 || response.status === 403) {
        await response.body?.cancel();
        return {
          detail: "Soniox rejected the transcription API key. Replace it.",
          rejected: true,
        };
      }
      if (!response.ok) {
        await response.body?.cancel();
        return { detail: "" };
      }
      const raw = (await response.json())?.total?.total_cost_usd;
      const spent =
        typeof raw === "string" && raw.trim() !== "" || typeof raw === "number"
          ? Number(raw)
          : NaN;
      return {
        detail: Number.isFinite(spent) && spent >= 0
          ? `$${spent.toFixed(2)} spent this month.`
          : "",
      };
    } catch {
      return { detail: "" };
    }
  }
  async function balance(): Promise<ProviderAccount> {
    if (!organizationKey) {
      return {
        ...base,
        state: incident ? "empty" : "setup_required",
        detail: [incident, setup].filter(Boolean).join(" "),
      };
    }
    try {
      const response = await fetchImpl(
        "https://api.soniox.com/v1/organization/balance",
        {
          headers: { Authorization: `Bearer ${organizationKey}` },
        },
      );
      if (response.status === 401 || response.status === 403) {
        await response.body?.cancel();
        return {
          ...base,
          state: incident ? "empty" : "setup_required",
          detail: [
            incident,
            "Soniox rejected the organization key or its Balance permission.",
            setup,
          ].filter(Boolean).join(" "),
        };
      }
      if (!response.ok) {
        await response.body?.cancel();
        return {
          ...base,
          state: incident ? "empty" : "error",
          detail: incident ||
            `Could not read the Soniox balance (HTTP ${response.status}). Try again shortly.`,
        };
      }
      const data = await response.json();
      const raw = data?.available_balance_usd;
      const remaining =
        typeof raw === "string" && raw.trim() !== "" || typeof raw === "number"
          ? Number(raw)
          : NaN;
      if (
        !Number.isFinite(remaining) ||
        ![
          "invoice_billing_enabled",
          "balance_exhausted",
          "autopay_enabled",
          "has_payment_error",
        ].every((key) => typeof data?.[key] === "boolean")
      ) {
        return {
          ...base,
          state: incident ? "empty" : "error",
          detail: incident ||
            "Soniox returned an unrecognised balance. Try again shortly.",
        };
      }
      const invoiced = data.invoice_billing_enabled;
      const empty = !invoiced && (data.balance_exhausted || remaining <= 0);
      const state: BalanceState = empty
        ? "empty"
        : data.has_payment_error
        ? "low"
        : invoiced
        ? "ok"
        : classify(remaining);
      const detail = [
        invoiced
          ? "Invoice billing enabled; prepaid balance does not limit transcription."
          : empty
          ? "Out of credit. Top up in the Soniox console to restore live transcription."
          : remaining < LOW_BALANCE_USD
          ? `Balance is below $${LOW_BALANCE_USD}. Top up before live transcription stops.`
          : "Prepaid balance remaining.",
        data.autopay_enabled ? "Autopay on." : "Autopay off.",
        data.has_payment_error
          ? "The last payment failed. Check your payment method in the Soniox console."
          : "",
        !empty && incident
          ? "A recent stream was refused for credit or project budget; check incidents if transcription still fails."
          : "",
      ].filter(Boolean).join(" ");
      return { ...base, state, remaining: invoiced ? null : remaining, detail };
    } catch {
      return {
        ...base,
        state: incident ? "empty" : "error",
        detail: incident || base.detail,
      };
    }
  }
  const [account, spend] = await Promise.all([balance(), usage()]);
  // A denied project key is a transcription problem, distinct from a missing
  // read-only organization key. Never send the organization key to usage/STT.
  if (spend.rejected) {
    return {
      ...account,
      state: "empty",
      detail: `${spend.detail} ${account.detail}`,
    };
  }
  return {
    ...account,
    detail: [spend.detail, account.detail].filter(Boolean).join(" "),
  };
}

export type ProviderIncident = { code: string | null; at: string } | null;

/**
 * AssemblyAI publishes no balance endpoint, so the card cannot say how much is
 * left. It can still say the two things an operator acts on: whether our key is
 * accepted (a temporary-token request is free and the same call the relay makes
 * for every session) and whether the relay recently saw the account refuse us
 * for credit, a rejected key or the free tier's new-sessions-per-minute cap.
 */
async function assemblyAI(
  key: string,
  fetchImpl: typeof fetch,
  incident: ProviderIncident,
): Promise<ProviderAccount> {
  const base: ProviderAccount = {
    provider: "AssemblyAI",
    covers: "Live streaming transcription (Universal-3.6 Pro and Streaming English)",
    state: "unavailable",
    remaining: null,
    currency: "USD",
    detail: "AssemblyAI does not publish a balance. Check the AssemblyAI dashboard.",
  };
  if (!key) {
    return {
      ...base,
      state: "setup_required",
      detail: "No ASSEMBLYAI_API_KEY is set, so the relay falls back to Soniox for every language.",
    };
  }
  const recent = incident?.code === "PROVIDER_OUT_OF_CREDIT"
    ? `AssemblyAI refused a stream for credit at ${incident.at}. Add funds in the AssemblyAI dashboard.`
    : incident?.code === "PROVIDER_RATE_LIMITED"
    ? `AssemblyAI hit its new-sessions-per-minute limit at ${incident.at}; streams fall back to Soniox for a minute. Upgrade past the free tier to lift it.`
    : incident?.code === "PROVIDER_AUTH_FAILED"
    ? `AssemblyAI rejected our key at ${incident.at}.`
    : "";
  try {
    const url = new URL("https://streaming.assemblyai.com/v3/token");
    url.searchParams.set("expires_in_seconds", "1");
    const response = await fetchImpl(url, { headers: { Authorization: key } });
    await response.body?.cancel();
    if (response.status === 401 || response.status === 403) {
      return { ...base, state: "empty", detail: "AssemblyAI rejected our API key. Replace it." };
    }
    if (!response.ok && response.status !== 429) {
      return { ...base, state: recent ? "empty" : "error", detail: recent || `AssemblyAI returned HTTP ${response.status}.` };
    }
  } catch {
    return { ...base, state: recent ? "empty" : "error", detail: recent || "Could not reach AssemblyAI." };
  }
  if (incident?.code === "PROVIDER_OUT_OF_CREDIT" || incident?.code === "PROVIDER_AUTH_FAILED") {
    return { ...base, state: "empty", detail: recent };
  }
  return { ...base, detail: [recent, base.detail].filter(Boolean).join(" ") };
}

export function readProviderBalances(
  keys: {
    openRouterKey: string;
    deepgramKey: string;
    sonioxKey?: string;
    sonioxOrgKey?: string;
    assemblyAIKey?: string;
  },
  deps: Deps & {
    sonioxOutOfCreditAt?: string | null;
    assemblyAIIncident?: ProviderIncident;
    now?: Date;
  } = {},
): Promise<ProviderAccount[]> {
  const fetchImpl = deps.fetchImpl ??
    ((input, init) => fetchWithDeadline(input, init, 8_000));
  // One slow provider must not hide the other. Google (Gemini) was removed
  // with the Gemini models on 2026-09-24; every answer now runs on OpenRouter.
  return Promise.all([
    openRouter(keys.openRouterKey, fetchImpl),
    deepgram(keys.deepgramKey, fetchImpl),
    soniox(
      keys.sonioxKey ?? "",
      keys.sonioxOrgKey ?? "",
      fetchImpl,
      deps.sonioxOutOfCreditAt ?? null,
      deps.now ?? new Date(),
    ),
    assemblyAI(keys.assemblyAIKey ?? "", fetchImpl, deps.assemblyAIIncident ?? null),
  ]);
}
