import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import {
  type CalendarProvider,
  decryptToken,
  encryptToken,
  type NormalizedEvent,
  parseWindow,
  upcomingOnly,
} from "../_shared/calendar.ts";
import {
  fetchEvents,
  type ProviderCredentials,
  ReauthRequired,
  refreshAccessToken,
} from "../_shared/calendar-providers.ts";

// Today's meetings from every calendar the user connected. Provider tokens
// stay here: the app sends a time window and gets normalised events back.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const tokenKey = Deno.env.get("CALENDAR_TOKEN_KEY") ?? "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store", ...extra },
  });
}

function credentialsFor(provider: CalendarProvider): ProviderCredentials | null {
  const prefix = provider === "google" ? "GOOGLE_CALENDAR" : "MICROSOFT_CALENDAR";
  const clientId = Deno.env.get(`${prefix}_CLIENT_ID`);
  const clientSecret = Deno.env.get(`${prefix}_CLIENT_SECRET`);
  return clientId && clientSecret ? { clientId, clientSecret } : null;
}

const supabase = createClient(supabaseUrl, serviceKey);

interface Connection {
  id: string;
  provider: CalendarProvider;
  account_email: string;
  refresh_token_encrypted: string;
  status: "active" | "needs_reauth";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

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
  const window = parseWindow(body.from, body.to);
  if (!window) return json({ error: "from/to must be ISO dates, ordered, at most 48 hours apart" }, 400);

  // Each call reaches Google / Microsoft, whose per-user quotas are shared by
  // every app window; the app polls, so a looping client is throttled here.
  const { data: wait } = await supabase.rpc("throttle_user_action", {
    p_user_id: user.id,
    p_action: "calendar-events",
    p_min_interval_seconds: 5,
  });
  if (typeof wait === "number" && wait > 0) {
    return json({ error: "Please wait a moment and try again.", retry_after_seconds: wait }, 429, {
      "Retry-After": String(wait),
    });
  }

  const { data: rows, error } = await supabase
    .from("calendar_connections")
    .select("id, provider, account_email, refresh_token_encrypted, status")
    .eq("user_id", user.id);
  if (error) return json({ error: "Could not load connections" }, 500);
  const connections = (rows ?? []) as Connection[];

  const results = await Promise.all(connections.map((c) => syncOne(c, window)));

  const events: NormalizedEvent[] = results.flatMap((r) => r.events);
  return json({
    events: upcomingOnly(events, new Date()),
    connections: connections.map((c, i) => ({
      id: c.id,
      provider: c.provider,
      account: c.account_email,
      status: results[i].status,
    })),
  });
});

async function syncOne(
  connection: Connection,
  window: { from: Date; to: Date },
): Promise<{ events: NormalizedEvent[]; status: "active" | "needs_reauth" | "error" }> {
  // Already known to be broken: do not hit the provider until the user reconnects.
  if (connection.status === "needs_reauth") return { events: [], status: "needs_reauth" };
  const credentials = credentialsFor(connection.provider);
  if (!credentials || !tokenKey) return { events: [], status: "error" };

  try {
    const refreshToken = await decryptToken(connection.refresh_token_encrypted, tokenKey);
    const { accessToken, rotatedRefreshToken } = await refreshAccessToken(
      connection.provider,
      refreshToken,
      credentials,
    );
    const update: Record<string, string> = { last_synced_at: new Date().toISOString() };
    // Microsoft can rotate the refresh token; losing the new one would lock the user out.
    if (rotatedRefreshToken) update.refresh_token_encrypted = await encryptToken(rotatedRefreshToken, tokenKey);
    await supabase.from("calendar_connections").update(update).eq("id", connection.id);

    const events = await fetchEvents(connection.provider, accessToken, connection.account_email, window);
    return { events, status: "active" };
  } catch (error) {
    if (error instanceof ReauthRequired) {
      await supabase.from("calendar_connections").update({ status: "needs_reauth" }).eq("id", connection.id);
      return { events: [], status: "needs_reauth" };
    }
    // Names the provider only: no token or event text reaches the log.
    console.error(`calendar-events ${connection.provider} failed:`, error instanceof Error ? error.constructor.name : "unknown");
    return { events: [], status: "error" };
  }
}
