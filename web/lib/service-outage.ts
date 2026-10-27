/**
 * Thrown when a signed-in visitor's account could not be loaded because Supabase
 * (Auth or the database) is unreachable. Returning "no user" instead redirected
 * them to sign-in during an outage, where signing in fails too.
 */
export class AccountUnavailableError extends Error {
  constructor() {
    super("account_unavailable");
    this.name = "AccountUnavailableError";
  }
}

type MaybeAuthError = { name?: unknown; status?: unknown; code?: unknown } | null | undefined;

/**
 * Whether a `getUser()` failure means Auth could not answer, as opposed to the
 * visitor having no valid session. A missing or rejected session is a normal
 * sign-in; a fetch failure, a 5xx, or Supabase restricting the project (402,
 * org over quota) is our outage.
 */
export function isAuthOutage(error: MaybeAuthError): boolean {
  if (!error) return false;
  if (error.name === "AuthSessionMissingError") return false;
  if (error.name === "AuthRetryableFetchError") return true;
  const status = typeof error.status === "number" ? error.status : undefined;
  if (status === undefined || status === 0) return error.name === "AuthUnknownError";
  return status >= 500 || status === 402 || status === 408 || status === 429;
}

/**
 * The same split for a PostgREST read: a network failure or server-side status
 * is an outage; a permission or query error is a real bug and stays one.
 */
export function isDataOutage(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  if (error.code === "PGRST301" || error.code === "PGRST002" || error.code === "57014") return true;
  return /fetch failed|network|timed? ?out|ECONNREFUSED|ENOTFOUND|503|502|504|402/i.test(error.message ?? "");
}
