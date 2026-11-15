import { cache } from "react";
import { headers } from "next/headers";
import { PATHNAME_HEADER } from "@/lib/supabase/middleware";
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
  /** `idle` means no event-driven traffic in the last 24h, not a failed check. */
  status: "ok" | "degraded" | "down" | "idle" | "stale";
  success_rate: number;
  p95_latency_ms: number | null;
  last_checked_at: string | null;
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
/**
 * Where sign-in should return a signed-out visitor.
 *
 * Only ever an /admin path. The value reaches us through a request header, so
 * it is treated as untrusted: anything that is not a plain /admin path — a
 * scheme, a host, a protocol-relative "//evil.test" — falls back to the panel
 * root rather than becoming an open redirect out of the sign-in page.
 */
async function adminReturnPath(): Promise<string> {
  const fallback = "/admin";
  try {
    const value = (await headers()).get(PATHNAME_HEADER);
    if (!value) return fallback;
    if (!value.startsWith("/admin")) return fallback;
    if (value.startsWith("//") || value.includes("\\")) return fallback;
    return value;
  } catch {
    return fallback;
  }
}

/**
 * The signed-in user, verified locally. The project signs sessions with an
 * asymmetric key, so `getClaims()` checks the JWT against cached public keys
 * instead of a round trip to Supabase Auth on every admin click — the same
 * trust level the database applies to each RPC. Falls back to `getUser()` if
 * local verification is unavailable.
 */
async function verifiedUser(
  supabase: Awaited<ReturnType<typeof createClient>>,
): Promise<{ id: string; email: string } | null> {
  try {
    const { data, error } = await supabase.auth.getClaims();
    if (!error) {
      const claims = data?.claims;
      return claims?.sub
        ? { id: claims.sub, email: typeof claims.email === "string" ? claims.email : "" }
        : null;
    }
  } catch {
    // fall through to the network check
  }
  const {
    data: { user },
  } = await supabase.auth.getUser();
  return user ? { id: user.id, email: user.email ?? "" } : null;
}

export const requireAdmin = cache(async (): Promise<AdminSession> => {
  const supabase = await createClient();
  const user = await verifiedUser(supabase);

  if (!user) redirect(`/sign-in?next=${encodeURIComponent(await adminReturnPath())}`);

  const { data, error } = await supabase
    .from("user_roles")
    .select("role")
    .eq("user_id", user.id)
    .maybeSingle();

  if (error && isMissingFunction(error.code)) {
    throw new AdminNotProvisionedError();
  }
  if (error) {
    console.error("[admin] role lookup failed", {
      code: error.code,
      message: error.message,
    });
    throw new Error("admin_role_load_failed");
  }

  const role = data?.role;
  if (role !== "admin" && role !== "support") {
    // A signed-in non-staff visitor is sent to their own dashboard rather than
    // shown a 403: the redirect reveals nothing about whether this path exists
    // or who is allowed on it.
    redirect("/dashboard");
  }

  return { userId: user.id, email: user.email, role };
});

/**
 * Runs a page's queries alongside the admin check instead of after it.
 *
 * Every admin RPC refuses non-staff callers in Postgres, so starting them early
 * exposes nothing; the session is still awaited first, so a signed-out or
 * non-staff visitor gets the redirect rather than a data error.
 */
export async function withAdmin<T>(load: () => Promise<T>): Promise<[AdminSession, T]> {
  const data = load();
  // Handled below; without this a redirect would leave it unobserved.
  data.catch(() => undefined);
  const session = await requireAdmin();
  return [session, await data];
}

/* ── Readers ──────────────────────────────────────────────────────────────── */

async function rpc<T>(
  name: string,
  args?: Record<string, unknown>,
): Promise<T> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc(name, args ?? {});

  if (error) {
    if (isMissingFunction(error.code)) throw new AdminNotProvisionedError();
    console.error(`[admin] ${name} failed`, {
      code: error.code,
      message: error.message,
      details: error.details,
      hint: error.hint,
    });
    // Name the RPC and Postgres code in the message itself: the console.error
    // above never reaches Sentry, so a bare "admin_data_load_failed" left the
    // issue with nothing to say which of the ~25 readers failed or why.
    throw new Error(`admin_data_load_failed: ${name} (${error.code ?? "no code"}) ${error.message}`);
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

/**
 * Models the product no longer calls. GPT-6 Luna through OpenRouter replaced
 * direct OpenAI vision and every Gemini model on 2026-09-24; their old rows
 * stay in `usage_logs` for billing history but are left out of the admin
 * breakdowns, which are about what runs today.
 */
const RETIRED_MODELS = new Set(["gpt-5.6-luna"]);
const RETIRED_REQUEST_TYPES = new Set([
  "gemini_stream",
  "gemini_generate",
  "gemini_vision",
  "openai_vision",
]);

export function isRetiredModel(row: { provider: string; model: string }) {
  return (
    RETIRED_MODELS.has(row.model) ||
    row.model.startsWith("gemini-") ||
    row.provider === "Google"
  );
}

export async function getAIUsageBreakdown(days = 30) {
  const rows = await rpc<AIUsageBreakdownRow[]>("admin_ai_usage_breakdown", {
    p_days: days,
  });
  return rows.filter((row) => !isRetiredModel(row));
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

/* ── Analytics v2 ─────────────────────────────────────────────────────────── */

/**
 * Shapes returned by the `admin_*_v2` family (20260819120000_admin_analytics_v2).
 *
 * Every window figure arrives with its previous-period twin so the panel can
 * render an honest delta rather than an unanchored number, and cost is carried
 * alongside volume everywhere so revenue and COGS can be shown together.
 */

export type AdminOverviewV2 = {
  window_days: number;
  generated_at: string;
  totals: {
    users: number;
    verified_users: number;
    paying_subscribers: number;
    trialing: number;
    sessions_all_time: number;
    countries: number;
  };
  revenue: {
    mrr_cents: number;
    arr_cents: number;
    arpu_cents: number;
    arppu_cents: number;
    pack_cents: number;
    pack_prev_cents: number;
    pack_orders: number;
  };
  economics: {
    cogs_usd: number;
    cogs_prev_usd: number;
    cogs_monthly_usd: number;
    gross_margin_pct: number | null;
    cost_per_active_usd: number;
    cost_per_session_usd: number;
    credit_burn_ratio: number | null;
  };
  activity: {
    signups: number;
    signups_prev: number;
    active_users: number;
    active_users_prev: number;
    dau: number;
    wau: number;
    mau: number;
    sessions: number;
    sessions_prev: number;
    requests: number;
    requests_prev: number;
    credits: number;
    credits_prev: number;
    audio_minutes: number;
    audio_minutes_prev: number;
    meeting_minutes: number;
    avg_session_minutes: number;
    avg_questions: number;
    p95_latency_ms: number | null;
  };
  risk: {
    past_due: number;
    canceling: number;
    renewing_7d: number;
    near_credit_limit: number;
    unverified: number;
    dormant_paying: number;
    stale_leases: number;
    degraded_components: number;
  };
};

export type FunnelStep = {
  step_key: string;
  label: string;
  users: number;
  sort_order: number;
};

export type ContextCoverage = {
  profiles: number;
  users: number;
  with_resume: number;
  with_job_post: number;
  top_role: string | null;
  top_language: string | null;
};

export type CohortRow = {
  cohort: string;
  size: number;
  w0: number | null;
  w1: number | null;
  w2: number | null;
  w3: number | null;
};

export type HourPoint = {
  hour: number;
  requests: number;
  sessions: number;
  credits: number;
};

export type MeetingTypeRow = {
  meeting_type: string;
  sessions: number;
  users: number;
  total_minutes: number;
  avg_minutes: number;
  avg_questions: number;
};

export type RequestMixRow = {
  request_type: string;
  lane: "transcription" | "streaming" | "generation";
  requests: number;
  users: number;
  credits: number;
  cost_usd: number;
  audio_minutes: number | null;
  avg_latency_ms: number | null;
  tokens: number;
};

export type GeoRow = {
  country_code: string;
  currency: string;
  users: number;
  paying: number;
  mrr_cents: number;
};

export type RevenueByCurrencyRow = {
  currency: string;
  subscribers: number;
  recurring_mrr_cents: number;
  pack_cents: number;
  pack_prev_cents: number;
  pack_orders: number;
};

export type EffectiveUserLimit = {
  user_id: string;
  currency: string;
  plan_cents: number;
  credit_limit: number;
};

export type TopAccountRow = {
  user_id: string;
  email: string;
  full_name: string | null;
  plan_name: string;
  requests: number;
  credits: number;
  cost_usd: number;
  plan_cents: number;
  margin_usd: number;
  last_seen: string;
};

export type StaffUsageRow = {
  user_id: string;
  email: string;
  full_name: string | null;
  role: string;
  requests: number;
  credits: number;
  cost_usd: number;
  audio_minutes: number;
  sessions: number;
  last_seen: string | null;
};

export type RecentSignupRow = {
  signup_channel?: string | null;
  user_id: string;
  email: string;
  full_name: string | null;
  created_at: string;
  verified: boolean;
  country_code: string | null;
  plan_name: string;
  paid: boolean;
  onboarded: boolean;
  requests: number;
  sessions: number;
};

export type ActionRow = {
  key: string;
  label: string;
  detail: string;
  count: number;
  severity: "high" | "medium" | "low";
  href: string;
};

export type FluxLaneRow = {
  lane: string;
  model: string;
  leases: number;
  finalized: number;
  stranded: number;
  reserved_credits: number;
  billed_credits: number;
  drift_pct: number | null;
  billed_minutes: number;
};

export type PromoPerformanceRow = {
  code: string;
  discount_label: string;
  redemptions: number;
  max_redemptions: number | null;
  is_active: boolean;
  valid_until: string | null;
  last_redeemed: string | null;
  revenue_cents: number;
};

export type UsagePointV2 = UsagePoint & {
  active_users: number;
  cogs_usd: number;
};

export function getOverviewV2(days = 30) {
  return rpc<AdminOverviewV2>("admin_overview_v2", { p_days: days });
}

export function getActivationFunnel() {
  return rpc<FunnelStep[]>("admin_activation_funnel");
}

export function getContextCoverage() {
  // A `returns table` RPC with a single row still arrives as an array.
  return rpc<ContextCoverage[]>("admin_context_profile_coverage").then(
    (rows) => rows[0] ?? null,
  );
}

export function getRetentionCohorts(weeks = 12) {
  return rpc<CohortRow[]>("admin_retention_cohorts", { p_weeks: weeks });
}

export function getHourlyActivity(days = 30) {
  return rpc<HourPoint[]>("admin_hourly_activity", { p_days: days });
}

export function getMeetingBreakdown(days = 30) {
  return rpc<MeetingTypeRow[]>("admin_meeting_breakdown", { p_days: days });
}

export async function getRequestMix(days = 30) {
  const rows = await rpc<RequestMixRow[]>("admin_request_mix", { p_days: days });
  return rows.filter((row) => !RETIRED_REQUEST_TYPES.has(row.request_type));
}

export function getGeoBreakdown() {
  return rpc<GeoRow[]>("admin_geo_breakdown");
}

export function getRevenueByCurrency(days = 30) {
  return rpc<RevenueByCurrencyRow[]>("admin_revenue_by_currency", {
    p_days: days,
  });
}

export function getEffectiveUserLimits(userIds: string[]) {
  if (userIds.length === 0) return Promise.resolve<EffectiveUserLimit[]>([]);
  return rpc<EffectiveUserLimit[]>("admin_effective_user_limits", {
    p_users: userIds,
  });
}

export function getNearCreditLimitCount() {
  return rpc<number>("admin_near_credit_limit_count");
}

export function getTopAccounts(days = 30, limit = 8) {
  return rpc<TopAccountRow[]>("admin_top_accounts", {
    p_days: days,
    p_limit: limit,
  });
}

/** What the staff accounts themselves consume; kept out of customer metrics. */
export function getStaffUsage(days = 30) {
  return rpc<StaffUsageRow[]>("admin_staff_usage", { p_days: days });
}

export async function getRecentSignups(limit = 8) {
  try {
    return await rpc<RecentSignupRow[]>("admin_recent_signups_v2", { p_limit: limit });
  } catch (error) {
    // Deploy safely while the acquisition migration is being rolled out.
    if (!(error instanceof AdminNotProvisionedError)) throw error;
    return rpc<RecentSignupRow[]>("admin_recent_signups", { p_limit: limit });
  }
}

export function getActionQueue() {
  return rpc<ActionRow[]>("admin_action_queue");
}

export function getFluxLaneHealth(days = 30) {
  return rpc<FluxLaneRow[]>("admin_flux_lane_health", { p_days: days });
}

export type SttLeaseSummary = {
  leases: number;
  settled: number;
  /** Leases the app never closed; they were charged their full reservation. */
  timed_out: number;
  timed_out_credits: number;
  /** Still open although past their deadline. */
  stuck_open: number;
  reserved_credits: number;
  billed_credits: number;
  drift_pct: number | null;
  /** Most live lanes open at the same moment in the window. */
  peak_open: number;
  peak_at: string | null;
};

export async function getSttLeaseSummary(days = 30) {
  const rows = await rpc<SttLeaseSummary[]>("admin_stt_lease_summary", {
    p_days: days,
  });
  return rows[0] ?? null;
}

export function getPromoPerformance() {
  return rpc<PromoPerformanceRow[]>("admin_promo_performance");
}

export function getUsageSeriesV2(days = 30) {
  return rpc<UsagePointV2[]>("admin_usage_timeseries_v2", { p_days: days });
}

/**
 * Clamp for the `?days=` query param every admin screen accepts. Anything not
 * on the offered scale falls back to 30 rather than being passed through — the
 * RPCs clamp too, but a URL that silently reports a different window than the
 * one highlighted in the picker is its own kind of wrong.
 */
export function parseWindow(
  value: string | undefined,
  allowed = [7, 30, 90],
): number {
  const parsed = Number.parseInt(value ?? "", 10);
  return allowed.includes(parsed) ? parsed : 30;
}

export type AdminUserRowV2 = {
  user_id: string;
  email: string;
  full_name: string | null;
  created_at: string;
  last_sign_in_at: string | null;
  verified: boolean;
  country_code: string | null;
  plan_id: string | null;
  plan_name: string | null;
  plan_cents: number;
  status: string | null;
  cancel_at_period_end: boolean | null;
  current_period_end: string | null;
  credits_used: number;
  credit_limit: number;
  minutes_used: number;
  usage_limit_minutes: number;
  is_staff: boolean;
  lifetime_requests: number;
  lifetime_sessions: number;
  lifetime_cost_usd: number;
  last_active_at: string | null;
  total_count: number;
};

export type UserSort = "recent" | "cost" | "usage" | "active" | "value";

export function listUsersV2(params: {
  search?: string;
  plan?: string;
  status?: string;
  sort?: UserSort;
  limit?: number;
  offset?: number;
}) {
  return rpc<AdminUserRowV2[]>("admin_list_users_v2", {
    p_search: params.search || null,
    p_plan: params.plan || null,
    p_status: params.status || null,
    p_sort: params.sort ?? "recent",
    p_limit: params.limit ?? 25,
    p_offset: params.offset ?? 0,
  });
}

export type UserEconomics = {
  /** Database clock at query time — the timebase every date here shares. */
  generated_at: string;
  lifetime_cost_usd: number;
  plan_cents: number;
  requests: number;
  credits: number;
  audio_minutes: number;
  sessions: number;
  meeting_minutes: number;
  first_seen: string | null;
  last_seen: string | null;
  active_days: number;
  requests_30d: number;
  cost_30d: number;
  has_context_profile: boolean;
  pack_credits: number;
  pack_spend_cents: number;
  lanes: { request_type: string; requests: number; cost_usd: number }[];
};

export function getUserEconomics(userId: string) {
  return rpc<UserEconomics>("admin_user_economics", { p_user: userId });
}

export type UserCreditPack = {
  lot_id: number;
  pack_id: string | null;
  pack_name: string;
  amount_cents: number | null;
  purchased_at: string;
  granted_credits: number;
  remaining_credits: number;
  expired_credits: number;
  revoked_credits: number;
  /** Null for balances bought before the 30-day policy: they never expire. */
  expires_at: string | null;
  status: "active" | "used" | "expired" | "refunded";
};

/** Every Credit Boost purchase on an account, newest first. */
export function getUserCreditPacks(userId: string) {
  return rpc<UserCreditPack[]>("admin_user_credit_packs", { p_user: userId });
}

/* ── Operator incident surface ────────────────────────────────────────────── */

export type ProviderIncident = {
  component: string;
  provider: string;
  model: string;
  error_code: string;
  severity: "critical" | "high" | "medium" | "low";
  headline: string;
  events: number;
  /** Every call to this provider+model in the window, successes included. */
  total_calls: number;
  /** `events` as a percentage of `total_calls`. 100 means a total outage. */
  failure_share: number;
  first_seen: string;
  last_seen: string;
};

/**
 * Recent provider failures, grouped and ranked by what an operator has to do
 * about them rather than by HTTP status. `PROVIDER_OUT_OF_CREDIT` is the one
 * that stops the product and does not clear itself.
 */
export function getProviderIncidents(hours = 24) {
  return rpc<ProviderIncident[]>("admin_provider_incidents", {
    p_hours: hours,
  });
}

export type RateLimitPressureRow = {
  user_id: string;
  email: string;
  plan_id: string;
  burst_rejections: number;
  hourly_rejections: number;
  burst_remaining: number;
  last_rejected_at: string | null;
};

/**
 * Accounts hitting the request budget. Sustained rejections on a paid plan mean
 * the caps are set wrong; a single account generating all of them is an abuse
 * signal. Both need looking at, and neither was visible before.
 */
export function getRateLimitPressure(limit = 20, hours = 24) {
  return rpc<RateLimitPressureRow[]>("admin_rate_limit_pressure", {
    p_limit: limit,
    p_hours: hours,
  });
}

export type UserUsageRow = {
  request_type: string;
  label: string;
  requests: number;
  credits: number;
  tokens_in: number;
  tokens_out: number;
  audio_minutes: number;
  share_percent: number;
  last_used_at: string | null;
};

/** Where one account's credits actually went — the first support question. */
export function getUserUsageBreakdown(userId: string, days = 30) {
  return rpc<UserUsageRow[]>("admin_user_usage_breakdown", {
    p_user: userId,
    p_days: days,
  });
}

export type EditableCreditPack = {
  id: string;
  name: string;
  credits: number;
  price_usd_cents: number;
  is_active: boolean | null;
  sort_order: number | null;
};

/* ── Provider accounts ────────────────────────────────────────────────────── */

export type ProviderBalanceState = "ok" | "low" | "empty" | "unavailable" | "setup_required" | "error";

export type ProviderAccount = {
  provider: string;
  covers: string;
  state: ProviderBalanceState;
  remaining: number | null;
  currency: string | null;
  detail: string;
};

/**
 * What is left in each provider account.
 *
 * Read through the `provider-balances` edge function rather than the database:
 * the figure is live at the provider and the keys that can ask for it exist
 * only in function secrets. Every other number on the health page is derived
 * from traffic that already happened, which can say what has been spent but
 * never what remains — so an account emptying was only ever visible after it
 * had emptied and started failing requests.
 *
 * Never throws. A balance that cannot be read must not take down the page that
 * reports the outage.
 */
// Each provider's billing API takes one to three seconds and both the
// overview and Telemetry read it, so a successful answer is reused briefly.
// Balances move with spend, not by the second; a minute of staleness is fine.
const BALANCE_TTL_MS = 60_000;
const BALANCE_TIMEOUT_MS = 5_000;
let balanceCache: { at: number; accounts: ProviderAccount[] } | null = null;

export async function getProviderBalances(): Promise<ProviderAccount[]> {
  if (balanceCache && Date.now() - balanceCache.at < BALANCE_TTL_MS) {
    return balanceCache.accounts;
  }
  try {
    const supabase = await createClient();
    const { data: { session } } = await supabase.auth.getSession();
    if (!session) return [];

    const { data, error } = await Promise.race([
      supabase.functions.invoke("provider-balances", { body: {} }),
      new Promise<{ data: null; error: Error }>((resolve) =>
        setTimeout(
          () => resolve({ data: null, error: new Error("timed out") }),
          BALANCE_TIMEOUT_MS,
        ),
      ),
    ]);
    if (error) {
      console.error("[admin] provider-balances failed", error.message);
      return [];
    }
    const accounts = (data?.accounts ?? []) as ProviderAccount[];
    if (accounts.length > 0) balanceCache = { at: Date.now(), accounts };
    return accounts;
  } catch (error) {
    console.error("[admin] provider-balances threw", error);
    return [];
  }
}

/** Optional during rollout: existing admin pages keep working before migration. */
export async function getSoftwareAdoption(days = 30, userId?: string) {
  try {
    return await rpc<import("@/lib/software-adoption").SoftwareAdoption>("admin_software_adoption", {
      p_days: days, p_user: userId ?? null,
    });
  } catch (error) {
    if (error instanceof AdminNotProvisionedError) return null;
    throw error;
  }
}
