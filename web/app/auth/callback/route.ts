import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { normalizeNextPath } from "@/lib/safe-next";

export async function GET(request: Request) {
  const { searchParams, origin } = new URL(request.url);
  const code = searchParams.get("code");
  const next = normalizeNextPath(searchParams.get("next"));
  const plan = searchParams.get("plan");

  if (code) {
    const supabase = await createClient();
    await supabase.auth.exchangeCodeForSession(code);
  }

  const redirectUrl = new URL(next, origin);
  if (redirectUrl.origin !== origin) {
    return NextResponse.redirect(new URL("/dashboard", origin));
  }
  if (plan && redirectUrl.pathname === "/dashboard/billing") {
    redirectUrl.searchParams.set("plan", plan);
  }

  return NextResponse.redirect(redirectUrl);
}
