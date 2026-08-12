import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// Mints a short-lived, narrowly-scoped Deepgram key so the macOS app can open a
// WebSocket straight to Deepgram.
//
// Why not relay the audio through this function, as `ai-proxy` does for batch
// STT? Because the whole point of moving to Flux is latency. A relay would put
// a Deno cold start and a second network hop in front of every audio frame *and*
// every transcript frame, on a connection whose value is measured in the
// low hundreds of milliseconds. A temporary key lets the client connect
// directly while the long-lived project key stays server-side.
//
// Required secret: DEEPGRAM_API_KEY (a project key with `keys:write`).
//   supabase secrets set DEEPGRAM_API_KEY=...
//   supabase functions deploy deepgram-token

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const deepgramApiKey = Deno.env.get("DEEPGRAM_API_KEY") || "";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

/// Long enough to cover a meeting that starts right after the fetch, short
/// enough that a leaked key is worthless within the hour.
const TOKEN_TTL_SECONDS = 3600;

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }
  if (!deepgramApiKey) {
    return json({ error: "Deepgram streaming is not configured on this server" }, 501);
  }

  // Authenticate the caller — a temporary key is a billable credential.
  const authHeader = request.headers.get("Authorization") ?? "";
  const accessToken = authHeader.replace(/^Bearer\s+/i, "").trim();
  if (!accessToken) {
    return json({ error: "Missing bearer token" }, 401);
  }

  const supabase = createClient(supabaseUrl, supabaseServiceKey);
  const { data: userData, error: userError } = await supabase.auth.getUser(accessToken);
  if (userError || !userData?.user) {
    return json({ error: "Invalid session" }, 401);
  }
  const userId = userData.user.id;

  // Deepgram scopes temporary keys to a project, so resolve it first.
  const projectsResponse = await fetch("https://api.deepgram.com/v1/projects", {
    headers: { Authorization: `Token ${deepgramApiKey}` },
  });
  if (!projectsResponse.ok) {
    return json({ error: `Deepgram projects lookup failed (${projectsResponse.status})` }, 502);
  }
  const projects = await projectsResponse.json();
  const projectId = projects?.projects?.[0]?.project_id;
  if (!projectId) {
    return json({ error: "No Deepgram project available" }, 502);
  }

  // `usage:write` is the minimum needed to open a listen socket. Deliberately
  // NOT `keys:write` — a key that can mint more keys is not a temporary key.
  const keyResponse = await fetch(
    `https://api.deepgram.com/v1/projects/${projectId}/keys`,
    {
      method: "POST",
      headers: {
        Authorization: `Token ${deepgramApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        comment: `meetingflow-live-${userId}`,
        scopes: ["usage:write"],
        time_to_live_in_seconds: TOKEN_TTL_SECONDS,
      }),
    },
  );

  if (!keyResponse.ok) {
    const detail = await keyResponse.text();
    return json({ error: `Deepgram key mint failed (${keyResponse.status}): ${detail.slice(0, 200)}` }, 502);
  }

  const key = await keyResponse.json();
  return json(
    { key: key.key, expires_in: TOKEN_TTL_SECONDS },
    200,
  );
});
