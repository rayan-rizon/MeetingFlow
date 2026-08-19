import { cache } from "react";
import type { User } from "@supabase/supabase-js";
import { createClient } from "@/lib/supabase/server";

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

    const [subscriptionResult, usageResult, plansResult, roleResult, profileResult, packResult] =
      await Promise.all([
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
        supabase.from("profiles").select("currency").eq("id", user.id).maybeSingle(),
        supabase.from("credit_pack_balances").select("available_credits").eq("user_id", user.id).maybeSingle(),
      ]);

    const plans = (plansResult.data ?? []) as Plan[];
    const subscription = (subscriptionResult.data ?? null) as Subscription | null;
    const planId = subscription?.plan_id ?? "free";

    return {
      user,
      plans,
      plan: plans.find((p) => p.id === planId) ?? null,
      subscription,
      usage: (usageResult.data ?? null) as UsageSummary | null,
      isAdmin: roleResult.data?.role === "admin",
      currency: profileResult.data?.currency === "BDT" ? "BDT" : "USD",
      packCredits: Number(packResult.data?.available_credits ?? 0),
    };
  },
);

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
 * Credits consumed by one minute of a fully assisted meeting.
 *
 * A credit is a buffered $0.001 of provider cost, and an assisted minute runs
 * two audio lanes plus answer generation, vision and report passes on top. The
 * figure is an estimate and is labelled as one everywhere it surfaces — it
 * exists so the dashboard can answer "how long will this last me" in minutes,
 * which is the unit a customer thinks in, rather than in credits, which is not.
 *
 * It lived as a bare `17` in three separate files; a change in the credit model
 * would previously have had to be found in all of them.
 */
export const CREDITS_PER_ASSISTED_MINUTE = 17;

/** Estimated assisted minutes for a credit balance. `null` means unmetered. */
export function assistedMinutes(credits: number): number | null {
  if (!Number.isFinite(credits)) return null;
  return Math.floor(credits / CREDITS_PER_ASSISTED_MINUTE);
}
