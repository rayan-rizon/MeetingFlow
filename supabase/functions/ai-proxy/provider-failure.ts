const AUTH_FAILURE_STATUSES = new Set([401, 403]);
const CREDIT_FAILURE_MARKERS = [
  "insufficient_quota", "insufficient credit", "insufficient funds",
  "exceeded your current quota", "billing_hard_limit",
  "credit balance is too low", "add more credits",
];

/**
 * Turn a provider failure into a code an operator can act on.
 *
 * Everything used to be recorded as `HTTP_402` / `HTTP_500`, which put "our
 * prepaid balance hit zero" and "a transient upstream blip" behind the same red
 * dot on the health page. One clears itself; the other stops the product until
 * somebody tops up an account, and nothing distinguished them until a user
 * complained.
 *
 * The body matters as much as the status: OpenRouter answers 402 for an empty
 * balance, OpenAI answers 429 with `insufficient_quota` for the same condition,
 * and a plain 429 is ordinary rate limiting that needs no human at all.
 */
export function classifyProviderFailure(status: number, body: string): string {
  const text = body.slice(0, 2_000).toLowerCase();

  const outOfCredit = status === 402 || CREDIT_FAILURE_MARKERS.some(marker => text.includes(marker));
  if (outOfCredit) return "PROVIDER_OUT_OF_CREDIT";

  if (AUTH_FAILURE_STATUSES.has(status) || text.includes("invalid_api_key")) {
    return "PROVIDER_AUTH_FAILED";
  }
  if (status === 429) return "PROVIDER_RATE_LIMITED";
  if (status >= 500) return "PROVIDER_UNAVAILABLE";
  return `HTTP_${status}`;
}

/// User-facing copy for a provider failure.
///
/// Deliberately says nothing about the user's plan or credits: every case here
/// is a fault between this service and its supplier, and the user cannot fix
/// any of them by spending money.
export function providerErrorMessage(code: string): string {
  switch (code) {
    case "PROVIDER_RATE_LIMITED":
      return "The AI provider is busy right now. Trying again shortly usually works.";
    case "PROVIDER_OUT_OF_CREDIT":
    case "PROVIDER_AUTH_FAILED":
      return "AI answers are temporarily unavailable. This is on our side and we have been alerted.";
    case "PROVIDER_UNAVAILABLE":
      return "The AI provider is having trouble. No answer was generated.";
    default:
      return "The AI provider rejected this request. No answer was generated.";
  }
}

/// The provider's own explanation of a failure, for the incident log: its
/// error message (and code) when the body is JSON, else the start of the text.
/// Bounded and single-line. Provider error bodies describe our account or the
/// request's limits, never the user's content.
export function providerFailureSummary(body: string): string {
  let summary = body;
  try {
    const parsed = JSON.parse(body);
    const error = parsed?.error ?? parsed;
    const message = typeof error === "string" ? error : error?.message;
    const code = typeof error === "object" ? error?.code ?? error?.type : undefined;
    if (typeof message === "string") summary = code !== undefined ? `${code}: ${message}` : message;
  } catch {
    // Not JSON: fall through to the raw text.
  }
  return summary.replace(/\s+/g, " ").trim().slice(0, 240) || "(empty body)";
}
