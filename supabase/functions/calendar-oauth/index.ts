import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  buildAuthorizeUrl,
  type CalendarProvider,
  decryptToken,
  encryptToken,
  hashClaimTicket,
  identityFromIdToken,
  isProvider,
  newClaimTicket,
  PROVIDERS,
  CLAIM_TTL_SECONDS,
  signState,
  verifyState,
} from "../_shared/calendar.ts";
import { disconnectAll } from "../_shared/calendar-disconnect.ts";
import { exchangeCode, type ProviderCredentials, revokeToken } from "../_shared/calendar-providers.ts";
import { bearerUser } from "../_shared/edge-auth.ts";
import { CORS_HEADERS, jsonResponder, NO_STORE_JSON_HEADERS } from "../_shared/http.ts";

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

const json = jsonResponder(NO_STORE_JSON_HEADERS);

function credentialsFor(provider: CalendarProvider): ProviderCredentials | null {
  const prefix = provider === "google" ? "GOOGLE_CALENDAR" : "MICROSOFT_CALENDAR";
  const clientId = Deno.env.get(`${prefix}_CLIENT_ID`);
  const clientSecret = Deno.env.get(`${prefix}_CLIENT_SECRET`);
  return clientId && clientSecret ? { clientId, clientSecret } : null;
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
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });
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

    const encrypted = tokens.refreshToken ? await encryptToken(tokens.refreshToken, tokenKey) : null;

    // Claim flow: hold the tokens until the signed-in app claims them. Only the
    // browser that was sent back to the app ever sees the ticket.
    if (state.c) {
      const { ticket, hash } = await newClaimTicket();
      await supabase.from("calendar_oauth_claims").delete().lt("expires_at", new Date().toISOString());
      const { error: parkError } = await supabase.from("calendar_oauth_claims").insert({
        ticket_hash: hash,
        user_id: state.u,
        provider: state.p,
        provider_account_id: identity.id,
        account_email: identity.email,
        scopes: tokens.scope,
        refresh_token_encrypted: encrypted,
        expires_at: new Date(Date.now() + CLAIM_TTL_SECONDS * 1000).toISOString(),
      });
      if (parkError) throw new Error(`claim save failed: ${parkError.message}`);
      return returnToApp("ready", { provider: state.p, ticket });
    }

    const saved = await saveConnection({
      userId: state.u, provider: state.p, accountId: identity.id, email: identity.email,
      scopes: tokens.scope, refreshTokenEncrypted: encrypted,
    });
    if (saved) return returnToApp("error", { provider: state.p, reason: saved });
    return returnToApp("connected", { provider: state.p });
  } catch (error) {
    // The message names the provider and status only; it never holds a token.
    console.error("calendar-oauth callback failed:", error instanceof Error ? error.message : "unknown");
    return returnToApp("error", { provider: state.p, reason: "exchange_failed" });
  }
}

interface ConnectionToSave {
  userId: string;
  provider: CalendarProvider;
  accountId: string;
  email: string;
  scopes: string;
  refreshTokenEncrypted: string | null;
}

/** Stores a connection. Returns a failure reason for the app, or null on success. */
async function saveConnection(c: ConnectionToSave): Promise<string | null> {
  const { data: existing, error: lookupError } = await supabase
    .from("calendar_connections")
    .select("id, provider, provider_account_id")
    .eq("user_id", c.userId);
  if (lookupError) throw new Error(`connection lookup failed: ${lookupError.message}`);

  const known = existing?.find((e: { provider: string; provider_account_id: string }) => e.provider === c.provider && e.provider_account_id === c.accountId);
  if (!known && (existing?.length ?? 0) >= MAX_CONNECTIONS_PER_USER) return "too_many";
  // A repeat consent can omit the refresh token; the stored one still works.
  if (!c.refreshTokenEncrypted && !known) return "no_refresh_token";

  const row = {
    user_id: c.userId,
    provider: c.provider,
    provider_account_id: c.accountId,
    account_email: c.email,
    scopes: c.scopes,
    status: "active",
    ...(c.refreshTokenEncrypted ? { refresh_token_encrypted: c.refreshTokenEncrypted } : {}),
  };
  const { error } = known && !c.refreshTokenEncrypted
    ? await supabase.from("calendar_connections").update(row).eq("id", known.id)
    : await supabase.from("calendar_connections").upsert(row, { onConflict: "user_id,provider,provider_account_id" });
  if (error) throw new Error(`save failed: ${error.message}`);
  return null;
}

/** The app claims what the callback parked. Single use; only the user it was minted for. */
async function claimConnection(userId: string, ticket: unknown): Promise<Response> {
  if (typeof ticket !== "string" || ticket.length < 20 || ticket.length > 200) return json({ error: "invalid_ticket" }, 400);
  const hash = await hashClaimTicket(ticket);
  // Deleting returns the row exactly once, so a ticket can never be claimed twice.
  const { data: claim, error } = await supabase
    .from("calendar_oauth_claims").delete().eq("ticket_hash", hash).select().maybeSingle();
  if (error) return json({ error: "Could not complete the connection" }, 500);
  if (!claim || new Date(claim.expires_at).getTime() <= Date.now()) return json({ error: "invalid_ticket" }, 400);
  // Someone else's approval can never connect a calendar to this account.
  if (claim.user_id !== userId) return json({ error: "invalid_ticket" }, 403);

  try {
    const failure = await saveConnection({
      userId, provider: claim.provider, accountId: claim.provider_account_id, email: claim.account_email,
      scopes: claim.scopes, refreshTokenEncrypted: claim.refresh_token_encrypted,
    });
    if (failure) return json({ error: failure }, 409);
  } catch (err) {
    console.error("calendar-oauth claim failed:", err instanceof Error ? err.message : "unknown");
    return json({ error: "Could not complete the connection" }, 500);
  }
  return json({ ok: true, provider: claim.provider });
}

// ─── App actions ────────────────────────────────────────────

async function handleAction(req: Request): Promise<Response> {
  const user = await bearerUser(req, supabase, json);
  if (user instanceof Response) return user;

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON" }, 400);
  }

  switch (body.action) {
    case "start":
      // `flow: 2` apps finish through `complete`; older apps keep the direct redirect.
      return await startConnect(user.id, body.provider, body.flow === 2);
    case "complete":
      return await claimConnection(user.id, body.ticket);
    case "list":
      return await listConnections(user.id);
    case "disconnect":
      return await disconnect(user.id, body.id);
    case "disconnect_all":
      return await disconnectEverything(user.id);
    default:
      return json({ error: "Unknown action" }, 400);
  }
}

function availableProviders(): CalendarProvider[] {
  return PROVIDERS.filter((p) => credentialsFor(p) !== null) as CalendarProvider[];
}

async function startConnect(userId: string, provider: unknown, claim: boolean): Promise<Response> {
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

  const state = await signState(userId, provider, stateSecret, undefined, claim);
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

/** Account deletion: revoke every connection at the provider, then remove the rows. */
async function disconnectEverything(userId: string): Promise<Response> {
  const { data: rows, error: readError } = await supabase
    .from("calendar_connections")
    .select("id, provider, refresh_token_encrypted")
    .eq("user_id", userId);
  if (readError) return json({ error: "Could not load connections" }, 500);
  await disconnectAll(rows ?? [], {
    decrypt: tokenKey ? (value) => decryptToken(value, tokenKey) : undefined,
    revoke: revokeToken,
  });
  const { error } = await supabase.from("calendar_connections").delete().eq("user_id", userId);
  if (error) return json({ error: "Could not disconnect" }, 500);
  return json({ ok: true });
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
