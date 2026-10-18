import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildAuthorizeUrl,
  type CalendarProvider,
  decryptToken,
  encryptToken,
  identityFromIdToken,
  isProvider,
  PROVIDERS,
  signState,
  verifyState,
} from "../_shared/calendar.ts";
import { exchangeCode, type ProviderCredentials, revokeToken } from "../_shared/calendar-providers.ts";

// Connect, list and disconnect a read-only Google / Outlook calendar.
//
// One function serves two callers. The desktop apps POST here with the user's
// JWT (start / list / disconnect). The provider then sends the user's browser
// back with a GET carrying `code` and `state`; a browser redirect cannot carry
// an Authorization header, so JWT verification is off for this function (see
// config.toml) and each path authenticates itself: POST by the user's token,
// GET by the signed `state` minted for that user.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const stateSecret = Deno.env.get("CALENDAR_STATE_SECRET") ?? "";
const tokenKey = Deno.env.get("CALENDAR_TOKEN_KEY") ?? "";

const REDIRECT_URI = `${supabaseUrl}/functions/v1/calendar-oauth`;
const APP_RETURN = "meetingflow://calendar";
const MAX_CONNECTIONS_PER_USER = 4;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function credentialsFor(provider: CalendarProvider): ProviderCredentials | null {
  const prefix = provider === "google" ? "GOOGLE_CALENDAR" : "MICROSOFT_CALENDAR";
  const clientId = Deno.env.get(`${prefix}_CLIENT_ID`);
  const clientSecret = Deno.env.get(`${prefix}_CLIENT_SECRET`);
  return clientId && clientSecret ? { clientId, clientSecret } : null;
}

function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store", ...extra },
  });
}

/** Sends the browser back to the app. The app reads `status` and shows it. */
function returnToApp(status: string, params: Record<string, string> = {}): Response {
  const url = new URL(APP_RETURN);
  url.searchParams.set("status", status);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
  return new Response(null, { status: 302, headers: { Location: url.toString(), "Cache-Control": "no-store" } });
}

const supabase = createClient(supabaseUrl, serviceKey);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  if (req.method === "GET") return await handleCallback(new URL(req.url));
  if (req.method === "POST") return await handleAction(req);
  return json({ error: "Method not allowed" }, 405);
});

// ─── Provider redirect ──────────────────────────────────────

async function handleCallback(url: URL): Promise<Response> {
  const state = await verifyState(url.searchParams.get("state"), stateSecret);
  if (!state) return returnToApp("error", { reason: "invalid_state" });

  // The user closed the consent screen or pressed "Cancel".
  if (url.searchParams.get("error")) return returnToApp("cancelled", { provider: state.p });

  const code = url.searchParams.get("code");
  const credentials = credentialsFor(state.p);
  if (!code || !credentials || !tokenKey) return returnToApp("error", { provider: state.p, reason: "not_configured" });

  try {
    const tokens = await exchangeCode(state.p, code, credentials, REDIRECT_URI);
    const identity = identityFromIdToken(tokens.idToken);
    if (!identity) return returnToApp("error", { provider: state.p, reason: "no_identity" });

    const { data: existing, error: lookupError } = await supabase
      .from("calendar_connections")
      .select("id, provider, provider_account_id")
      .eq("user_id", state.u);
    if (lookupError) throw new Error(`connection lookup failed: ${lookupError.message}`);

    const known = existing?.find((c: { provider: string; provider_account_id: string }) => c.provider === state.p && c.provider_account_id === identity.id);
    if (!known && (existing?.length ?? 0) >= MAX_CONNECTIONS_PER_USER) {
      return returnToApp("error", { provider: state.p, reason: "too_many" });
    }
    // A repeat consent can omit the refresh token; the stored one still works.
    if (!tokens.refreshToken && !known) return returnToApp("error", { provider: state.p, reason: "no_refresh_token" });

    const row = {
      user_id: state.u,
      provider: state.p,
      provider_account_id: identity.id,
      account_email: identity.email,
      scopes: tokens.scope,
      status: "active",
      ...(tokens.refreshToken ? { refresh_token_encrypted: await encryptToken(tokens.refreshToken, tokenKey) } : {}),
    };
    const { error } = known && !tokens.refreshToken
      ? await supabase.from("calendar_connections").update(row).eq("id", known.id)
      : await supabase.from("calendar_connections").upsert(row, { onConflict: "user_id,provider,provider_account_id" });
    if (error) throw new Error(`save failed: ${error.message}`);

    return returnToApp("connected", { provider: state.p });
  } catch (error) {
    // The message names the provider and status only; it never holds a token.
    console.error("calendar-oauth callback failed:", error instanceof Error ? error.message : "unknown");
    return returnToApp("error", { provider: state.p, reason: "exchange_failed" });
  }
}

// ─── App actions ────────────────────────────────────────────

async function handleAction(req: Request): Promise<Response> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Missing authorization" }, 401);
  const { data: { user }, error: authError } = await supabase.auth.getUser(authHeader.replace("Bearer ", ""));
  if (authError || !user) return json({ error: "Invalid or expired token" }, 401);

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  switch (body.action) {
    case "start":
      return await startConnect(user.id, body.provider);
    case "list":
      return await listConnections(user.id);
    case "disconnect":
      return await disconnect(user.id, body.id);
    default:
      return json({ error: "Unknown action" }, 400);
  }
}

function availableProviders(): CalendarProvider[] {
  return PROVIDERS.filter((p) => credentialsFor(p) !== null) as CalendarProvider[];
}

async function startConnect(userId: string, provider: unknown): Promise<Response> {
  if (!isProvider(provider)) return json({ error: "Unknown provider" }, 400);
  const credentials = credentialsFor(provider);
  if (!credentials || !stateSecret || !tokenKey) return json({ error: "not_configured" }, 503);

  const { data: wait } = await supabase.rpc("throttle_user_action", {
    p_user_id: userId,
    p_action: "calendar-oauth-start",
    p_min_interval_seconds: 2,
  });
  if (typeof wait === "number" && wait > 0) {
    return json({ error: "Please wait a moment and try again.", retry_after_seconds: wait }, 429, {
      "Retry-After": String(wait),
    });
  }

  const state = await signState(userId, provider, stateSecret);
  return json({ url: buildAuthorizeUrl(provider, credentials.clientId, REDIRECT_URI, state) });
}

async function listConnections(userId: string): Promise<Response> {
  const { data, error } = await supabase
    .from("calendar_connections")
    .select("id, provider, account_email, status, connected_at, last_synced_at")
    .eq("user_id", userId)
    .order("connected_at");
  if (error) return json({ error: "Could not load connections" }, 500);
  return json({ connections: data ?? [], available: availableProviders() });
}

async function disconnect(userId: string, id: unknown): Promise<Response> {
  if (typeof id !== "string") return json({ error: "Missing connection id" }, 400);
  const { data: row } = await supabase
    .from("calendar_connections")
    .select("id, provider, refresh_token_encrypted")
    .eq("id", id)
    .eq("user_id", userId) // never another user's row, whatever id is sent
    .maybeSingle();
  if (!row) return json({ ok: true }); // already gone

  try {
    if (tokenKey) await revokeToken(row.provider, await decryptToken(row.refresh_token_encrypted, tokenKey));
  } catch { /* an undecryptable token cannot be revoked; delete the row anyway */ }

  const { error } = await supabase.from("calendar_connections").delete().eq("id", id).eq("user_id", userId);
  if (error) return json({ error: "Could not disconnect" }, 500);
  return json({ ok: true });
}
