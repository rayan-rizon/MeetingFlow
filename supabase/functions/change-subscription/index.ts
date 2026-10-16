import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
import {
  deferredPlanChange,
  scheduleOwner,
  scheduleParameters,
} from "../_shared/subscription-changes.ts";
import { subscriptionPeriod } from "../_shared/stripe-subscription.ts";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};
const json = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), { status, headers });
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  try {
    const token = req.headers.get("Authorization")?.replace(/^Bearer /, "");
    if (!token) {
      return json({ error: "Sign in to manage your subscription." }, 401);
    }
    const db = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    );
    const { data: { user }, error: authError } = await db.auth.getUser(token);
    if (authError || !user) {
      return json({ error: "Sign in to manage your subscription." }, 401);
    }
    const body = await req.json();
    if (body.expected_user_id && body.expected_user_id !== user.id) return json({error:"Sign in to the account you use in the app before changing billing."},403);
    if (!["preview", "schedule", "undo", "cancel"].includes(body.action)) {
      return json({ error: "Unknown billing action." }, 400);
    }
    const { data: row, error: rowError } = await db.from("user_subscriptions")
      .select("stripe_subscription_id,stripe_customer_id").eq(
        "user_id",
        user.id,
      ).single();
    if (rowError || !row?.stripe_subscription_id) {
      return json({ error: "There is no subscription to change." }, 404);
    }
    async function stripe(
      path: string,
      params?: Record<string, string>,
      key?: string,
    ): Promise<any> {
      const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, {
        method: params ? "POST" : "GET",
        headers: {
          Authorization: `Bearer ${Deno.env.get("STRIPE_SECRET_KEY")!}`,
          "Stripe-Version": Deno.env.get("STRIPE_API_VERSION") ||
            "2026-02-25.clover",
          ...(params
            ? { "Content-Type": "application/x-www-form-urlencoded" }
            : {}),
          ...(key ? { "Idempotency-Key": key } : {}),
        },
        ...(params ? { body: new URLSearchParams(params) } : {}),
      }, 15000);
      const data = await res.json();
      if (!res.ok) {
        throw new Error(
          "Stripe could not confirm the change. Refresh this page before trying again.",
        );
      }
      return data;
    }
    const sub = await stripe(`/subscriptions/${row.stripe_subscription_id}`);
    if (
      sub.customer !== row.stripe_customer_id ||
      !["active", "trialing", "past_due"].includes(sub.status)
    ) return json({ error: "There is no active subscription to change." }, 409);
    if (sub.items?.data?.length !== 1 || sub.items.data[0].quantity !== 1) {
      return json(
        { error: "Contact support to change this subscription." },
        409,
      );
    }
    const current = sub.items.data[0].price;
    const { data: identity, error: identityError } = await db.from(
      "subscription_plan_prices",
    ).select("plan_id").eq("stripe_price_id", current.id).maybeSingle();
    if (identityError || !identity) {
      return json(
        { error: "This subscription is not a Meeting Flow plan." },
        409,
      );
    }
    const { data: plans, error: plansError } = await db.from(
      "subscription_plans",
    ).select(
      "id,name,credit_limit,is_active,price_usd_cents,price_usd_annual_cents,stripe_price_id_usd,stripe_price_id_usd_annual",
    );
    if (plansError || !plans) {
      throw new Error("Could not load the plan catalogue.");
    }
    const currentPlan = plans.find((p: any) => p.id === identity.plan_id);
    if (!currentPlan) throw new Error("Could not identify the current plan.");
    const period = subscriptionPeriod(sub);
    const schedule = sub.schedule
      ? await stripe(
        `/subscription_schedules/${
          typeof sub.schedule === "string" ? sub.schedule : sub.schedule.id
        }`,
      )
      : null;
    const owned = schedule?.metadata?.app === scheduleOwner;
    const pending = schedule?.phases?.find((p: any) =>
      p.start_date >= (Date.parse(period.current_period_end!) / 1000)
    );
    const pendingPrice = pending?.items?.[0]?.price;
    const pendingId = typeof pendingPrice === "string"
      ? pendingPrice
      : pendingPrice?.id;
    const pendingPlan = plans.find((p: any) =>
      [p.stripe_price_id_usd, p.stripe_price_id_usd_annual].includes(pendingId)
    );
    let target: any = null, targetPlan: any = null;
    if (body.plan_id) {
      targetPlan = plans.find((p: any) =>
        p.id === body.plan_id && p.is_active && p.id !== "free"
      );
      if (!targetPlan || !["monthly", "annual"].includes(body.interval)) {
        return json({ error: "Choose an available paid plan." }, 400);
      }
      target = await stripe(
        `/prices/${
          body.interval === "annual"
            ? targetPlan.stripe_price_id_usd_annual
            : targetPlan.stripe_price_id_usd
        }`,
      );
      const expected = body.interval === "annual"
        ? targetPlan.price_usd_annual_cents
        : targetPlan.price_usd_cents;
      if (
        !target.active || target.currency !== current.currency ||
        target.unit_amount !== expected ||
        target.recurring?.interval !==
          (body.interval === "annual" ? "year" : "month") ||
        target.recurring?.interval_count !== 1
      ) {
        return json({
          error: "This plan price changed. Refresh Billing before continuing.",
        }, 409);
      }
    }
    const canSchedule = !!target && current.id !== target.id &&
      deferredPlanChange(
        current,
        target,
        currentPlan.credit_limit,
        targetPlan.credit_limit,
      ) && sub.status === "active" && !sub.cancel_at_period_end && !schedule;
    // A confirmation is valid only for the exact provider and catalogue state
    // the user reviewed. Amount, period rollover and pending changes invalidate it.
    const version = JSON.stringify([
      sub.id,
      current.id,
      period.current_period_end,
      sub.cancel_at_period_end,
      schedule?.id,
      pendingId,
      target?.id,
      target?.unit_amount,
    ]);
    if (body.action === "preview") {
      return json({
        version,
        current_plan: currentPlan.name,
        current_amount: current.unit_amount,
        current_interval: current.recurring?.interval,
        ends_at: period.current_period_end,
        cancelling: !!sub.cancel_at_period_end,
        has_schedule: !!schedule,
        can_undo: !!owned,
        pending_plan: pendingPlan?.name ??
          (schedule ? "Scheduled plan change" : null),
        target_plan: targetPlan?.name,
        target_amount: target?.unit_amount,
        target_interval: target?.recurring?.interval,
        can_schedule: canSchedule,
      });
    }
    if (body.version !== version) {
      return json({
        error:
          "Your subscription changed. Refresh this page and review it again.",
      }, 409);
    }
    if (!/^[0-9a-f-]{36}$/i.test(body.request_id ?? "")) {
      return json({ error: "Refresh this page before confirming." }, 400);
    }
    const { data: wait, error: throttleError } = await db.rpc(
      "throttle_user_action",
      {
        p_user_id: user.id,
        p_action: "change-subscription",
        p_min_interval_seconds: 3,
      },
    );
    if (throttleError) {
      throw new Error("Billing is temporarily unavailable. Try again shortly.");
    }
    if (typeof wait === "number" && wait > 0) {
      return json({
        error: "Please wait a moment and refresh before trying again.",
      }, 429);
    }
    if (body.action === "schedule") {
      if (!canSchedule) {
        return json({
          error:
            "This change cannot be scheduled. Review your subscription in Billing.",
        }, 409);
      }
      // Stripe itself serializes schedule attachment: concurrent requests cannot
      // attach two schedules to one subscription. Retries share idempotency keys.
      const key = `mf-change-${sub.id}-${body.request_id}`;
      const created = await stripe("/subscription_schedules", {
        from_subscription: sub.id,
      }, `${key}-create`);
      try {
        await stripe(
          `/subscription_schedules/${created.id}`,
          scheduleParameters(sub, created, target),
          `${key}-configure`,
        );
      } catch (error) {
        // A timeout can follow a successful write. Read before deciding whether
        // to clean up a newly attached schedule that has no future phase.
        const actual = await stripe(`/subscription_schedules/${created.id}`);
        const future = actual.phases?.find((p: any) =>
          p.start_date === Date.parse(period.current_period_end!) / 1000
        );
        const actualPrice = future?.items?.[0]?.price;
        if (
          actual.metadata?.app !== scheduleOwner ||
          (typeof actualPrice === "string" ? actualPrice : actualPrice?.id) !==
            target.id
        ) {
          if (actual.phases?.length === 1 && !actual.metadata?.app) {
            await stripe(
              `/subscription_schedules/${created.id}/release`,
              {},
              `${key}-cleanup`,
            );
          }
          throw error;
        }
      }
    } else {
      if (schedule && !owned) {
        return json({
          error: "Contact support before changing this scheduled subscription.",
        }, 409);
      }
      if (body.action === "undo" && !owned) {
        return json({ error: "There is no pending plan change to undo." }, 409);
      }
      if (owned) {
        await stripe(
          `/subscription_schedules/${schedule.id}/release`,
          {},
          `mf-release-${schedule.id}`,
        );
      }
      if (body.action === "cancel") {
        await stripe(`/subscriptions/${sub.id}`, {
          cancel_at_period_end: "true",
        }, `mf-cancel-${sub.id}-${body.request_id}`);
      }
    }
    return json({ success: true });
  } catch (error) {
    console.error("Subscription change failed:", String(error));
    return json({
      error: error instanceof Error
        ? error.message
        : "The change could not be confirmed. Refresh and try again.",
    }, 502);
  }
});
