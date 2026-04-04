import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

export async function GET(request: Request) {
  const { searchParams, origin } = new URL(request.url);
  const code = searchParams.get("code");
  const next = searchParams.get("next") ?? "/dashboard";
  const plan = searchParams.get("plan");

  if (code) {
    const supabase = await createClient();
    await supabase.auth.exchangeCodeForSession(code);
  }

  const redirectUrl = new URL(next, origin);
  if (plan && redirectUrl.pathname === "/dashboard/billing") {
    redirectUrl.searchParams.set("plan", plan);
  }

  return NextResponse.redirect(redirectUrl);
}
