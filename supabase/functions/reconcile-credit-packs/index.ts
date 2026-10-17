import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { secretsMatch } from "../_shared/secret-compare.ts";
import { reconcileTopUp } from "../_shared/credit-pack-purchases.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  if (!await secretsMatch(req.headers.get("x-worker-secret"), Deno.env.get("LIFECYCLE_EMAIL_WORKER_SECRET") ?? "")) {
    return new Response("Unauthorized", { status: 401 });
  }
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: attempts, error } = await db.rpc("claim_credit_pack_reconciliation");
  if (error) return new Response("Recovery queue unavailable", { status: 503 });
  const stripe = async (path: string, method = "GET") => {
    const response = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, { method, headers: {
      Authorization: `Bearer ${Deno.env.get("STRIPE_SECRET_KEY")}`,
      "Stripe-Version": Deno.env.get("STRIPE_API_VERSION") || "2026-02-25.clover",
    } }, 10_000);
    if (!response.ok) throw new Error(`Stripe recovery unavailable (${response.status})`);
    return await response.json();
  };
  let recovered = 0, pending = 0, failed = 0;
  for (const attempt of attempts ?? []) {
    try {
      const result = await reconcileTopUp(db, (path) => stripe(path), (id) => stripe(`/payment_intents/${id}/cancel`, "POST"), attempt);
      if (result.status === "processing") pending++; else recovered++;
      const { error } = await db.from("quick_top_up_attempts").update({ reconcile_error: null })
        .eq("user_id", attempt.user_id).eq("request_id", attempt.request_id);
      if (error) throw new Error("Recovery outcome logging unavailable");
    } catch (error) {
      failed++;
      console.error("Credit pack recovery failed:", error instanceof Error ? error.message : String(error));
      await db.from("quick_top_up_attempts").update({ reconcile_error: "Payment recovery requires another attempt" })
        .eq("user_id", attempt.user_id).eq("request_id", attempt.request_id);
    }
  }
  return Response.json({ recovered, pending, failed }, { status: failed ? 503 : 200 });
});
