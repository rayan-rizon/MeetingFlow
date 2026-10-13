import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { secretsMatch } from "../_shared/secret-compare.ts";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { googlePurchase, metaPurchase } from "./payload.ts";
import type { ConfirmedPurchase } from "../stripe-webhook/purchase.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  if (
    !(await secretsMatch(
      req.headers.get("x-worker-secret"),
      Deno.env.get("LIFECYCLE_EMAIL_WORKER_SECRET") ?? "",
    ))
  ) {
    return new Response("Unauthorized", { status: 401 });
  }
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { data: jobs, error } = await db.rpc("claim_purchase_events");
  if (error) return new Response("Queue unavailable", { status: 500 });
  let sent = 0, suppressed = 0, pending = 0;
  for (const job of jobs ?? []) {
    const update = async (values: Record<string, unknown>) => {
      const { error } = await db.from("purchase_event_outbox").update(values)
        .eq("transaction_id", job.transaction_id).eq(
          "destination",
          job.destination,
        )
        .eq("status", "sending").eq("lease_token", job.lease_token);
      if (error) throw new Error("Queue update failed");
    };
    try {
      const { data: p, error: purchaseError } = await db.from(
        "confirmed_purchases",
      ).select("*")
        .eq("transaction_id", job.transaction_id).single();
      if (purchaseError) throw new Error("Purchase lookup failed");
      const { data: pref, error: prefError } = p.user_id
        ? await db.from("purchase_tracking_preferences").select(
          "analytics,marketing",
        ).eq("user_id", p.user_id).maybeSingle()
        : { data: null, error: null };
      if (prefError) throw new Error("Consent lookup failed");
      const allowed = job.destination === "ga4"
        ? pref?.analytics
        : pref?.marketing;
      if (
        !allowed ||
        Date.now() - new Date(p.occurred_at).getTime() >= 72 * 3600000
      ) {
        await update({
          status: "suppressed",
          identifiers: {},
          last_error: allowed ? "Event expired" : "Consent withdrawn",
        });
        suppressed++;
        continue;
      }
      let url: string, body: unknown;
      if (job.destination === "ga4") {
        const secret = Deno.env.get("GA4_MEASUREMENT_PROTOCOL_SECRET");
        if (!secret) throw new Error("GA4 credential unavailable");
        url =
          `https://www.google-analytics.com/mp/collect?measurement_id=G-L4SSHM8MDM&api_secret=${
            encodeURIComponent(secret)
          }`;
        body = googlePurchase(
          p as ConfirmedPurchase,
          job.identifiers,
          job.consent_at,
        );
      } else {
        const token = Deno.env.get("META_CONVERSIONS_API_TOKEN");
        if (!token) throw new Error("Meta credential unavailable");
        url = "https://graph.facebook.com/v24.0/1638555397616853/events";
        body = {
          ...metaPurchase(p as ConfirmedPurchase, job.identifiers),
          access_token: token,
        };
      }
      const response = await fetchWithDeadline(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      }, 10000);
      if (!response.ok) throw new Error(`Provider HTTP ${response.status}`);
      if (
        job.destination === "meta" &&
        (await response.json()).events_received !== 1
      ) throw new Error("Meta event not accepted");
      await update({
        status: "sent",
        sent_at: new Date().toISOString(),
        last_error: null,
        identifiers: {},
      });
      sent++;
    } catch (caught) {
      // Never log response bodies, identifiers, API URLs or credentials.
      const message = caught instanceof Error &&
          /^(GA4 credential unavailable|Meta credential unavailable|Provider HTTP \d+|Meta event not accepted|Purchase lookup failed|Consent lookup failed)$/
            .test(caught.message)
        ? caught.message
        : "Delivery failed";
      await update({
        status: job.attempts >= 10 ? "failed" : "pending",
        last_error: message,
        next_attempt_at: new Date(
          Date.now() + Math.min(3600000, 60000 * 2 ** job.attempts),
        ).toISOString(),
      });
      pending++;
    }
  }
  return Response.json({ sent, suppressed, pending });
});
