import { freeTierRefusalForReason } from "../_shared/free-tier.ts";
import { jsonResponder } from "../_shared/http.ts";

export interface BudgetVerdict {
  allowed: boolean;
  scope: string;
  burstRemaining: number;
  retryAfterSeconds: number;
  shedBackground: boolean;
}

/** Authentication must succeed before passing its verified user ID here. */
export async function admitAIRequest(
  // deno-lint-ignore no-explicit-any
  db: any,
  userId: string,
  requestType: string,
  priority: string,
  profileId: string | null,
  deviceId: string | null,
  capability: string | null,
  headers: Record<string, string>,
): Promise<{ plan: { planId: string; creditsUsed: number; creditsLimit: number }; budget: BudgetVerdict | null } | Response> {
  const json = jsonResponder({ ...headers, "Content-Type": "application/json" });
  const { data, error } = await db.rpc("admit_ai_request", {
    p_user_id: userId, p_request_type: requestType, p_priority: priority,
    p_profile_id: profileId, p_device_id: deviceId, p_capability: capability,
  });
  if (error) {
    if (error.code === "P0003" || /profile limit/i.test(error.message ?? "")) {
      return json({ error: "Saved profile limit reached for your current plan.", upgrade_required: true }, 403);
    }
    console.error("AI admission unavailable", error.code, error.message);
    return json({ error: "Usage accounting unavailable" }, 503);
  }
  if (!data?.plan || typeof data.allowed !== "boolean") return json({ error: "Usage accounting unavailable" }, 503);
  const p = data.plan;
  const b = data.budget;
  const budget = b ? {
    allowed: b.allowed === true, scope: b.scope ?? "unknown",
    burstRemaining: b.burst_remaining ?? 0, retryAfterSeconds: b.retry_after_seconds ?? 1,
    shedBackground: b.shed_background === true,
  } : null;
  if (!data.allowed) {
    switch (data.reason) {
      case "credits": return json({ error: "Usage limit exceeded", code: "credits_exhausted", credits_used: p.credits_used,
        credits_limit: p.credit_limit, plan_id: p.plan_id, upgrade_required: true }, 429);
      case "suspended": return json({ error: "This account is suspended. Contact support if you think this is a mistake.",
        code: "account_suspended" }, 403);
      case "verification": return json({ error: "Confirm your email address to start using AI features.", verification_required: true }, 403);
      case "free": {
        const refusal = freeTierRefusalForReason(data.free_reason);
        return json(refusal.body, refusal.status);
      }
      case "vision": return json({ error: "Screen capture and multimodal analysis aren't included in this plan.",
        plan_id: p.plan_id, vision_tier: p.vision_tier, upgrade_required: true }, 403);
      case "capture_limit": return json({
        error: `You've used your ${data.capture_limit} free screen captures this month. Upgrade to keep capturing, or they reset next month.`,
        plan_id: p.plan_id, capture_limit: data.capture_limit, upgrade_required: true }, 403);
      case "insights": return json({ error: "AI meeting insights are available on Pro and Premium.", plan_id: p.plan_id, upgrade_required: true }, 403);
      case "budget": return json({ error: budget?.scope === "background_shed"
        ? "Background suggestions paused to keep live answers responsive."
        : "You're sending requests faster than this plan allows. Live answers resume shortly.",
        scope: budget?.scope, retry_after: budget?.retryAfterSeconds, upgrade_required: budget?.scope === "hourly" }, 429,
        { "Retry-After": String(Math.max(1, budget?.retryAfterSeconds ?? 1)), "x-shed-background": "1" });
      default: return json({ error: "Usage accounting unavailable" }, 503);
    }
  }
  if (!p.allowed || !p.is_verified || (budget && !budget.allowed) || (!budget && requestType !== "openrouter_stt")) {
    return json({ error: "Usage accounting unavailable" }, 503);
  }
  return { plan: { planId: p.plan_id, creditsUsed: p.credits_used, creditsLimit: p.credit_limit }, budget };
}
