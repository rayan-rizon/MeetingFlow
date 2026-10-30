import { fetchWithDeadline } from "./outbound-fetch.ts";

/**
 * The one way to call Stripe. A function chooses its deadline and how a refusal
 * reads; the key, API version, form encoding and idempotency header live here.
 * Business rules take `get`/`post` as arguments (see `billing-catalogue.ts`,
 * `refunds.ts`), so they run in tests without Stripe.
 */

export interface StripeResult {
  ok: boolean;
  status: number;
  // deno-lint-ignore no-explicit-any
  data: any;
}

export interface StripeFailure {
  method: string;
  path: string;
  status: number;
  // deno-lint-ignore no-explicit-any
  data: any;
}

const reason = ({ data }: StripeFailure) => data?.error?.message || JSON.stringify(data);

export const stripeApiError = (failure: StripeFailure) =>
  new Error(`Stripe API error (${failure.status}): ${reason(failure)}`);

export const stripeCallError = (failure: StripeFailure) =>
  new Error(`Stripe ${failure.method} ${failure.path} error (${failure.status}): ${reason(failure)}`);

export function stripeClient(
  { deadlineMs, failure = stripeApiError }: { deadlineMs: number; failure?: (failure: StripeFailure) => Error },
) {
  async function request(
    method: "GET" | "POST" | "DELETE",
    path: string,
    params?: Record<string, string>,
    idempotencyKey?: string,
  ): Promise<StripeResult> {
    const response = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
      method,
      headers: {
        Authorization: `Bearer ${Deno.env.get("STRIPE_SECRET_KEY")}`,
        "Stripe-Version": Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover",
        ...(params ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
        ...(idempotencyKey ? { "Idempotency-Key": idempotencyKey } : {}),
      },
      ...(params ? { body: new URLSearchParams(params).toString() } : {}),
    }, deadlineMs);
    return { ok: response.ok, status: response.status, data: await response.json() };
  }

  async function checked(
    method: "GET" | "POST" | "DELETE",
    path: string,
    params?: Record<string, string>,
    idempotencyKey?: string,
    // deno-lint-ignore no-explicit-any
  ): Promise<any> {
    const result = await request(method, path, params, idempotencyKey);
    if (!result.ok) throw failure({ method, path, status: result.status, data: result.data });
    return result.data;
  }

  const get = (path: string) => checked("GET", path);
  const post = (path: string, params?: Record<string, string>, idempotencyKey?: string) =>
    checked("POST", path, params, idempotencyKey);

  return {
    /** The raw result, for a caller that handles a refusal itself. */
    request,
    get,
    post,
    delete: (path: string, idempotencyKey?: string) => checked("DELETE", path, undefined, idempotencyKey),
    /** `get` without params, `post` with them. */
    call: (path: string, params?: Record<string, string>, idempotencyKey?: string) =>
      params ? post(path, params, idempotencyKey) : get(path),
  };
}
