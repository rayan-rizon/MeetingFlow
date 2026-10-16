import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { readProviderBalances } from "./balances.ts";

// What is left in each provider account, read live.
//
// The admin panel could already say "a provider has run out" — after it had,
// from the failures it caused. There was nothing anywhere that answered the
// question an operator actually needs answered, which is "what do I need to top
// up, and how long do I have". Spend was visible; the balance behind it was not.
//
// Provider keys live only in edge function secrets, so the balance has to be
// read here rather than from the browser or a server component.

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
};

function json(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Unauthorized" }, 401);

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: userError } = await callerClient.auth.getUser();
  if (userError || !user) return json({ error: "Unauthorized" }, 401);

  // Balances describe the business, not the caller. Staff only, checked with
  // the service key so the answer cannot depend on the caller's own RLS view.
  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: roleRow } = await adminClient
    .from("user_roles")
    .select("role")
    .eq("user_id", user.id)
    .maybeSingle();
  if (roleRow?.role !== "admin") return json({ error: "Admin access required" }, 403);

  // The relay records a Soniox refusal for credit as PROVIDER_OUT_OF_CREDIT;
  // A recent refusal remains useful if the organization balance cannot be read. A
  // successful stream after it means someone topped up.
  const { data: lastSoniox } = await adminClient
    .from("provider_health_events")
    .select("status,error_code,created_at")
    .eq("provider", "Soniox")
    .gte("created_at", new Date(Date.now() - 6 * 3600_000).toISOString())
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  const accounts = await readProviderBalances({
    openRouterKey: Deno.env.get("OPENROUTER_API_KEY") || "",
    deepgramKey: Deno.env.get("DEEPGRAM_API_KEY") || "",
    sonioxKey: Deno.env.get("SONIOX_API_KEY") || "",
    sonioxOrgKey: Deno.env.get("SONIOX_ORG_API_KEY") || "",
  }, {
    sonioxOutOfCreditAt: lastSoniox?.error_code === "PROVIDER_OUT_OF_CREDIT"
      ? lastSoniox.created_at
      : null,
  });

  return new Response(JSON.stringify({ accounts, checked_at: new Date().toISOString() }), {
    headers: {
      ...corsHeaders,
      // Providers rate-limit their own management APIs, and the panel is a
      // dashboard people leave open and refresh. A minute is short enough that
      // a top-up shows up promptly and long enough to keep this cheap.
      "Cache-Control": "private, max-age=60",
    },
  });
});
