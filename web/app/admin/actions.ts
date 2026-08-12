"use server";

import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import type { ActionState } from "./action-state";

/**
 * Every action re-checks the caller through `requireAdmin()` *and* relies on
 * the database function refusing non-admins. The support role can read the
 * panel but reaches none of these.
 */
async function assertAdmin(): Promise<ActionState | null> {
  const session = await requireAdmin();
  if (session.role !== "admin") {
    return { status: "error", message: "Support accounts cannot make changes." };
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
  if (error) return { status: "error", message: error.message };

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
  if (!/^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(userId)) {
    return { status: "error", message: "Invalid user id." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_suspension", {
    p_user: userId,
    p_suspended: suspended,
  });
  if (error) return { status: "error", message: error.message };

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

  if (!userId || !planId) {
    return { status: "error", message: "Pick a plan first." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_plan", {
    p_user: userId,
    p_plan: planId,
    p_status: status,
  });

  if (error) return { status: "error", message: error.message };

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

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_role", {
    p_user: userId,
    p_role: role === "none" ? null : role,
  });

  if (error) return { status: "error", message: error.message };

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
  const usageLimit = int(formData, "usage_limit_minutes");
  const usdCents = int(formData, "price_usd_cents");
  const bdtCents = int(formData, "price_bdt_cents");

  // -1 is the sentinel for "unlimited"; anything else negative is a typo.
  if (creditLimit < -1 || creditLimitBdt < -1 || usageLimit < 0 || usdCents < 0 || bdtCents < 0) {
    return { status: "error", message: "Values cannot be negative." };
  }

  const supabase = await createClient();
  const { error } = await supabase
    .from("subscription_plans")
    .update({
      name: str(formData, "name") || id,
      price_usd_cents: usdCents,
      price_bdt_cents: bdtCents,
      credit_limit: creditLimit,
      credit_limit_bdt: creditLimitBdt,
      usage_limit_minutes: usageLimit,
      max_rpm: int(formData, "max_rpm"),
      sort_order: int(formData, "sort_order"),
      is_active: formData.get("is_active") === "on",
    })
    .eq("id", id);

  if (error) return { status: "error", message: error.message };

  revalidatePath("/admin/plans");
  revalidatePath("/pricing");
  revalidatePath("/dashboard/billing");

  return { status: "success", message: `${id} updated.` };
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

  const supabase = await createClient();
  const { error } = await supabase.from("promo_codes").insert({
    code,
    discount_percent: discount,
    max_redemptions: maxRedemptions > 0 ? maxRedemptions : null,
    valid_until: validUntil ? new Date(validUntil).toISOString() : null,
    is_active: true,
  });

  if (error) {
    return {
      status: "error",
      message:
        error.code === "23505" ? `${code} already exists.` : error.message,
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
  const nextActive = str(formData, "next_active") === "true";

  const supabase = await createClient();
  const { error } = await supabase
    .from("promo_codes")
    .update({ is_active: nextActive })
    .eq("id", id);

  if (error) return { status: "error", message: error.message };

  revalidatePath("/admin/promo-codes");
  return {
    status: "success",
    message: nextActive ? "Code re-enabled." : "Code disabled.",
  };
}
