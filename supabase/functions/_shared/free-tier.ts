/**
 * Free-tier admission (`admit_free_usage`): one Free account per device per
 * month, no Free credits for disposable or aliased mailboxes. Paid plans are
 * admitted by the database without further checks.
 *
 * The desktop apps send a hardware identifier in `x-device-id`; only its hash
 * is stored. A database error admits the request — spend is still reserved
 * against the account's own allowance, so an outage here cannot hand out more
 * than one account's Free credits.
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
    console.error("admit_free_usage failed; admitting:", error.message, error.code);
    return null;
  }
  if (typeof data !== "string" || !data) return null;

  const message = MESSAGES[data] ?? { status: 403, error: "Free credits are unavailable for this account." };
  console.warn(`REFUSED free tier user=${userId} reason=${data}`);
  return {
    status: message.status,
    body: {
      error: message.error,
      code: "free_tier_refused",
      reason: data,
      plan_id: "free",
      upgrade_required: data !== "device_required",
    },
  };
}
