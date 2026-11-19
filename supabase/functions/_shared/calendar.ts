// Pure helpers for the calendar functions: OAuth state, token encryption,
// provider request shapes and event normalisation. Nothing here touches the
// network or the database, so every rule can be tested on its own.

export type CalendarProvider = "google" | "microsoft";

export const PROVIDERS: readonly CalendarProvider[] = ["google", "microsoft"];

export function isProvider(value: unknown): value is CalendarProvider {
  return value === "google" || value === "microsoft";
}

/** What the apps receive for one event. Mirrors the on-device `CalendarMeeting`. */
export interface NormalizedEvent {
  id: string;
  title: string;
  start: string;
  end: string;
  attendees: { name: string; email: string; self: boolean }[];
  location: string;
  notes: string;
  source: CalendarProvider;
  account: string;
}

const NOTES_LIMIT = 2_000;
const ATTENDEE_LIMIT = 30;

// ─── Base64url ───────────────────────────────────────────────

export function b64urlEncode(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function b64urlDecode(text: string): Uint8Array<ArrayBuffer> {
  const padded = text.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - text.length % 4) % 4);
  const raw = atob(padded);
  const out = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

// ─── Signed OAuth state ──────────────────────────────────────
// The callback is a plain browser redirect with no Authorization header, so
// the state is what proves which user started the flow. It is signed, bound to
// one provider and expires, which also stops a stale link being replayed.

export interface OAuthState {
  u: string; // user id
  p: CalendarProvider;
  n: string; // nonce
  exp: number; // epoch seconds
  /** Claim flow: the callback holds the tokens until the signed-in app claims them. */
  c?: boolean;
}

const STATE_TTL_SECONDS = 600;

async function hmacKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign", "verify"],
  );
}

export async function signState(
  userId: string,
  provider: CalendarProvider,
  secret: string,
  nowSeconds = Math.floor(Date.now() / 1000),
  claim = false,
): Promise<string> {
  const state: OAuthState = {
    u: userId,
    p: provider,
    n: b64urlEncode(crypto.getRandomValues(new Uint8Array(12))),
    exp: nowSeconds + STATE_TTL_SECONDS,
    ...(claim ? { c: true } : {}),
  };
  const body = b64urlEncode(new TextEncoder().encode(JSON.stringify(state)));
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", await hmacKey(secret), new TextEncoder().encode(body)));
  return `${body}.${b64urlEncode(sig)}`;
}

export async function verifyState(
  token: string | null,
  secret: string,
  nowSeconds = Math.floor(Date.now() / 1000),
): Promise<OAuthState | null> {
  if (!token || !secret) return null;
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  try {
    // `verify` compares in constant time.
    const ok = await crypto.subtle.verify(
      "HMAC",
      await hmacKey(secret),
      b64urlDecode(parts[1]),
      new TextEncoder().encode(parts[0]),
    );
    if (!ok) return null;
    const state = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[0]))) as OAuthState;
    if (typeof state.u !== "string" || !isProvider(state.p) || typeof state.exp !== "number") return null;
    return state.exp > nowSeconds ? state : null;
  } catch {
    return null;
  }
}

// ─── Claim tickets ───────────────────────────────────────────
// With a claim flow the provider callback (an unauthenticated browser redirect)
// cannot decide whose account receives the calendar: anyone can mint a state for
// their own account and get a victim to approve it. The callback therefore parks
// the tokens under a random ticket that travels only in the `meetingflow://`
// return link, which opens the app on the machine of whoever approved. That app
// then claims the ticket with its own JWT, and the claim is refused unless that
// user is the one the state was minted for.

export const CLAIM_TTL_SECONDS = 600;

export async function newClaimTicket(): Promise<{ ticket: string; hash: string }> {
  const ticket = b64urlEncode(crypto.getRandomValues(new Uint8Array(32)));
  return { ticket, hash: await hashClaimTicket(ticket) };
}

export async function hashClaimTicket(ticket: string): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(ticket)));
  return Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join("");
}

// ─── Token encryption (AES-256-GCM) ──────────────────────────
// Format: `v1.<iv>.<ciphertext>`. The key is 32 random bytes, base64 in the
// CALENDAR_TOKEN_KEY secret. A new IV per token means equal tokens never
// produce equal ciphertexts.

async function aesKey(base64Key: string): Promise<CryptoKey> {
  const raw = Uint8Array.from(atob(base64Key), (c) => c.charCodeAt(0));
  if (raw.length !== 32) throw new Error("CALENDAR_TOKEN_KEY must be 32 bytes, base64 encoded");
  return crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
}

export async function encryptToken(plain: string, base64Key: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await aesKey(base64Key), new TextEncoder().encode(plain)),
  );
  return `v1.${b64urlEncode(iv)}.${b64urlEncode(cipher)}`;
}

export async function decryptToken(stored: string, base64Key: string): Promise<string> {
  const [version, iv, cipher] = stored.split(".");
  if (version !== "v1" || !iv || !cipher) throw new Error("Unrecognised token format");
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: b64urlDecode(iv) },
    await aesKey(base64Key),
    b64urlDecode(cipher),
  );
  return new TextDecoder().decode(plain);
}

// ─── Provider configuration ──────────────────────────────────

export interface ProviderConfig {
  authorizeUrl: string;
  tokenUrl: string;
  scope: string;
  /** Extra authorize-request parameters that differ per provider. */
  extraAuthorizeParams: Record<string, string>;
}

// Least privilege: read events, nothing else. `openid email` only identifies
// which account was connected.
export const PROVIDER_CONFIG: Record<CalendarProvider, ProviderConfig> = {
  google: {
    authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth",
    tokenUrl: "https://oauth2.googleapis.com/token",
    scope: "openid email https://www.googleapis.com/auth/calendar.events.readonly",
    // `offline` + `consent` is what makes Google hand back a refresh token on
    // every connect, including a reconnect.
    extraAuthorizeParams: { access_type: "offline", prompt: "consent" },
  },
  microsoft: {
    authorizeUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
    tokenUrl: "https://login.microsoftonline.com/common/oauth2/v2.0/token",
    scope: "openid email offline_access Calendars.Read",
    extraAuthorizeParams: { response_mode: "query", prompt: "select_account" },
  },
};

export function buildAuthorizeUrl(
  provider: CalendarProvider,
  clientId: string,
  redirectUri: string,
  state: string,
): string {
  const config = PROVIDER_CONFIG[provider];
  const url = new URL(config.authorizeUrl);
  url.searchParams.set("client_id", clientId);
  url.searchParams.set("redirect_uri", redirectUri);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", config.scope);
  url.searchParams.set("state", state);
  for (const [key, value] of Object.entries(config.extraAuthorizeParams)) url.searchParams.set(key, value);
  return url.toString();
}

/** The account named by an OIDC id_token. The token came straight from the
 *  provider's token endpoint over TLS, so reading its claims needs no signature
 *  check (OIDC Core §3.1.3.7). */
export function identityFromIdToken(idToken: string | undefined): { id: string; email: string } | null {
  if (!idToken) return null;
  const payload = idToken.split(".")[1];
  if (!payload) return null;
  try {
    const claims = JSON.parse(new TextDecoder().decode(b64urlDecode(payload)));
    const email = String(claims.email ?? claims.preferred_username ?? "").toLowerCase();
    return claims.sub && email ? { id: String(claims.sub), email } : null;
  } catch {
    return null;
  }
}

// ─── Event windows ───────────────────────────────────────────

const MAX_WINDOW_MS = 48 * 3_600_000;

/** Validates the client's window: real dates, ordered, and no longer than two
 *  days, so one call can never page through a whole calendar. */
export function parseWindow(from: unknown, to: unknown): { from: Date; to: Date } | null {
  if (typeof from !== "string" || typeof to !== "string") return null;
  const start = new Date(from);
  const end = new Date(to);
  if (Number.isNaN(start.getTime()) || Number.isNaN(end.getTime())) return null;
  if (end <= start || end.getTime() - start.getTime() > MAX_WINDOW_MS) return null;
  return { from: start, to: end };
}

// ─── Normalisation ───────────────────────────────────────────

function clean(text: unknown, limit: number): string {
  return typeof text === "string" ? text.slice(0, limit) : "";
}

// deno-lint-ignore no-explicit-any
type Json = any;

/** Google Calendar v3 `events.list` item → app event. `null` = not a meeting
 *  the user will attend (all-day, cancelled, declined, or a focus block). */
export function normalizeGoogleEvent(item: Json, account: string): NormalizedEvent | null {
  if (!item?.id || item.status === "cancelled") return null;
  // `date` (not `dateTime`) is an all-day event.
  const start = item.start?.dateTime;
  const end = item.end?.dateTime;
  if (!start || !end) return null;
  if (item.eventType && item.eventType !== "default") return null; // focusTime, outOfOffice, workingLocation
  const attendees: Json[] = Array.isArray(item.attendees) ? item.attendees : [];
  if (attendees.some((a) => a.self && a.responseStatus === "declined")) return null;

  const joinLink = item.hangoutLink ??
    item.conferenceData?.entryPoints?.find((e: Json) => e.uri)?.uri ?? "";
  return {
    id: `google:${item.id}`,
    title: clean(item.summary, 300),
    start: new Date(start).toISOString(),
    end: new Date(end).toISOString(),
    attendees: attendees.slice(0, ATTENDEE_LIMIT).map((a) => ({
      name: clean(a.displayName, 120),
      email: clean(a.email, 200).toLowerCase(),
      self: a.self === true,
    })),
    // The join link goes into `location` so the app recognises Meet/Zoom/Teams.
    location: [clean(item.location, 300), joinLink].filter(Boolean).join(" "),
    notes: clean(item.description, NOTES_LIMIT),
    source: "google",
    account,
  };
}

/** Microsoft Graph `calendarView` item → app event. Requests must send
 *  `Prefer: outlook.timezone="UTC"` so `dateTime` is UTC without an offset. */
export function normalizeGraphEvent(item: Json, account: string): NormalizedEvent | null {
  if (!item?.id || item.isCancelled || item.isAllDay) return null;
  const start = item.start?.dateTime;
  const end = item.end?.dateTime;
  if (!start || !end) return null;
  if (item.responseStatus?.response === "declined") return null;
  // Graph omits the offset; with the UTC preference it is UTC.
  const asUtc = (value: string) => new Date(/[zZ]|[+-]\d\d:\d\d$/.test(value) ? value : `${value}Z`);
  const startDate = asUtc(start);
  const endDate = asUtc(end);
  if (Number.isNaN(startDate.getTime()) || Number.isNaN(endDate.getTime())) return null;

  const me = account.toLowerCase();
  const attendees: Json[] = Array.isArray(item.attendees) ? item.attendees : [];
  const joinLink = item.onlineMeeting?.joinUrl ?? item.onlineMeetingUrl ?? "";
  return {
    id: `microsoft:${item.id}`,
    title: clean(item.subject, 300),
    start: startDate.toISOString(),
    end: endDate.toISOString(),
    attendees: attendees.slice(0, ATTENDEE_LIMIT).map((a) => {
      const email = clean(a.emailAddress?.address, 200).toLowerCase();
      return { name: clean(a.emailAddress?.name, 120), email, self: email === me };
    }),
    location: [clean(item.location?.displayName, 300), joinLink].filter(Boolean).join(" "),
    notes: clean(item.bodyPreview, NOTES_LIMIT),
    source: "microsoft",
    account,
  };
}

/** Keeps meetings still ahead of `now`, soonest first, capped. */
export function upcomingOnly(events: NormalizedEvent[], now: Date, cap = 25): NormalizedEvent[] {
  return events
    .filter((e) => new Date(e.end) > now)
    .sort((a, b) => a.start.localeCompare(b.start))
    .slice(0, cap);
}
