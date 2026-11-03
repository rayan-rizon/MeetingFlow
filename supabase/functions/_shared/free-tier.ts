/**
 * Free credits belong to verified accounts/mailboxes. x-device-id is a
 * caller-supplied abuse signal, not proof of a physical device. Paid accounts
 * bypass Free eligibility in the database. Eligibility failures fail closed.
 */

export const DEVICE_ID_HEADER = "x-device-id";

export interface FreeTierRefusal {
  status: number;
  body: Record<string, unknown>;
}

const MESSAGES: Record<string, { status: number; error: string }> = {
  device_required: {
    status: 426,
    error: "Update Meeting Flow to keep using the Free plan.",
  },
  free_device_limit: {
    status: 403,
    error:
      "Another account already used this device's Free credits this month. " +
      "Upgrade to keep going, or sign in to that account.",
  },
  disposable_email: {
    status: 403,
    error:
      "Free credits need a permanent email address. Sign up with your regular email, or upgrade.",
  },
  duplicate_email: {
    status: 403,
    error:
      "This email is an alias of an account that already has Free credits. " +
      "Sign in to that account, or upgrade.",
  },
  email_required: {
    status: 403,
    error: "Free credits need a verified email address.",
  },
  // Not a Free-tier rule: the stream lease refuses a suspended account of any
  // plan through the same refusal channel.
  suspended: {
    status: 403,
    error: "This account is suspended. Contact support if you think this is a mistake.",
  },
};

// deno-lint-ignore no-explicit-any
export async function freeTierRefusal(
  supabase: any,
  userId: string,
  deviceId: string | null,
): Promise<FreeTierRefusal | null> {
  const { data, error } = await supabase.rpc("admit_free_usage", {
    p_user_id: userId,
    p_device_id: (deviceId ?? "").slice(0, 200),
  });
  if (error) {
    console.error("admit_free_usage failed:", error.message, error.code);
    return { status: 503, body: { error: "Free credit eligibility is temporarily unavailable.", code: "free_admission_unavailable", upgrade_required: false } };
  }
  if (data === null) return null;
  if (typeof data !== "string" || !data) return { status: 503, body: { error: "Free credit eligibility is temporarily unavailable.", upgrade_required: false } };

  console.warn(`REFUSED free tier user=${userId} reason=${data}`);
  return freeTierRefusalForReason(data);
}

/** Shared response contract for the combined AI admission RPC and the relay. */
export function freeTierRefusalForReason(reason: string): FreeTierRefusal {
  const message = MESSAGES[reason] ?? { status: 403, error: "Free credits are unavailable for this account." };
  return {
    status: message.status,
    body: {
      error: message.error,
      code: "free_tier_refused",
      reason,
      plan_id: "free",
      upgrade_required: reason !== "device_required" && reason !== "suspended",
    },
  };
}
