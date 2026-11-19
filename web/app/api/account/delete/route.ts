import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isSameOriginMutation, securityResponse } from "@/lib/cloudflare/edge-policy";
import { isRecentlyAuthenticated } from "@/lib/recent-auth";
import { appConfig } from "@/lib/config";
import { fetchWithDeadline } from "@/lib/fetch-with-deadline";

/**
 * Deletes the caller's own account.
 *
 * The work happens in the `delete_own_account` SECURITY DEFINER function, which
 * removes the `auth.users` row; every user-owned table cascades from it. Doing
 * it this way means the web app never needs a service-role key in its
 * environment, and the function can only ever act on `auth.uid()`.
 */
export async function POST(request: Request) {
  if (!isSameOriginMutation(request)) {
    return securityResponse("Request origin is not allowed.", 403);
  }

  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }

  const { data: claimsData } = await supabase.auth.getClaims();
  // A token for another user, or one without authentication times, fails.
  if (claimsData?.claims?.sub !== user.id || !isRecentlyAuthenticated(claimsData.claims)) {
    return NextResponse.json(
      {
        error: "For your security, sign in again before deleting your account.",
        reauth_required: true,
      },
      { status: 403 },
    );
  }

  await revokeCalendarAccess(supabase);

  const { error } = await supabase.rpc("delete_own_account");

  if (error) {
    if (error.code === "PT403") {
      return NextResponse.json({ error: "Sign in again before deleting your account.", reauth_required: true }, { status: 403 });
    }
    if (error.code === "P0004") {
      // Deleting the account cannot cancel a live Stripe subscription, which
      // would then keep charging a card for an account that no longer exists.
      return NextResponse.json(
        {
          error:
            "Cancel your subscription in Billing first. Once it is set to end, you can delete your account.",
        },
        { status: 409 },
      );
    }
    // 42883 = undefined_function: the migration has not been applied yet.
    if (error.code === "42883") {
      return NextResponse.json(
        {
          error:
            "Account deletion is not enabled on this environment yet. Contact support.",
        },
        { status: 501 },
      );
    }
    console.error("[account deletion] RPC failed", {
      code: error.code,
      message: error.message,
    });
    return NextResponse.json(
      { error: "Could not delete the account. Try again or contact support." },
      { status: 500 },
    );
  }

  await supabase.auth.signOut();

  return NextResponse.json({ ok: true });
}

/**
 * Deleting the account removes the stored calendar tokens but cannot tell Google
 * that they are no longer wanted, so the grant would stay listed in the person's
 * Google account. Ask the calendar service to revoke them first. Best effort: a
 * service that is down or slow must never keep anyone from deleting their account.
 */
async function revokeCalendarAccess(supabase: Awaited<ReturnType<typeof createClient>>) {
  try {
    const { data: { session } } = await supabase.auth.getSession();
    if (!session?.access_token) return;
    await fetchWithDeadline(`${appConfig.supabaseUrl}/functions/v1/calendar-oauth`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${session.access_token}` },
      body: JSON.stringify({ action: "disconnect_all" }),
    }, 6_000);
  } catch {
    // Deletion proceeds; the person can still remove access from their Google account.
  }
}
