import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { readProviderBalances } from "./balances.ts";
import { requireAdmin } from "../_shared/edge-auth.ts";
import { JSON_HEADERS, jsonResponder } from "../_shared/http.ts";

// What is left in each provider account, read live.
//
// The admin panel could already say "a provider has run out" — after it had,
// from the failures it caused. There was nothing anywhere that answered the
// question an operator actually needs answered, which is "what do I need to top
// up, and how long do I have". Spend was visible; the balance behind it was not.
//
// Provider keys live only in edge function secrets, so the balance has to be
// read here rather than from the browser or a server component.

const json = jsonResponder(JSON_HEADERS);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: JSON_HEADERS });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  // Balances describe the business, not the caller. Staff only.
  const staff = await requireAdmin(req, json, "Admin access required");
  if (staff instanceof Response) return staff;
  const { admin } = staff;

  // The relay records a Soniox refusal for credit as PROVIDER_OUT_OF_CREDIT;
  // A recent refusal remains useful if the organization balance cannot be read. A
  // successful stream after it means someone topped up.
  const { data: lastSoniox } = await admin
    .from("provider_health_events")
    .select("status,error_code,created_at")
    .eq("provider", "Soniox")
    .gte("created_at", new Date(Date.now() - 6 * 3600_000).toISOString())
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  // AssemblyAI has no balance endpoint; the relay's own refusals are the signal.
  // Only the newest event counts, so a later successful stream clears it.
  const { data: lastAssemblyAI } = await admin
    .from("provider_health_events")
    .select("status,error_code,created_at")
    .eq("provider", "AssemblyAI")
    .gte("created_at", new Date(Date.now() - 6 * 3600_000).toISOString())
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  const accounts = await readProviderBalances({
    openRouterKey: Deno.env.get("OPENROUTER_API_KEY") || "",
    deepgramKey: Deno.env.get("DEEPGRAM_API_KEY") || "",
    sonioxKey: Deno.env.get("SONIOX_API_KEY") || "",
    sonioxOrgKey: Deno.env.get("SONIOX_ORG_API_KEY") || "",
    assemblyAIKey: Deno.env.get("ASSEMBLYAI_API_KEY") || "",
  }, {
    assemblyAIIncident: lastAssemblyAI?.status === "error"
      ? { code: lastAssemblyAI.error_code, at: lastAssemblyAI.created_at }
      : null,
    sonioxOutOfCreditAt: lastSoniox?.error_code === "PROVIDER_OUT_OF_CREDIT"
      ? lastSoniox.created_at
      : null,
  });

  return new Response(JSON.stringify({ accounts, checked_at: new Date().toISOString() }), {
    headers: {
      ...JSON_HEADERS,
      // Providers rate-limit their own management APIs, and the panel is a
      // dashboard people leave open and refresh. A minute is short enough that
      // a top-up shows up promptly and long enough to keep this cheap.
      "Cache-Control": "private, max-age=60",
    },
  });
});
