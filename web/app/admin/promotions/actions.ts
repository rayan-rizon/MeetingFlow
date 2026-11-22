"use server";

import { revalidatePath } from "next/cache";
import { requireAdmin } from "@/lib/admin";
import { createClient } from "@/lib/supabase/server";
import { adminActionFailure as actionFailure, fieldFailure } from "@/lib/admin-errors";
import { parsePromotionForm } from "@/lib/app-promotions";
import type { ActionState } from "../action-state";

const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

/**
 * Same two locks as the other admin actions: the panel checks the role here,
 * and the database refuses non-admins on its own (row-level security on
 * `app_promotions`), so a forged request gets nowhere either way.
 */
async function assertAdmin(): Promise<ActionState | null> {
  const session = await requireAdmin();
  if (session.role !== "admin") {
    return { status: "error", message: "Your support role is read-only. Ask an admin to make this change." };
  }
  return null;
}

function fieldsOf(formData: FormData): Record<string, string> {
  const fields: Record<string, string> = {};
  for (const [key, value] of formData.entries()) {
    if (typeof value === "string") fields[key] = value;
  }
  return fields;
}

export async function createPromotion(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const parsed = parsePromotionForm(fieldsOf(formData));
  if (!parsed.ok) return fieldFailure(parsed.field, parsed.message);

  const supabase = await createClient();
  const { error } = await supabase.from("app_promotions").insert(parsed.value);
  if (error) return actionFailure("create this offer", error);

  revalidatePath("/admin/promotions");
  return { status: "success", message: "Offer saved. Apps show it within 15 minutes and hide it the moment it ends." };
}

export async function togglePromotion(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = String(formData.get("id") ?? "").trim();
  const next = String(formData.get("next_active") ?? "");
  if (!UUID_PATTERN.test(id) || (next !== "true" && next !== "false")) {
    return { status: "error", message: "This offer could not be identified. Reload Offers and try again." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase
    .from("app_promotions")
    .update({ is_active: next === "true" })
    .eq("id", id)
    .select("id")
    .maybeSingle();
  if (error) return actionFailure("change this offer", error);
  if (!data) return actionFailure("change this offer", { code: "RECORD_NOT_FOUND", message: "Offer update returned no record." });

  revalidatePath("/admin/promotions");
  return { status: "success", message: next === "true" ? "Offer switched on." : "Offer switched off. Apps stop showing it on their next check." };
}

export async function deletePromotion(_prev: ActionState, formData: FormData): Promise<ActionState> {
  const denied = await assertAdmin();
  if (denied) return denied;

  const id = String(formData.get("id") ?? "").trim();
  if (!UUID_PATTERN.test(id)) {
    return { status: "error", message: "This offer could not be identified. Reload Offers and try again." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase.from("app_promotions").delete().eq("id", id).select("title").maybeSingle();
  if (error) return actionFailure("delete this offer", error);
  if (!data) return { status: "error", message: "This offer no longer exists. Reload Offers." };

  revalidatePath("/admin/promotions");
  return { status: "success", message: `“${data.title}” deleted.` };
}
