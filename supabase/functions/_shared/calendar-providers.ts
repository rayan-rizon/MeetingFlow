// Network side of the calendar integration: code exchange, token refresh,
// event fetch and revoke, for Google and Microsoft. The fetch implementation is
// injectable so every branch can be tested without either provider.

import { fetchWithDeadline } from "./outbound-fetch.ts";
import {
  type CalendarProvider,
  type NormalizedEvent,
  normalizeGoogleEvent,
  normalizeGraphEvent,
  PROVIDER_CONFIG,
} from "./calendar.ts";

const DEADLINE_MS = 8_000;

export interface ProviderCredentials {
  clientId: string;
  clientSecret: string;
}

/** The refresh token was revoked, expired or lacks a scope: the user must
 *  connect the account again. */
export class ReauthRequired extends Error {
  constructor(message = "Reconnect this calendar") {
    super(message);
    this.name = "ReauthRequired";
  }
}

type FetchLike = typeof fetch;

interface TokenResponse {
  access_token?: string;
  refresh_token?: string;
  id_token?: string;
  scope?: string;
  error?: string;
  error_description?: string;
}

async function tokenRequest(
  provider: CalendarProvider,
  params: Record<string, string>,
  fetchImpl: FetchLike,
): Promise<{ status: number; body: TokenResponse }> {
  const response = await fetchWithDeadline(PROVIDER_CONFIG[provider].tokenUrl, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
    body: new URLSearchParams(params),
  }, DEADLINE_MS, fetchImpl);
  let body: TokenResponse = {};
  try {
    body = await response.json();
  } catch { /* a non-JSON error body is handled by the status */ }
  return { status: response.status, body };
}

export async function exchangeCode(
  provider: CalendarProvider,
  code: string,
  credentials: ProviderCredentials,
  redirectUri: string,
  fetchImpl: FetchLike = fetch,
): Promise<{ accessToken: string; refreshToken: string | null; idToken?: string; scope: string }> {
  const { status, body } = await tokenRequest(provider, {
    grant_type: "authorization_code",
    code,
    redirect_uri: redirectUri,
    client_id: credentials.clientId,
    client_secret: credentials.clientSecret,
  }, fetchImpl);
  if (status !== 200 || !body.access_token) {
    throw new Error(`${provider} code exchange failed (${status}): ${body.error ?? "unknown"}`);
  }
  return {
    accessToken: body.access_token,
    refreshToken: body.refresh_token ?? null,
    idToken: body.id_token,
    scope: body.scope ?? "",
  };
}

/** A fresh access token. Microsoft may rotate the refresh token; when it
 *  does, the caller must store the new one. */
export async function refreshAccessToken(
  provider: CalendarProvider,
  refreshToken: string,
  credentials: ProviderCredentials,
  fetchImpl: FetchLike = fetch,
): Promise<{ accessToken: string; rotatedRefreshToken: string | null }> {
  const { status, body } = await tokenRequest(provider, {
    grant_type: "refresh_token",
    refresh_token: refreshToken,
    client_id: credentials.clientId,
    client_secret: credentials.clientSecret,
    ...(provider === "microsoft" ? { scope: PROVIDER_CONFIG.microsoft.scope } : {}),
  }, fetchImpl);
  if (body.error === "invalid_grant" || body.error === "interaction_required") throw new ReauthRequired();
  if (status !== 200 || !body.access_token) {
    throw new Error(`${provider} token refresh failed (${status}): ${body.error ?? "unknown"}`);
  }
  const rotated = body.refresh_token && body.refresh_token !== refreshToken ? body.refresh_token : null;
  return { accessToken: body.access_token, rotatedRefreshToken: rotated };
}

export async function fetchEvents(
  provider: CalendarProvider,
  accessToken: string,
  account: string,
  window: { from: Date; to: Date },
  fetchImpl: FetchLike = fetch,
): Promise<NormalizedEvent[]> {
  return provider === "google"
    ? await fetchGoogle(accessToken, account, window, fetchImpl)
    : await fetchGraph(accessToken, account, window, fetchImpl);
}

async function getJson(url: string, headers: Record<string, string>, fetchImpl: FetchLike) {
  const response = await fetchWithDeadline(url, { headers }, DEADLINE_MS, fetchImpl);
  if (response.status === 401 || response.status === 403) throw new ReauthRequired();
  if (!response.ok) throw new Error(`calendar request failed (${response.status})`);
  return await response.json();
}

async function fetchGoogle(
  accessToken: string,
  account: string,
  window: { from: Date; to: Date },
  fetchImpl: FetchLike,
): Promise<NormalizedEvent[]> {
  const url = new URL("https://www.googleapis.com/calendar/v3/calendars/primary/events");
  url.searchParams.set("timeMin", window.from.toISOString());
  url.searchParams.set("timeMax", window.to.toISOString());
  url.searchParams.set("singleEvents", "true"); // expand recurring events into occurrences
  url.searchParams.set("orderBy", "startTime");
  url.searchParams.set("maxResults", "50");
  // Only what the app uses, so descriptions of unrelated events are not pulled.
  url.searchParams.set(
    "fields",
    "items(id,summary,status,eventType,start,end,location,description,hangoutLink," +
      "conferenceData/entryPoints/uri,attendees(email,displayName,self,responseStatus))",
  );
  const body = await getJson(url.toString(), { Authorization: `Bearer ${accessToken}` }, fetchImpl);
  const items: unknown[] = Array.isArray(body.items) ? body.items : [];
  return items.flatMap((item) => normalizeGoogleEvent(item, account) ?? []);
}

async function fetchGraph(
  accessToken: string,
  account: string,
  window: { from: Date; to: Date },
  fetchImpl: FetchLike,
): Promise<NormalizedEvent[]> {
  const url = new URL("https://graph.microsoft.com/v1.0/me/calendarView");
  url.searchParams.set("startDateTime", window.from.toISOString());
  url.searchParams.set("endDateTime", window.to.toISOString());
  url.searchParams.set("$top", "50");
  url.searchParams.set("$orderby", "start/dateTime");
  url.searchParams.set(
    "$select",
    "id,subject,start,end,isAllDay,isCancelled,responseStatus,location,onlineMeeting,onlineMeetingUrl,bodyPreview,attendees",
  );
  const body = await getJson(url.toString(), {
    Authorization: `Bearer ${accessToken}`,
    Prefer: 'outlook.timezone="UTC"',
  }, fetchImpl);
  const items: unknown[] = Array.isArray(body.value) ? body.value : [];
  return items.flatMap((item) => normalizeGraphEvent(item, account) ?? []);
}

/** Best-effort revoke. Google has a revocation endpoint; Microsoft has none
 *  for a user's grant, so there deleting our copy is all that can be done. */
export async function revokeToken(
  provider: CalendarProvider,
  refreshToken: string,
  fetchImpl: FetchLike = fetch,
): Promise<void> {
  if (provider !== "google") return;
  try {
    await fetchWithDeadline("https://oauth2.googleapis.com/revoke", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ token: refreshToken }),
    }, DEADLINE_MS, fetchImpl);
  } catch { /* the row is removed regardless */ }
}
