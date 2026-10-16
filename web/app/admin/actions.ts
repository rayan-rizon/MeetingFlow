"use server";

import { usdInputToCents } from "@/lib/usd-input";
import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { adminActionFailure as actionFailure, fieldFailure } from "@/lib/admin-errors";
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
      message: "Your support role is read-only. Ask an admin to make this change.",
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

/* ── User access ─────────────────────────────────────────────────────────── */

export async function inviteUser(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const email = str(formData, "email").toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
    return fieldFailure("email", "Enter a valid email address.");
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
    return { status: "error", message: "This user link is no longer valid. Reopen the account from Users and try again." };
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_suspension", {
    p_user: userId,
    p_suspended: suspended,
  });
  if (error) return actionFailure("change account access", error);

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
    return { status: "error", message: "This user link is no longer valid. Reopen the account from Users and try again." };
  }
  if (!planId) {
    return fieldFailure("plan_id", "Pick a plan first.");
  }
  if (!SUBSCRIPTION_STATUSES.has(status)) {
    return fieldFailure("status", "Pick a valid subscription status.");
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_plan", {
    p_user: userId,
    p_plan: planId,
    p_status: status,
  });

  if (error) return actionFailure("change this user’s plan", error);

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
    return { status: "error", message: "This user link is no longer valid. Reopen the account from Users and try again." };
  }
  if (!new Set(["none", "support", "admin"]).has(role)) {
    return fieldFailure("role", "Pick a valid staff role.");
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_set_user_role", {
    p_user: userId,
    p_role: role === "none" ? null : role,
  });

  if (error) return actionFailure("change this staff role", error);

  revalidatePath(`/admin/users/${userId}`);
  revalidatePath("/admin/users");

  return {
    status: "success",
    message: role === "none" ? "Staff access revoked." : `Granted ${role}.`,
  };
}

/* ── Plans ────────────────────────────────────────────────────────────────── */

export async function syncBillingPortals(): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;
  const supabase = await createClient();
  const { data, error } = await supabase.functions.invoke("admin-billing", { body: { action: "sync_portals" } });
  if (error || data?.synced !== true) return actionFailure("sync Stripe billing settings", error ?? new Error("Stripe did not confirm billing settings."));
  return { status: "success", message: "Stripe billing settings synced. Upgrades require confirmation; downgrades start at the end of the paid period." };
}

export async function updatePlan(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = str(formData, "id");
  if (!id) return { status: "error", message: "This plan could not be identified. Reload Plans and try again." };

  const creditLimit = int(formData, "credit_limit");
  const usdCents = usdInputToCents(str(formData, "price_usd"));
  const annualCents = usdInputToCents(str(formData, "price_usd_annual"));
  const burstCapacity = int(formData, "burst_capacity");
  const burstRefill = int(formData, "burst_refill_per_min");

  // -1 is the sentinel for "unlimited"; anything else negative is a typo.
  if (creditLimit < -1) return fieldFailure("credit_limit", "Enter zero or more credits, or −1 for unlimited.");
  // Caught here as well as in the database so the operator gets the reason
  // rather than a raised exception surfaced as a generic failure.
  if (burstRefill > burstCapacity) {
    return fieldFailure("burst_refill_per_min", "Refill per minute must be no greater than Burst capacity.");
  }

  if (usdCents === null) return fieldFailure("price_usd", "Enter a USD amount with up to two decimal places, such as 14.99.");
  if (annualCents === null) return fieldFailure("price_usd_annual", "Enter a USD amount with up to two decimal places, such as 149.99.");

  const supabase = await createClient();
  const { data: publication, error } = await supabase.functions.invoke("admin-billing", {
    body: {
      action: "publish_plan",
      expected_revision: int(formData, "pricing_revision"),
      plan: {
        id, name: str(formData, "name") || id,
        price_usd_cents: usdCents,
        price_usd_annual_cents: annualCents,
        credit_limit: creditLimit, max_rpm: int(formData, "max_rpm"),
        burst_capacity: burstCapacity, burst_refill_per_min: burstRefill,
        hourly_capacity: int(formData, "hourly_capacity"),
        vision_tier: str(formData, "vision_tier") || "none",
        sort_order: int(formData, "sort_order"), is_active: formData.get("is_active") === "on",
      },
    },
  });

  if (error) return actionFailure("update plan", error);
  if (publication?.published !== true) return actionFailure("confirm price publication", { message: "Publication was not confirmed." });

  revalidatePricingSurfaces();
  return {
    status: "success",
    message: `${id} published to Stripe and the shared catalogue. Existing subscriptions keep their current charge.`,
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
  if (!id) return { status: "error", message: "This credit pack could not be identified. Reload Plans and try again." };

  const credits = int(formData, "credits");
  const usdCents = usdInputToCents(str(formData, "price_usd"));

  if (credits <= 0) {
    return fieldFailure("credits", "Credit grants must be greater than zero.");
  }
  if (usdCents === null || usdCents <= 0) {
    return fieldFailure("price_usd", "Enter a USD amount greater than zero with up to two decimal places.");
  }

  const supabase = await createClient();
  const { error } = await supabase.rpc("admin_update_credit_pack", {
    p_id: id,
    p_name: str(formData, "name") || id,
    p_credits: credits,
    // BDT pricing is retired; the function ignores these and mirrors USD.
    p_credits_bdt: null,
    p_price_usd_cents: usdCents,
    p_price_bdt_cents: null,
    p_is_active: formData.get("is_active") === "on",
    p_sort_order: int(formData, "sort_order"),
  });

  if (error) return actionFailure("update credit pack", error);

  revalidatePricingSurfaces();
  return {
    status: "success",
    message: `${id} pack updated. Stripe checkout uses the saved price.`,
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
    return fieldFailure("code", "Codes are 3–32 characters: A–Z, 0–9, dash or underscore.");
  }

  const discount = int(formData, "discount_percent");
  if (discount < 1 || discount > 100) {
    return fieldFailure("discount_percent", "Discount must be between 1 and 100.");
  }

  const maxRedemptions = int(formData, "max_redemptions");
  const validUntil = str(formData, "valid_until");
  if (maxRedemptions < 0) {
    return fieldFailure("max_redemptions", "Maximum redemptions must be zero or greater.");
  }
  const validUntilDate = validUntil ? new Date(`${validUntil}T23:59:59.999Z`) : null;
  if (validUntilDate && Number.isNaN(validUntilDate.getTime())) {
    return fieldFailure("valid_until", "Enter a valid expiry date.");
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
    return fieldFailure("code", `${code} already exists. Choose another code or edit the existing one.`);
  }

  revalidatePath("/admin/promo-codes");
  return { status: "success", message: `${code} created for the first payment of a new subscription.` };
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
    return { status: "error", message: "This promo code could not be identified. Reload Promo codes and try again." };
  }
  const nextActive = nextActiveRaw === "true";

  const supabase = await createClient();
  const { data, error } = await supabase
    .from("promo_codes")
    .update({ is_active: nextActive })
    .eq("id", id)
    .select("id")
    .maybeSingle();

  if (error) return actionFailure("change this promo code", error);
  if (!data) return actionFailure("change this promo code", { code: "RECORD_NOT_FOUND", message: "Promo code update returned no record." });

  revalidatePath("/admin/promo-codes");
  return {
    status: "success",
    message: nextActive ? "Code re-enabled." : "Code disabled.",
  };
}

/**
 * Deletes a code nobody has used. Anything redeemed or reserved keeps its row —
 * the reservation table refuses the delete (ON DELETE RESTRICT) and the guard
 * below refuses it first — so billing history never loses the code it names.
 */
export async function deletePromoCode(
  _prev: ActionState,
  formData: FormData,
): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = str(formData, "id");
  if (!UUID_PATTERN.test(id)) {
    return { status: "error", message: "This promo code could not be identified. Reload Promo codes and try again." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase
    .from("promo_codes")
    .delete()
    .eq("id", id)
    .eq("current_redemptions", 0)
    .select("code")
    .maybeSingle();

  if (error) {
    if (error.code === "23503") {
      return { status: "error", message: "This code has checkout history, so it can't be deleted. Disable it instead." };
    }
    return actionFailure("delete this promo code", error);
  }
  if (!data) {
    return { status: "error", message: "Only codes that were never redeemed can be deleted. Disable this one instead." };
  }

  revalidatePath("/admin/promo-codes");
  revalidatePath("/admin");
  return { status: "success", message: `${data.code} deleted.` };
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
    return { status: "error", message: "This user link is no longer valid. Reopen the account from Users and try again." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("admin_clear_free_refusal", {
    p_user: userId,
  });
  if (error) return actionFailure("lift this account’s restriction", error);

  revalidatePath("/admin/billing");
  return {
    status: "success",
    message: Number(data) > 0
      ? "Refusal lifted for this month."
      : "Nothing to lift — the account is not refused this month.",
  };
}
