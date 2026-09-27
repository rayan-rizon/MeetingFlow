import { cache } from "react";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { currencyForCountry, requestCountry } from "@/lib/region";
import { requireSupabaseData } from "@/lib/supabase/result";

export type Plan = {
  id: string;
  name: string;
  sort_order: number;
  price_usd_cents: number;
  price_bdt_cents: number;
  credit_limit: number;
  credit_limit_bdt: number | null;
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
  currency: "USD" | "BDT";
  packCredits: number;
  /** Null only against a database that predates `get_my_credit_status`. */
  credit: CreditStatus | null;
};

/**
 * `cache()` dedupes this within a single render pass, so the layout and the
 * page it wraps share one round trip instead of two.
 */
export const getAccountSnapshot = cache(
  async (): Promise<AccountSnapshot | null> => {
    const supabase = await createClient();
    const {
      data: { user },
    } = await supabase.auth.getUser();

    if (!user) return null;

    const [
      subscriptionResult,
      usageResult,
      plansResult,
      roleResult,
      profileResult,
      packResult,
      creditResult,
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
        .from("profiles")
        .select("currency,country_code")
        .eq("id", user.id)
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
    ]);

    const subscriptionData = requireSupabaseData(
      subscriptionResult,
      "load account subscription",
    );
    const usageData = requireSupabaseData(usageResult, "load account usage");
    const plansData = requireSupabaseData(plansResult, "load active plans");
    const profileData = requireSupabaseData(
      profileResult,
      "load account profile",
    );
    const packData = requireSupabaseData(
      packResult,
      "load credit-pack balance",
    );

    if (roleResult.error && !isMissingRoleTable(roleResult.error.code)) {
      requireSupabaseData(roleResult, "load account role");
    }

    const currency = await syncProfileRegion(user.id, {
      country: profileData?.country_code ?? null,
      currency: profileData?.currency === "BDT" ? "BDT" : "USD",
    });

    const plans = (plansData ?? []) as Plan[];
    const subscription = (subscriptionData ?? null) as Subscription | null;
    if (creditResult.error) {
      console.error("get_my_credit_status failed:", creditResult.error.message);
    }
    const credit = creditResult.error ? null : (creditResult.data ?? null);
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
    };
  },
);

function isMissingRoleTable(code: string | undefined) {
  return code === "42P01" || code === "PGRST205";
}

/**
 * Enroll a Bangladesh account in the BDT price list and return the currency to
 * price in. Once enrolled, a later VPN or travelling connection must not turn
 * the displayed price back into USD: a desktop app has no trustworthy geo-IP
 * signal of its own and reads this stored, server-owned value.
 *
 * These two columns are the authority: the checkout function reads them rather
 * than believing whatever currency a client asks for, so they have to be
 * written from somewhere the caller cannot influence. That is the geo-IP header
 * the platform stamps on this request — never a value the browser supplied.
 *
 * Both columns default to US/USD at signup, which is why a Bangladeshi user was
 * seeing dollars on the billing page: nothing had ever written the real
 * country, and the only code path that was supposed to was checkout, which they
 * had not reached yet. Resolving it on every dashboard render fixes that
 * without needing a migration or a backfill.
 *
 * Only Vercel's authoritative Bangladesh signal can promote an account to BDT.
 * Every other signal (including unknown) leaves the stored value intact. The
 * checkout function still requires a Bangladesh payment instrument before it
 * grants a local-price purchase, so keeping the display entitlement stable
 * does not remove the payment-side control.
 */
async function syncProfileRegion(
  userId: string,
  stored: { country: string | null; currency: "USD" | "BDT" },
): Promise<"USD" | "BDT"> {
  const country = await requestCountry();
  if (!country || country !== "BD") return stored.currency;

  const currency = currencyForCountry(country);
  if (country === stored.country && currency === stored.currency)
    return currency;

  // Service role, because the two columns are trigger-locked against the
  // `authenticated` role — a user who could write their own `currency` could
  // put themselves on the Bangladesh price list. Without the key configured
  // the write is skipped, and the currency below is still right for display.
  const admin = createAdminClient();
  if (admin) {
    const { error } = await admin
      .from("profiles")
      .update({
        country_code: country,
        currency,
        updated_at: new Date().toISOString(),
      })
      .eq("id", userId);

    // A failed write is not worth failing the page over — the next render
    // retries, and what is returned below is still the correct currency.
    if (error) console.error("Profile region sync failed:", error.message);
  }

  return currency;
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
