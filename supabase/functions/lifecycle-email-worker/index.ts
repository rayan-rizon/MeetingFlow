import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import { secretsMatch } from "../_shared/secret-compare.ts";
import { recordWorkerHealth } from "./health.ts";
import {
  renderLifecycleEmail,
  retryableEmailStatus,
} from "../_shared/lifecycle-email.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }
  const secret = Deno.env.get("LIFECYCLE_EMAIL_WORKER_SECRET") ?? "";
  if (!(await secretsMatch(req.headers.get("x-worker-secret"), secret))) {
    return new Response("Unauthorized", { status: 401 });
  }
  const apiKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("RESEND_FROM_EMAIL");
  if (
    !apiKey || !from ||
    !/^Meeting Flow <[^<>\s]+@meetingflowapp\.com>$/.test(from)
  ) return new Response("Email configuration unavailable", { status: 503 });
  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { error: scanError } = await db.rpc("queue_due_lifecycle_emails");
  if (scanError) {
    await recordWorkerHealth(db, "error", "REMINDER_SCAN_FAILED", true);
    return new Response("Reminder scan failed", { status: 500 });
  }
  const { data: jobs, error } = await db.rpc("claim_lifecycle_emails", {
    p_limit: 10,
  });
  if (error) {
    await recordWorkerHealth(db, "error", "QUEUE_UNAVAILABLE", true);
    return new Response("Queue unavailable", { status: 500 });
  }
  let sent = 0, failed = 0, suppressed = 0;
  for (const job of jobs ?? []) {
    const update = async (values: Record<string, unknown>) => {
      const { error } = await db.from("lifecycle_email_outbox").update(values)
        .eq("id", job.id).eq("lease_token", job.lease_token).eq(
          "status",
          "sending",
        );
      if (error) throw new Error("Queue update failed");
    };
    try {
      let message = job.send_payload;
      if (!message) {
        const { data, error } = await db.auth.admin.getUserById(job.user_id);
        if (error) throw new Error("Recipient lookup failed");
        const email = data.user?.email;
        if (!email || !data.user?.email_confirmed_at) {
          await update({
            status: "suppressed",
            last_error: "No verified recipient",
          });
          suppressed++;
          continue;
        }
        // Reservations may be refunded before the worker runs. Recheck the actual balance.
        if (job.kind === "credits_low" || job.kind === "credits_exhausted") {
          const { data: snapshots, error } = await db.rpc(
            "lifecycle_credit_snapshot",
            { p_user_id: job.user_id },
          );
          if (error || !snapshots?.[0]) {
            throw new Error("Credit snapshot failed");
          }
          const s = snapshots[0];
          if (
            s.credit_limit < 0 ||
            (job.kind === "credits_low" && s.remaining <= 0) ||
            s.remaining >
              (job.kind === "credits_low"
                ? Math.max(1, s.credit_limit * 0.1)
                : 0) ||
            s.period_end !== job.payload.period_end
          ) {
            await update({
              status: "suppressed",
              last_error: "Credit warning no longer applies",
            });
            suppressed++;
            continue;
          }
        }
        if (
          [
            "renewal_upcoming",
            "subscription_ending",
            "trial_ending",
            "payment_grace_ended",
          ].includes(job.kind)
        ) {
          const { data: s, error } = await db.from("user_subscriptions").select(
            "status,cancel_at_period_end,current_period_end",
          ).eq("user_id", job.user_id).maybeSingle();
          if (error) throw new Error("Subscription lookup failed");
          const valid = s && s.current_period_end === job.payload.period_end &&
            (job.kind === "payment_grace_ended"
              ? s.status === "past_due"
              : Date.parse(s.current_period_end) > Date.now() &&
                (job.kind === "trial_ending"
                  ? s.status === "trialing"
                  : s.status === "active" &&
                    s.cancel_at_period_end ===
                      (job.kind === "subscription_ending")));
          if (!valid) {
            await update({
              status: "suppressed",
              last_error: "Reminder no longer applies",
            });
            suppressed++;
            continue;
          }
        }
        if (job.kind === "payment_failed") {
          const { data: s, error } = await db.from("user_subscriptions").select(
            "status",
          ).eq("user_id", job.user_id).maybeSingle();
          if (error) throw new Error("Subscription lookup failed");
          if (s?.status !== "past_due") {
            await update({
              status: "suppressed",
              last_error: "Payment warning no longer applies",
            });
            suppressed++;
            continue;
          }
        }
        message = {
          from,
          to: [email],
          reply_to: "support@meetingflowapp.com",
          ...renderLifecycleEmail(job.kind, job.payload),
        };
        // Persist the exact provider request so retries cannot conflict with idempotency.
        await update({ recipient: email.toLowerCase(), send_payload: message });
      }
      const { data: suppression, error } = await db.from(
        "lifecycle_email_suppressions",
      ).select("email").eq("email", String(message.to[0]).toLowerCase())
        .maybeSingle();
      if (error) throw new Error("Suppression lookup failed");
      if (suppression) {
        await update({
          status: "suppressed",
          last_error: "Recipient suppressed",
        });
        suppressed++;
        continue;
      }
      const response = await fetchWithDeadline(
        "https://api.resend.com/emails",
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${apiKey}`,
            "Content-Type": "application/json",
            "Idempotency-Key": `meeting-flow/${job.id}`,
          },
          body: JSON.stringify(message),
        },
        15000,
      );
      if (!response.ok) {
        await response.text();
        const retry = retryableEmailStatus(response.status);
        await update({
          status: retry ? "pending" : "failed",
          next_attempt_at: new Date(
            Date.now() +
              Math.min(3600000, 60000 * 2 ** Math.min(job.attempts, 6)),
          ).toISOString(),
          last_error: `Resend HTTP ${response.status}`,
        });
        failed++;
        continue;
      }
      const result = await response.json();
      if (typeof result.id !== "string") {
        throw new Error("Provider response missing message ID");
      }
      await update({
        status: "sent",
        resend_email_id: result.id,
        sent_at: new Date().toISOString(),
        last_error: null,
      });
      // Reconcile webhooks which arrived before the send response was recorded.
      const { data: events, error: eventError } = await db.from(
        "lifecycle_email_delivery_events",
      ).select("*").eq("email_id", result.id).order("occurred_at");
      if (eventError) throw new Error("Delivery reconciliation failed");
      for (const e of events ?? []) {
        await db.rpc("record_lifecycle_delivery", {
          p_event_id: e.event_id,
          p_email_id: e.email_id,
          p_type: e.event_type,
          p_at: e.occurred_at,
          p_recipients: e.recipients,
        });
      }
      sent++;
    } catch {
      failed++;
      try {
        await update({
          status: "pending",
          next_attempt_at: new Date(
            Date.now() +
              Math.min(3600000, 60000 * 2 ** Math.min(job.attempts, 6)),
          ).toISOString(),
          last_error: "Email processing failed",
        });
      } catch { /* lease recovery will retry */ }
    }
  }
  await recordWorkerHealth(
    db,
    failed ? "error" : "ok",
    failed ? "EMAIL_PROCESSING_FAILED" : null,
    (jobs?.length ?? 0) > 0,
  );
  return Response.json({ sent, failed, suppressed });
});
