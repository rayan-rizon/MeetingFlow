// Why a WebSocket relay has to ask over HTTP why its socket died.
//
// `ai-proxy` classifies provider failures from the HTTP status and body of the
// response it got back, which is how `PROVIDER_OUT_OF_CREDIT` reaches the admin
// panel's "Act now" banner. The Flux relay has no equivalent: when Deepgram
// refuses a WebSocket upgrade — expired key, project out of credit, account
// suspended, plain capacity — the browser/Deno WebSocket API surfaces only an
// opaque `error` or `close` event. No status, no body.
//
// So every one of those causes was recorded as `UPSTREAM_CLOSED_BEFORE_READY`,
// a code the incidents view ranks 'low'. Deepgram carries the large majority of
// per-minute spend, and it was the one provider whose account running dry could
// never raise the banner built for exactly that event. Production already had
// 44 such events sitting under that single unhelpful code.
//
// Deepgram's management API answers the question directly and for free, so on a
// failed handshake we ask it.

const DEEPGRAM_API = "https://api.deepgram.com/v1";

/** Health codes shared with `ai-proxy`, so one incident view covers both. */
export type OutageCode =
  | "PROVIDER_OUT_OF_CREDIT"
  | "PROVIDER_AUTH_FAILED"
  | "PROVIDER_RATE_LIMITED"
  | "PROVIDER_UNAVAILABLE"
  | "UPSTREAM_CLOSED_BEFORE_READY";

type Cached = { code: OutageCode; at: number };

// A probe is two small requests. Cache the verdict briefly so a provider outage
// — which fails every socket at once — cannot turn each failure into its own
// pair of API calls. Short enough that a top-up is reflected almost at once.
const CACHE_MS = 60_000;
let cached: Cached | null = null;

export function __resetProbeCache() {
  cached = null;
}

async function probe(apiKey: string, fetchImpl: typeof fetch): Promise<OutageCode> {
  const headers = { Authorization: `Token ${apiKey}` };

  const projects = await fetchImpl(`${DEEPGRAM_API}/projects`, { headers });

  // Auth and quota verdicts are the same whichever endpoint reports them.
  if (projects.status === 401 || projects.status === 403) return "PROVIDER_AUTH_FAILED";
  if (projects.status === 402) return "PROVIDER_OUT_OF_CREDIT";
  if (projects.status === 429) return "PROVIDER_RATE_LIMITED";
  if (!projects.ok) return "PROVIDER_UNAVAILABLE";

  // The key is valid, so the socket failed for some other reason. A pay-as-you-go
  // project that has spent its balance still authenticates perfectly well and
  // only refuses at the point of use — that is precisely the case this function
  // exists to catch, and the balance is the only place it is visible.
  const body = await projects.json().catch(() => null);
  const projectId = body?.projects?.[0]?.project_id;
  if (typeof projectId !== "string" || projectId.length === 0) {
    return "UPSTREAM_CLOSED_BEFORE_READY";
  }

  const balances = await fetchImpl(`${DEEPGRAM_API}/projects/${projectId}/balances`, { headers });
  if (balances.status === 402) return "PROVIDER_OUT_OF_CREDIT";
  if (!balances.ok) return "UPSTREAM_CLOSED_BEFORE_READY";

  const balanceBody = await balances.json().catch(() => null);
  const entries = Array.isArray(balanceBody?.balances) ? balanceBody.balances : null;

  // No balance records at all means an enterprise/contract project that is not
  // metered this way. Absence of evidence is not an empty wallet, so say
  // nothing rather than raising a false "top it up now".
  if (!entries || entries.length === 0) return "UPSTREAM_CLOSED_BEFORE_READY";

  const total = entries.reduce((sum: number, entry: { amount?: unknown }) => {
    const amount = typeof entry.amount === "number" ? entry.amount : Number(entry.amount);
    return sum + (Number.isFinite(amount) ? amount : 0);
  }, 0);

  return total <= 0 ? "PROVIDER_OUT_OF_CREDIT" : "UPSTREAM_CLOSED_BEFORE_READY";
}

/**
 * Explain a failed Deepgram handshake.
 *
 * Never throws and never blocks the relay: the socket is already closed by the
 * time this runs, and the only consumer is telemetry. Any failure to reach the
 * management API degrades to the original unclassified code rather than
 * inventing an incident.
 */
export async function classifyDeepgramOutage(
  apiKey: string,
  options: { now?: () => number; fetchImpl?: typeof fetch } = {},
): Promise<OutageCode> {
  const now = options.now ?? Date.now;
  const fetchImpl = options.fetchImpl ?? fetch;

  if (!apiKey) return "PROVIDER_AUTH_FAILED";
  if (cached && now() - cached.at < CACHE_MS) return cached.code;

  try {
    const code = await probe(apiKey, fetchImpl);
    cached = { code, at: now() };
    return code;
  } catch {
    return "UPSTREAM_CLOSED_BEFORE_READY";
  }
}
