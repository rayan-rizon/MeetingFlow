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

  if (code) {
    const supabase = await createClient();
    await supabase.auth.exchangeCodeForSession(code);
  }

  const redirectUrl = new URL(next, origin);
  if (redirectUrl.origin !== origin) {
    return NextResponse.redirect(new URL("/dashboard", origin));
  }
  return NextResponse.redirect(redirectUrl);
}
