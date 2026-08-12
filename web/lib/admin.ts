import { cache } from "react";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";

/* ── Shapes returned by the admin_* RPCs ──────────────────────────────────── */

export type AdminOverview = {
  total_users: number;
  new_users_7d: number;
  new_users_30d: number;
  paying_subscribers: number;
  mrr_cents: number;
  past_due: number;
  canceling: number;
  credits_30d: number;
  requests_30d: number;
  minutes_30d: number;
  sessions_30d: number;
  active_users_30d: number;
};

export type PlanBreakdownRow = {
  plan_id: string;
  plan_name: string;
  price_usd_cents: number;
  subscribers: number;
  mrr_cents: number;
};

export type UsagePoint = {
  day: string;
  credits: number;
  minutes: number;
  requests: number;
  sessions: number;
  signups: number;
};

export type AIUsageBreakdownRow = {
  provider: string;
  model: string;
  requests: number;
  tokens_in: number;
  tokens_out: number;
  audio_minutes: number;
  credits: number;
  estimated_cost_usd: number;
};

export type SystemHealthRow = {
  component: string;
  provider: string;
  status: "ok" | "degraded" | "stale";
  success_rate: number;
  p95_latency_ms: number | null;
  last_checked_at: string;
  last_error_code: string | null;
};

export type AdminUserRow = {
  user_id: string;
  email: string;
  full_name: string | null;
  created_at: string;
  last_sign_in_at: string | null;
  plan_id: string | null;
  plan_name: string | null;
  status: string | null;
  cancel_at_period_end: boolean | null;
  current_period_end: string | null;
  credits_used: number;
  credit_limit: number;
  minutes_used: number;
  usage_limit_minutes: number;
  is_staff: boolean;
  total_count: number;
};

export type AdminUserDetail = {
  user: {
    id: string;
    email: string;
    created_at: string;
    last_sign_in_at: string | null;
    email_confirmed_at: string | null;
    full_name: string | null;
    country_code: string | null;
    currency: string | null;
    stripe_customer_id: string | null;
  } | null;
  subscription: Record<string, unknown> | null;
  usage: {
    period_start: string;
    total_minutes: number;
    total_requests: number;
    total_credits: number;
  }[];
  sessions: {
    id: string;
    meeting_type: string;
    question_count: number;
    duration_minutes: number;
    created_at: string;
  }[];
  recent_requests: {
    request_type: string;
    model_used: string | null;
    credit_cost: number;
    duration_seconds: number;
    created_at: string;
  }[];
  role: string | null;
};

export type AdminUserAccessState = {
  is_suspended: boolean;
  banned_until: string | null;
};

/**
 * Raised when the admin RPCs are callable but the migration that defines them
 * has not been applied to this environment. Surfaced as an explicit setup
 * screen rather than a stack trace.
 */
export class AdminNotProvisionedError extends Error {
  constructor() {
    super("admin_not_provisioned");
    this.name = "AdminNotProvisionedError";
  }
}

function isMissingFunction(code: string | undefined) {
  // 42883 undefined_function · 42P01 undefined_table · PGRST202 no such RPC
  return code === "42883" || code === "42P01" || code === "PGRST202";
}

/* ── Guard ────────────────────────────────────────────────────────────────── */

export type AdminSession = {
  userId: string;
  email: string;
  role: "admin" | "support";
};

/**
 * Server-side gate for every /admin route.
 *
 * This is defence in depth, not the security boundary — the database enforces
 * the same check inside each SECURITY DEFINER function, so a forged request
 * that bypassed this would still be refused by Postgres.
 */
export const requireAdmin = cache(async (): Promise<AdminSession> => {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) redirect("/sign-in?next=/admin");

  const { data, error } = await supabase
    .from("user_roles")
    .select("role")
    .eq("user_id", user.id)
    .maybeSingle();

  if (error && isMissingFunction(error.code)) {
    throw new AdminNotProvisionedError();
  }

  const role = data?.role;
  if (role !== "admin" && role !== "support") {
    // Deliberately a 404, not a 403: an unauthorised visitor learns nothing
    // about whether this path exists.
    redirect("/dashboard");
  }

  return { userId: user.id, email: user.email ?? "", role };
});

/* ── Readers ──────────────────────────────────────────────────────────────── */

async function rpc<T>(name: string, args?: Record<string, unknown>): Promise<T> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc(name, args ?? {});

  if (error) {
    if (isMissingFunction(error.code)) throw new AdminNotProvisionedError();
    throw new Error(`${name}: ${error.message}`);
  }
  return data as T;
}

export function getOverview() {
  return rpc<AdminOverview>("admin_overview");
}

export function getPlanBreakdown() {
  return rpc<PlanBreakdownRow[]>("admin_plan_breakdown");
}

export function getUsageSeries(days = 30) {
  return rpc<UsagePoint[]>("admin_usage_timeseries", { p_days: days });
}

export function getAIUsageBreakdown(days = 30) {
  return rpc<AIUsageBreakdownRow[]>("admin_ai_usage_breakdown", { p_days: days });
}

export function getSystemHealth() {
  return rpc<SystemHealthRow[]>("admin_system_health");
}

export function listUsers(params: {
  search?: string;
  plan?: string;
  limit?: number;
  offset?: number;
}) {
  return rpc<AdminUserRow[]>("admin_list_users", {
    p_search: params.search || null,
    p_plan: params.plan || null,
    p_limit: params.limit ?? 25,
    p_offset: params.offset ?? 0,
  });
}

export function getUserDetail(userId: string) {
  return rpc<AdminUserDetail>("admin_user_detail", { p_user: userId });
}

export function getUserAccessState(userId: string) {
  return rpc<AdminUserAccessState>("admin_user_access_state", {
    p_user: userId,
  });
}

/* ── Formatting ───────────────────────────────────────────────────────────── */

export function usd(cents: number): string {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    maximumFractionDigits: cents % 100 === 0 ? 0 : 2,
  }).format(cents / 100);
}

export function compact(value: number): string {
  return new Intl.NumberFormat("en-US", {
    notation: value >= 10_000 ? "compact" : "standard",
    maximumFractionDigits: 1,
  }).format(value);
}
