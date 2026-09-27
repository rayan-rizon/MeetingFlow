"use server";

import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import type { ActionState } from "./action-state";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SUBSCRIPTION_STATUSES = new Set([
  "active",
  "trialing",
  "past_due",
  "canceled",
  "incomplete",
]);

/**
 * Every action re-checks the caller through `requireAdmin()` *and* relies on
 * the database function refusing non-admins. The support role can read the
 * panel but reaches none of these.
 */
async function assertAdmin(): Promise<ActionState | null> {
  const session = await requireAdmin();
  if (session.role !== "admin") {
    return {
      status: "error",
      message: "Support accounts cannot make changes.",
    };
  }
  return null;
}

function str(form: FormData, key: string): string {
  const value = form.get(key);
  return typeof value === "string" ? value.trim() : "";
}

function int(form: FormData, key: string): number {
  const parsed = Number.parseInt(str(form, key), 10);
  return Number.isFinite(parsed) ? parsed : 0;
}

function actionFailure(
  operation: string,
  error: { code?: string; message: string },
): ActionState {
  console.error(`[admin action] ${operation} failed`, {
    code: error.code,
    message: error.message,
  });
  return {
    status: "error",
    message:
      "The change could not be completed. Nothing was updated; try again.",
  };
}

/* ── User access ─────────────────────────────────────────────────────────── */

export async function inviteUser(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const email = str(formData, "email").toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
    return { status: "error", message: "Enter a valid email address." };
  }

  const supabase = await createClient();
  const { error } = await supabase.functions.invoke("admin-users", {
    body: { action: "invite", email },
  });
  if (error) return actionFailure("invite user", error);

  revalidatePath("/admin/users");
  revalidatePath("/admin");
  return { status: "success", message: `Invitation sent to ${email}.` };
}

export async function setUserSuspension(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const userId = str(formData, "user_id");
  const suspended = str(formData, "suspended") === "true";
  if (!UUID_PATTERN.test(userId)) {
    return { status: "error", message: "Invalid user id." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_suspension", {
    p_user: userId,
    p_suspended: suspended,
  });
  if (error) return actionFailure("set user suspension", error);

  revalidatePath(`/admin/users/${userId}`);
  revalidatePath("/admin/users");
  revalidatePath("/admin");
  return {
    status: "success",
    message: suspended
      ? "Access suspended and active sessions revoked."
      : "Account access restored.",
  };
}

/* ── Subscriptions ────────────────────────────────────────────────────────── */

export async function setUserPlan(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const userId = str(formData, "user_id");
  const planId = str(formData, "plan_id");
  const status = str(formData, "status") || "active";

  if (!UUID_PATTERN.test(userId)) {
    return { status: "error", message: "Invalid user id." };
  }
  if (!planId) {
    return { status: "error", message: "Pick a plan first." };
  }
  if (!SUBSCRIPTION_STATUSES.has(status)) {
    return { status: "error", message: "Pick a valid subscription status." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_plan", {
    p_user: userId,
    p_plan: planId,
    p_status: status,
  });

  if (error) return actionFailure("set user plan", error);

  revalidatePath(`/admin/users/${userId}`);
  revalidatePath("/admin/users");
  revalidatePath("/admin");

  return { status: "success", message: `Moved to ${planId} (${status}).` };
}

/* ── Staff roles ──────────────────────────────────────────────────────────── */

export async function setUserRole(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const userId = str(formData, "user_id");
  const role = str(formData, "role");
  if (!UUID_PATTERN.test(userId)) {
    return { status: "error", message: "Invalid user id." };
  }
  if (!new Set(["none", "support", "admin"]).has(role)) {
    return { status: "error", message: "Pick a valid staff role." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_role", {
    p_user: userId,
    p_role: role === "none" ? null : role,
  });

  if (error) return actionFailure("set user role", error);

  revalidatePath(`/admin/users/${userId}`);
  revalidatePath("/admin/users");

  return {
    status: "success",
    message: role === "none" ? "Staff access revoked." : `Granted ${role}.`,
  };
}

/* ── Plans ────────────────────────────────────────────────────────────────── */

export async function updatePlan(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = str(formData, "id");
  if (!id) return { status: "error", message: "Missing plan id." };

  const creditLimit = int(formData, "credit_limit");
  const creditLimitBdt = int(formData, "credit_limit_bdt");
  const usdCents = int(formData, "price_usd_cents");
  const bdtCents = int(formData, "price_bdt_cents");
  const burstCapacity = int(formData, "burst_capacity");
  const burstRefill = int(formData, "burst_refill_per_min");

  // -1 is the sentinel for "unlimited"; anything else negative is a typo.
  if (creditLimit < -1 || creditLimitBdt < -1 || usdCents < 0 || bdtCents < 0) {
    return { status: "error", message: "Values cannot be negative." };
  }
  // Caught here as well as in the database so the operator gets the reason
  // rather than a raised exception surfaced as a generic failure.
  if (burstRefill > burstCapacity) {
    return {
      status: "error",
      message:
        "Refill per minute cannot exceed burst capacity — the plan could never burst.",
    };
  }

  const supabase = await createClient();
  // Routed through the function rather than a direct table update: it owns the
  // validation and derives `usage_limit_minutes` from the credit allowance, so
  // the runtime figure shown to users cannot drift away from what it describes.
  const { error } = await supabase.rpc("admin_update_plan", {
    p_id: id,
    p_name: str(formData, "name") || id,
    p_price_usd_cents: usdCents,
    p_price_bdt_cents: bdtCents,
    p_credit_limit: creditLimit,
    p_credit_limit_bdt: creditLimitBdt,
    p_max_rpm: int(formData, "max_rpm"),
    p_burst_capacity: burstCapacity,
    p_burst_refill_per_min: burstRefill,
    p_hourly_capacity: int(formData, "hourly_capacity"),
    p_vision_tier: str(formData, "vision_tier") || "none",
    p_sort_order: int(formData, "sort_order"),
    p_is_active: formData.get("is_active") === "on",
  });

  if (error) return actionFailure("update plan", error);

  revalidatePricingSurfaces();
  return {
    status: "success",
    message: `${id} display and allowances updated. Sync Stripe Price objects separately for charge changes.`,
  };
}

/**
 * Every surface that quotes a price or an allowance.
 *
 * Plan edits used to revalidate three paths; the landing page teaser and the
 * usage gauge read the same table and kept serving the old numbers, so a price
 * change appeared in some places and not others.
 */
function revalidatePricingSurfaces(): void {
  revalidatePath("/admin/plans");
  revalidatePath("/pricing");
  revalidatePath("/dashboard/billing");
  revalidatePath("/dashboard/usage");
  revalidatePath("/dashboard");
  revalidatePath("/", "layout");
}

export async function updateCreditPack(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = str(formData, "id");
  if (!id) return { status: "error", message: "Missing pack id." };

  const credits = int(formData, "credits");
  const creditsBdt = int(formData, "credits_bdt");
  const usdCents = int(formData, "price_usd_cents");
  const bdtCents = int(formData, "price_bdt_cents");

  if (credits <= 0 || creditsBdt <= 0) {
    return {
      status: "error",
      message: "Credit grants must be greater than zero.",
    };
  }
  if (usdCents <= 0 || bdtCents <= 0) {
    return {
      status: "error",
      message: "Pack prices must be greater than zero.",
    };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_update_credit_pack", {
    p_id: id,
    p_name: str(formData, "name") || id,
    p_credits: credits,
    p_credits_bdt: creditsBdt,
    p_price_usd_cents: usdCents,
    p_price_bdt_cents: bdtCents,
    p_is_active: formData.get("is_active") === "on",
    p_sort_order: int(formData, "sort_order"),
  });

  if (error) return actionFailure("update credit pack", error);

  revalidatePricingSurfaces();
  return {
    status: "success",
    message: `${id} pack display updated. Sync Stripe Price objects separately for charge changes.`,
  };
}

/* ── Promo codes ──────────────────────────────────────────────────────────── */

export async function createPromoCode(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const code = str(formData, "code").toUpperCase();
  if (!/^[A-Z0-9_-]{3,32}$/.test(code)) {
    return {
      status: "error",
      message: "Codes are 3–32 characters: A–Z, 0–9, dash or underscore.",
    };
  }

  const discount = int(formData, "discount_percent");
  if (discount < 1 || discount > 100) {
    return { status: "error", message: "Discount must be between 1 and 100." };
  }

  const maxRedemptions = int(formData, "max_redemptions");
  const validUntil = str(formData, "valid_until");
  if (maxRedemptions < 0) {
    return {
      status: "error",
      message: "Maximum redemptions must be zero or greater.",
    };
  }
  const validUntilDate = validUntil ? new Date(validUntil) : null;
  if (validUntilDate && Number.isNaN(validUntilDate.getTime())) {
    return { status: "error", message: "Enter a valid expiry date." };
  }

  const supabase = await createClient();
  const { error } = await supabase.from("promo_codes").insert({
    code,
    discount_percent: discount,
    max_redemptions: maxRedemptions > 0 ? maxRedemptions : null,
    valid_until: validUntilDate?.toISOString() ?? null,
    is_active: true,
  });

  if (error) {
    if (error.code !== "23505")
      return actionFailure("create promo code", error);
    return {
      status: "error",
      message: `${code} already exists.`,
    };
  }

  revalidatePath("/admin/promo-codes");
  return { status: "success", message: `${code} created.` };
}

export async function togglePromoCode(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = str(formData, "id");
  const nextActiveRaw = str(formData, "next_active");
  if (!UUID_PATTERN.test(id) || !["true", "false"].includes(nextActiveRaw)) {
    return { status: "error", message: "Invalid promo code change." };
  }
  const nextActive = nextActiveRaw === "true";

  const supabase = await createClient();
  const { error } = await supabase
    .from("promo_codes")
    .update({ is_active: nextActive })
    .eq("id", id);

  if (error) return actionFailure("toggle promo code", error);

  revalidatePath("/admin/promo-codes");
  return {
    status: "success",
    message: nextActive ? "Code re-enabled." : "Code disabled.",
  };
}

/* ── Free-tier abuse guard ───────────────────────────────────────────────── */

/**
 * Lifts this month's Free-tier refusal for one account — a household sharing
 * a computer, a legitimate domain on the disposable list. The account is
 * admitted until the month rolls over.
 */
export async function clearFreeRefusal(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const userId = str(formData, "user_id");
  if (!UUID_PATTERN.test(userId)) {
    return { status: "error", message: "Invalid user id." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_clear_free_refusal", {
    p_user: userId,
  });
  if (error) return actionFailure("clear free refusal", error);

  revalidatePath("/admin/billing");
  return {
    status: "success",
    message: Number(data) > 0
      ? "Refusal lifted for this month."
      : "Nothing to lift — the account is not refused this month.",
  };
}
