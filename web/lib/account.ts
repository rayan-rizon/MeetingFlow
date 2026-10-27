import type { ServiceNotice } from "@/components/app/account-notices";
import { cache } from "react";
import { cookies } from "next/headers";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";
import { requireSupabaseData } from "@/lib/supabase/result";
import { AccountUnavailableError, isAuthOutage, isDataOutage } from "@/lib/service-outage";

export type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  price_usd_annual_cents?: number | null;
  credit_limit: number;
  usage_limit_minutes: number;
  max_rpm: number | null;
  max_languages: number | null;
  max_history_sessions: number | null;
  max_profiles: number | null;
  allowed_models: string[] | null;
  features: Record<string, boolean> | null;
  is_active: boolean | null;
};

export type Subscription = {
  plan_id: string;
  status: string | null;
  current_period_start: string | null;
  current_period_end: string | null;
  cancel_at_period_end: boolean | null;
};

export type UsageSummary = {
  period_start: string | null;
  total_minutes: number | null;
  total_requests: number | null;
  total_credits: number | null;
};

/** Row from `get_my_credit_status()` — what the server will actually enforce. */
export type CreditStatus = {
  plan_id: string;
  subscription_status: string | null;
  in_payment_grace: boolean;
  grace_ends_at: string | null;
  period_start: string;
  resets_at: string;
  credit_limit: number;
  credits_used: number;
  allowance_remaining: number | null;
  pack_credits: number;
  overdraft_credits: number;
  overdraft_limit: number;
  total_available: number | null;
  is_exhausted: boolean;
  /** Absent before the 30-day Boost policy. NULL when no pack credit expires. */
  pack_next_expiry?: string | null;
  pack_next_expiry_credits?: number | null;
  /** Credit Boost packs are sold to paid plans only. */
  can_buy_packs?: boolean;
};

export type SessionRow = {
  id: string;
  meeting_type: string | null;
  question_count: number | null;
  duration_minutes: number | null;
  started_at: string | null;
  ended_at: string | null;
  created_at: string | null;
  summary: string | null;
};

export type AccountSnapshot = {
  user: User;
  plan: Plan | null;
  plans: Plan[];
  subscription: Subscription | null;
  usage: UsageSummary | null;
  isAdmin: boolean;
  /** Always USD: BDT pricing was retired on 2026-09-27. */
  currency: "USD";
  packCredits: number;
  /** Null only against a database that predates `get_my_credit_status`. */
  credit: CreditStatus | null;
  /** Features currently failing for everyone (`get_service_status`). */
  serviceStatus: ServiceNotice[] | null;
};

/**
 * `cache()` dedupes this within a single render pass, so the layout and the
 * page it wraps share one round trip instead of two.
 */
export const getAccountSnapshot = cache(
  async (): Promise<AccountSnapshot | null> => {
    const supabase = await createClient();
    let {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();
    // Development only: `mf-debug-outage=auth` replays what getUser() returns
    // when Auth is unreachable, so the outage page can be checked without
    // taking Supabase down. Never read in production builds.
    if (process.env.NODE_ENV !== "production" && (await cookies()).get("mf-debug-outage")?.value === "auth") {
      user = null;
      authError = Object.assign(new Error("fetch failed"), { name: "AuthRetryableFetchError", status: 0 }) as typeof authError;
    }

    if (!user) {
      if (isAuthOutage(authError)) {
        console.error("[account] auth unavailable", { name: authError?.name, status: authError?.status });
        throw new AccountUnavailableError();
      }
      return null;
    }

    const [
      subscriptionResult,
      usageResult,
      plansResult,
      roleResult,
      packResult,
      creditResult,
      serviceResult,
    ] = await Promise.all([
      supabase
        .from("user_subscriptions")
        .select(
          "plan_id,status,current_period_start,current_period_end,cancel_at_period_end",
        )
        .eq("user_id", user.id)
        .maybeSingle(),
      supabase
        .from("usage_summaries")
        .select("period_start,total_minutes,total_requests,total_credits")
        .eq("user_id", user.id)
        .order("period_start", { ascending: false })
        .limit(1)
        .maybeSingle(),
      supabase
        .from("subscription_plans")
        .select("*")
        .eq("is_active", true)
        .order("sort_order"),
      // Tolerated failure: before the admin migration is applied this table
      // does not exist, and the dashboard must still render.
      supabase
        .from("user_roles")
        .select("role")
        .eq("user_id", user.id)
        .maybeSingle(),
      supabase
        .from("credit_pack_balances")
        .select("available_credits")
        .eq("user_id", user.id)
        .maybeSingle(),
      // The server's effective plan (payment grace included), its monthly
      // window (monthly even on annual billing), and every balance. Reading
      // "the newest usage row" and "the subscription's plan" instead showed
      // last month's usage after a reset and paid limits on a lapsed plan.
      supabase.rpc("get_my_credit_status").maybeSingle<CreditStatus>(),
      // Tolerated failure: an outage notice must never take the dashboard down.
      supabase.rpc("get_service_status"),
    ]);

    // The subscription row is the first read every page needs; if the
    // database itself is unreachable, say so instead of a generic failure.
    if (isDataOutage(subscriptionResult.error)) {
      console.error("[account] database unavailable", { code: subscriptionResult.error?.code });
      throw new AccountUnavailableError();
    }
    const subscriptionData = requireSupabaseData(
      subscriptionResult,
      "load account subscription",
    );
    const usageData = requireSupabaseData(usageResult, "load account usage");
    const plansData = requireSupabaseData(plansResult, "load active plans");
    const packData = requireSupabaseData(
      packResult,
      "load credit-pack balance",
    );

    if (roleResult.error && !isMissingRoleTable(roleResult.error.code)) {
      requireSupabaseData(roleResult, "load account role");
    }

    const currency = "USD" as const;

    const plans = (plansData ?? []) as Plan[];
    const subscription = (subscriptionData ?? null) as Subscription | null;
    if (creditResult.error) {
      console.error("get_my_credit_status failed:", creditResult.error.message);
    }
    const credit = creditResult.error ? null : (creditResult.data ?? null);
    if (serviceResult.error) {
      console.error("get_service_status failed:", serviceResult.error.message);
    }
    const planId = credit?.plan_id ?? subscription?.plan_id ?? "free";

    let usage = (usageData ?? null) as UsageSummary | null;
    if (credit) {
      const windowUsage = requireSupabaseData(
        await supabase
          .from("usage_summaries")
          .select("period_start,total_minutes,total_requests,total_credits")
          .eq("user_id", user.id)
          .eq("period_start", credit.period_start)
          .maybeSingle(),
        "load current-window usage",
      ) as UsageSummary | null;
      usage = {
        period_start: credit.period_start,
        total_minutes: windowUsage?.total_minutes ?? 0,
        total_requests: windowUsage?.total_requests ?? 0,
        total_credits: credit.credits_used,
      };
    }

    return {
      user,
      plans,
      plan: plans.find((p) => p.id === planId) ?? null,
      subscription,
      usage,
      isAdmin: roleResult.data?.role === "admin",
      currency,
      packCredits: Number(
        credit?.pack_credits ?? packData?.available_credits ?? 0,
      ),
      credit,
      serviceStatus: serviceResult.error
        ? null
        : ((serviceResult.data ?? []) as ServiceNotice[]),
    };
  },
);

function isMissingRoleTable(code: string | undefined) {
  return code === "42P01" || code === "PGRST205";
}

/* ── Display helpers ──────────────────────────────────────────────────────── */

export function displayName(user: User): string {
  const meta = user.user_metadata as { full_name?: string; name?: string };
  return meta?.full_name || meta?.name || user.email?.split("@")[0] || "there";
}

export function initialsFor(user: User): string {
  const name = displayName(user).trim();
  const parts = name.split(/\s+/).filter(Boolean);
  if (parts.length >= 2) {
    return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
  }
  return name.slice(0, 2).toUpperCase() || "MF";
}

export function formatUsd(cents: number): string {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: cents % 100 === 0 ? 0 : 2,
  }).format(cents / 100);
}

/** Whether this account may buy a Credit Boost pack (paid plans only). */
export function canBuyCreditPacks(credit: CreditStatus | null, plan: Plan | null): boolean {
  if (credit?.can_buy_packs !== undefined) return credit.can_buy_packs;
  return credit ? credit.plan_id !== "free" : (plan?.price_usd_cents ?? 0) > 0;
}

/** Short line about when pack credits run out, for the balance figure. */
export function packExpiryHint(credit: CreditStatus | null, packCredits: number): string {
  if (credit?.pack_next_expiry) {
    const credits = Math.round(credit.pack_next_expiry_credits ?? 0).toLocaleString();
    return `${credits} expire ${formatDate(credit.pack_next_expiry)}`;
  }
  if (packCredits > 0) return "Never expire";
  return "Valid 30 days";
}

export function formatDate(value: string | null | undefined): string {
  if (!value) return "—";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "—";
  return date.toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
}

export function formatRelative(value: string | null | undefined): string {
  if (!value) return "—";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "—";

  const diffMs = Date.now() - date.getTime();
  const minutes = Math.round(diffMs / 60000);
  if (minutes < 1) return "just now";
  if (minutes < 60) return `${minutes}m ago`;

  const hours = Math.round(minutes / 60);
  if (hours < 24) return `${hours}h ago`;

  const days = Math.round(hours / 24);
  if (days < 30) return `${days}d ago`;

  return formatDate(value);
}

/** Status text → the tone used by StatusPill, so it is consistent everywhere. */
export function subscriptionTone(
  status: string | null | undefined,
): "ok" | "warn" | "danger" | "neutral" {
  switch (status) {
    case "active":
    case "trialing":
      return "ok";
    case "past_due":
    case "incomplete":
      return "warn";
    case "canceled":
      return "danger";
    default:
      return "neutral";
  }
}

/**
 * Re-exported from `@/lib/plans`, which is the one module both the marketing
 * site and the dashboard can import. Keeping the definition there rather than
 * here is what stops the figure drifting between the pricing page and the
 * usage gauge, as it previously did.
 */

/**
 * Asks the server to reconcile this account with Stripe now, for the moment a
 * visitor lands back from checkout or the billing portal. The webhook usually
 * wins that race, but when it is a few seconds late the page would otherwise
 * render the old plan. Best effort: a failure just renders what is stored.
 */
export async function syncSubscriptionWithStripe(): Promise<void> {
  const supabase = await createClient();
  const {
    data: { session },
  } = await supabase.auth.getSession();
  if (!session?.access_token) return;
  const { appConfig } = await import("@/lib/config");
  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 8000);
    await fetch(`${appConfig.supabaseUrl}/functions/v1/sync-subscription`, {
      method: "POST",
      headers: { Authorization: `Bearer ${session.access_token}` },
      signal: controller.signal,
      cache: "no-store",
    }).finally(() => clearTimeout(timer));
  } catch {
    // Rendering the stored state is the fallback.
  }
}
