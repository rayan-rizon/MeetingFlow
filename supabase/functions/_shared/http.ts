/** Request and response basics shared by the edge functions. */

export const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
export const JSON_HEADERS = { ...CORS_HEADERS, "Content-Type": "application/json" };
export const NO_STORE_JSON_HEADERS = { ...JSON_HEADERS, "Cache-Control": "no-store" };

export type JsonResponder = (
  body: unknown,
  status?: number,
  extra?: Record<string, string>,
) => Response;

/** A `json(body, status, extra)` that sends every response with `headers`. */
export function jsonResponder(headers: Record<string, string>): JsonResponder {
  return (body, status = 200, extra = {}) =>
    new Response(JSON.stringify(body), { status, headers: { ...headers, ...extra } });
}

/** Any 8-4-4-4-12 hex string. */
export const UUID_SHAPE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * RFC 9562 reserves versions 1 through 8. In particular, v7 identifiers are
 * increasingly common and PostgreSQL's `uuid` type accepts their canonical
 * form, so do not reject a valid identifier at the edge.
 */
export const RFC_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/**
 * Where a Stripe-hosted page may send a browser back to: local development, or
 * an https origin this deployment names. App deep links are not here: checkout
 * and the portal each return to their own, so each checks its own.
 */
export function isAllowedWebReturnUrl(url: URL): boolean {
  if (url.protocol === "http:" && (url.hostname === "localhost" || url.hostname === "127.0.0.1")) return true;
  if (url.protocol !== "https:") return false;
  const origins = [
    Deno.env.get("SITE_URL") || "",
    ...(Deno.env.get("CHECKOUT_RETURN_ORIGINS") || "").split(","),
  ].flatMap((entry) => {
    try {
      return entry.trim() ? [new URL(entry.trim()).origin] : [];
    } catch {
      return [];
    }
  });
  return origins.includes(url.origin);
}
