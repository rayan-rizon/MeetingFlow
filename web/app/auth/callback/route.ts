import { captureAccountCountry } from "@/lib/account-country";
import { channelFromCookie } from "@/lib/signup-acquisition";
import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { withRequestedPlan } from "@/lib/safe-next";

export async function GET(request: Request) {
  const { searchParams, origin } = new URL(request.url);
  const code = searchParams.get("code");
  const next = withRequestedPlan(
    searchParams.get("next"),
    searchParams.get("plan"),
  );

  // An expired or already-used email link arrives with `error` instead of a
  // code (or with a code that no longer exchanges). Landing on a protected page
  // would just bounce to sign-in with no reason given, so say why.
  let failed = Boolean(searchParams.get("error")) || !code;
  if (code) {
    const supabase = await createClient();
    const { data, error } = await supabase.auth.exchangeCodeForSession(code);
    failed = Boolean(error);
    if (!error) {
      await captureAccountCountry(data?.user?.id);
    }
    const channel = channelFromCookie(request.headers.get("cookie"));
    if (!error && channel !== "unknown") {
      // Best effort: an analytics failure must never break a successful login.
      try {
        const result = await supabase.rpc("record_signup_channel", { p_channel: channel });
        if (result.error) console.warn("Signup channel was not recorded", result.error.code);
      } catch { console.warn("Signup channel capture unavailable"); }
    }
  }
  if (failed) {
    const signIn = new URL("/sign-in", origin);
    signIn.searchParams.set("auth_error", searchParams.has("error") ? "oauth" : "link");
    if (next.startsWith("/") && !next.startsWith("//")) signIn.searchParams.set("next", next);
    return NextResponse.redirect(signIn);
  }

  const redirectUrl = new URL(next, origin);
  if (redirectUrl.origin !== origin) {
    return NextResponse.redirect(new URL("/dashboard", origin));
  }
  return NextResponse.redirect(redirectUrl);
}
