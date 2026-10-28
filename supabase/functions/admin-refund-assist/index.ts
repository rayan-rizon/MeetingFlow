import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import {
  ASSIST_MODELS,
  assistMessages,
  finalRecommendation,
  isUndeliverable,
  parseAssist,
  renderRefundEmail,
  type AssistContext,
} from "../_shared/refund-assist.ts";

/**
 * Answers refund emails for an admin.
 *
 *   draft: stores the customer's email on the request, has Luna (Haiku if
 *          Luna fails) name the reason, recommend, and draft both replies.
 *   send:  sends the reply the admin approved, and only once the matching
 *          decision exists: a refund for "approve", a decline for "decline".
 *
 * Money moves through `admin-refund` alone; this function never refunds.
 */

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const TRANSACTION = /^(in|pi)_[A-Za-z0-9]+$/;
const TYPE_LABEL: Record<string, string> = { subscription: "new subscription", renewal: "renewal", credit_pack: "credit pack" };

async function askModel(messages: unknown[]): Promise<{ model: string; text: string }> {
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) throw new Error("openrouter_not_configured");
  let lastError: unknown = null;
  for (const model of ASSIST_MODELS) {
    try {
      const response = await fetchWithDeadline("https://openrouter.ai/api/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          model,
          messages,
          max_tokens: 1400,
          temperature: 0.3,
          response_format: { type: "json_object" },
          reasoning: { enabled: false },
        }),
      }, 30_000);
      const data = await response.json();
      const text = data?.choices?.[0]?.message?.content;
      if (!response.ok || typeof text !== "string") throw new Error(`model_${response.status}`);
      parseAssist(text); // invalid JSON falls through to the next model
      return { model, text };
    } catch (error) {
      lastError = error;
      console.error("Refund assist model failed", model, error instanceof Error ? error.message : error);
    }
  }
  throw lastError ?? new Error("model_failed");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization) return json({ error: "Unauthorized" }, 401);
  const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return json({ error: "Unauthorized" }, 401);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: role } = await db.from("user_roles").select("role").eq("user_id", user.id).maybeSingle();
  if (role?.role !== "admin") return json({ error: "Admin access required." }, 403);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid request." }, 400);
  }

  if (body.action === "draft") {
    const message = typeof body.message === "string" ? body.message.slice(0, 5000) : "";
    let requestId = typeof body.request_id === "string" && UUID.test(body.request_id) ? body.request_id : null;
    if (!requestId) {
      if (typeof body.transaction_id !== "string" || !TRANSACTION.test(body.transaction_id)) {
        return json({ error: "Pick a payment first." }, 400);
      }
      const { data, error } = await db.rpc("open_refund_request", {
        p_admin: user.id, p_transaction_id: body.transaction_id, p_message: message,
      });
      if (error) return json({ error: error.message === "purchase_not_found" ? "That payment has no account to reply to." : "Could not open a request for this payment." }, 400);
      requestId = data as string;
    } else if (message) {
      await db.from("refund_requests").update({ customer_message: message }).eq("id", requestId);
    }

    const { data: request } = await db.from("refund_requests")
      .select("id, transaction_id, user_id, customer_message, reason, status").eq("id", requestId).maybeSingle();
    if (!request) return json({ error: "This request no longer exists. Refresh." }, 404);
    if (!["pending", "failed"].includes(request.status)) return json({ error: "This request is already decided." }, 409);

    const [{ data: purchase }, { data: profile }, { data: policy }] = await Promise.all([
      db.from("confirmed_purchases").select("product_id, purchase_type, amount_cents, currency, occurred_at").eq("transaction_id", request.transaction_id).single(),
      db.from("profiles").select("full_name").eq("id", request.user_id).maybeSingle(),
      db.rpc("refund_eligibility", { p_transaction_id: request.transaction_id, p_category: "other" }),
    ]);
    if (!purchase || !policy) return json({ error: "Could not load this payment." }, 500);

    const ctx: AssistContext = {
      customerName: profile?.full_name ?? null,
      product: purchase.product_id,
      purchaseType: TYPE_LABEL[purchase.purchase_type] ?? purchase.purchase_type,
      amount: new Intl.NumberFormat("en-US", { style: "currency", currency: purchase.currency }).format(purchase.amount_cents / 100),
      paidAt: new Date(purchase.occurred_at).toUTCString(),
      policy: { rule: policy.rule, verdict: policy.verdict, summary: policy.summary, checks: policy.checks ?? [] },
      message: request.customer_message ?? request.reason ?? "",
    };

    let answer: { model: string; text: string };
    try {
      answer = await askModel(assistMessages(ctx));
    } catch {
      return json({ error: "The AI could not draft a reply right now. Try again in a minute." }, 502);
    }
    const parsed = parseAssist(answer.text);
    const ai = {
      category: parsed.category,
      recommendation: finalRecommendation(ctx.policy.verdict, parsed.recommendation, parsed.category),
      reason: parsed.reason,
      model: answer.model,
      generated_at: new Date().toISOString(),
    };
    const { error: saveError } = await db.from("refund_requests").update({
      category: parsed.category,
      ai,
      email_drafts: { approve: parsed.approve, decline: parsed.decline },
      updated_at: new Date().toISOString(),
    }).eq("id", requestId);
    if (saveError) return json({ error: "The draft could not be saved." }, 500);
    return json({ request_id: requestId, ai });
  }

  if (body.action === "send") {
    const requestId = typeof body.request_id === "string" && UUID.test(body.request_id) ? body.request_id : null;
    const kind = body.kind === "approve" || body.kind === "decline" ? body.kind : null;
    const subject = typeof body.subject === "string" ? body.subject.trim().slice(0, 200) : "";
    const text = typeof body.body === "string" ? body.body.trim().slice(0, 5000) : "";
    if (!requestId || !kind || !subject || !text) return json({ error: "The email needs a subject and a message." }, 400);

    const { data: request } = await db.from("refund_requests")
      .select("id, user_id, status, email_status, transaction_id, amount_cents").eq("id", requestId).maybeSingle();
    if (!request) return json({ error: "This request no longer exists." }, 404);
    if (request.email_status === "sent" || request.email_status === "skipped_demo") return json({ sent: request.email_status === "sent", already: true });
    // The reply must match what actually happened.
    if ((kind === "approve" && request.status !== "refunded") || (kind === "decline" && request.status !== "declined")) {
      return json({ error: kind === "approve" ? "Refund first; the email goes out after Stripe confirms." : "Decline first, then send." }, 409);
    }

    // `profiles.email` mirrors the account email; the Auth admin API is the fallback.
    const { data: profileRow } = await db.from("profiles").select("email").eq("id", request.user_id).maybeSingle();
    let to: string | null | undefined = profileRow?.email;
    if (!to) {
      const { data: account } = await db.auth.admin.getUserById(request.user_id);
      to = account?.user?.email;
    }
    if (!to) return json({ error: "The account has no email address." }, 409);

    const record = (fields: Record<string, unknown>) =>
      db.from("refund_requests").update({ email_kind: kind, email_subject: subject, email_body: text, updated_at: new Date().toISOString(), ...fields }).eq("id", requestId);

    if (isUndeliverable(to)) {
      await record({ email_status: "skipped_demo", email_sent_at: new Date().toISOString(), email_error: null });
      return json({ sent: false, demo: true });
    }

    const apiKey = Deno.env.get("RESEND_API_KEY");
    const from = Deno.env.get("RESEND_FROM_EMAIL");
    if (!apiKey || !from) return json({ error: "Email sending is not configured." }, 503);
    const { data: purchase } = await db.from("confirmed_purchases")
      .select("product_id, purchase_type, amount_cents, currency, occurred_at").eq("transaction_id", request.transaction_id).single();
    if (!purchase) return json({ error: "Could not load this payment." }, 500);
    const { data: name } = purchase.purchase_type === "credit_pack"
      ? await db.from("credit_packs").select("name").eq("id", purchase.product_id).maybeSingle()
      : await db.from("subscription_plans").select("name").eq("id", purchase.product_id).maybeSingle();
    const money = (cents: number) => new Intl.NumberFormat("en-US", { style: "currency", currency: purchase.currency }).format(cents / 100);
    const email = renderRefundEmail({ subject, body: text }, kind, {
      product: name?.name ?? purchase.product_id,
      amountPaid: money(purchase.amount_cents),
      refunded: request.amount_cents ? money(request.amount_cents) : null,
      paidAt: new Date(purchase.occurred_at).toLocaleDateString("en-US", { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" }),
    });
    try {
      const response = await fetchWithDeadline("https://api.resend.com/emails", {
        method: "POST",
        headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json", "Idempotency-Key": `refund-email/${requestId}` },
        body: JSON.stringify({ from, to: [to], reply_to: "support@meetingflowapp.com", ...email }),
      }, 15_000);
      const result = await response.json().catch(() => ({}));
      if (!response.ok) {
        await record({ email_status: "failed", email_error: `Resend HTTP ${response.status}` });
        return json({ error: "The email could not be sent. Try again." }, 502);
      }
      await record({ email_status: "sent", email_id: result?.id ?? null, email_error: null, email_sent_at: new Date().toISOString() });
      return json({ sent: true });
    } catch {
      await record({ email_status: "failed", email_error: "Resend timed out" });
      return json({ error: "The email service did not answer. Try again." }, 502);
    }
  }

  if (body.action === "test") {
    // A preview for the admin: the saved draft, marked [Test], to any address.
    // It records nothing on the request and never counts as the reply.
    const requestId = typeof body.request_id === "string" && UUID.test(body.request_id) ? body.request_id : null;
    const kind = body.kind === "decline" ? "decline" : "approve";
    const to = typeof body.to === "string" ? body.to.trim().toLowerCase() : "";
    if (!requestId || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to) || to.length > 254) return json({ error: "Enter a valid email address." }, 400);
    if (isUndeliverable(to)) return json({ error: "That address cannot receive email." }, 400);

    const { data: request } = await db.from("refund_requests")
      .select("transaction_id, amount_cents, email_drafts").eq("id", requestId).maybeSingle();
    const draft = request?.email_drafts?.[kind];
    if (!draft?.subject || !draft?.body) return json({ error: "Draft a reply first." }, 409);
    const { data: purchase } = await db.from("confirmed_purchases")
      .select("product_id, purchase_type, amount_cents, currency, occurred_at").eq("transaction_id", request.transaction_id).single();
    if (!purchase) return json({ error: "Could not load this payment." }, 500);
    const { data: name } = purchase.purchase_type === "credit_pack"
      ? await db.from("credit_packs").select("name").eq("id", purchase.product_id).maybeSingle()
      : await db.from("subscription_plans").select("name").eq("id", purchase.product_id).maybeSingle();
    const money = (cents: number) => new Intl.NumberFormat("en-US", { style: "currency", currency: purchase.currency }).format(cents / 100);
    const email = renderRefundEmail({ subject: draft.subject, body: draft.body }, kind, {
      product: name?.name ?? purchase.product_id,
      amountPaid: money(purchase.amount_cents),
      refunded: money(request.amount_cents ?? purchase.amount_cents),
      paidAt: new Date(purchase.occurred_at).toLocaleDateString("en-US", { year: "numeric", month: "long", day: "numeric", timeZone: "UTC" }),
    });

    const apiKey = Deno.env.get("RESEND_API_KEY");
    const from = Deno.env.get("RESEND_FROM_EMAIL");
    if (!apiKey || !from) return json({ error: "Email sending is not configured." }, 503);
    try {
      const response = await fetchWithDeadline("https://api.resend.com/emails", {
        method: "POST",
        headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
        body: JSON.stringify({ from, to: [to], reply_to: "support@meetingflowapp.com", ...email, subject: `[Test] ${email.subject}` }),
      }, 15_000);
      if (!response.ok) {
        console.error("Refund test email failed", response.status, await response.text());
        return json({ error: `The email service refused it (HTTP ${response.status}).` }, 502);
      }
      return json({ sent: true });
    } catch {
      return json({ error: "The email service did not answer. Try again." }, 502);
    }
  }

  return json({ error: "Unsupported action." }, 400);
});
