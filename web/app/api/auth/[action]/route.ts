import { captureAccountCountry } from "@/lib/account-country";
import { channelFromCookie } from "@/lib/signup-acquisition";
import { NextResponse } from "next/server";
import { absoluteUrl } from "@/lib/config";
import { createClient } from "@/lib/supabase/server";
import { withRequestedPlan } from "@/lib/safe-next";
import { isSameOriginMutation, PRIVATE_CACHE_CONTROL, securityResponse } from "@/lib/cloudflare/edge-policy";
import { limitAuthEmail, readAuthBody, securityEnv } from "@/lib/cloudflare/security";
import { verifyTurnstile } from "@/lib/cloudflare/turnstile";

export async function POST(request: Request, context: { params: Promise<{ action: string }> }) {
  const { action } = await context.params;
  if (!["signin", "signup", "reset"].includes(action)) return securityResponse("Not found", 404);
  if (!isSameOriginMutation(request)) return securityResponse("Request origin is not allowed.", 403);
  const body = await readAuthBody(request);
  const email = typeof body?.email === "string" ? body.email.trim() : "";
  const password = typeof body?.password === "string" ? body.password : "";
  const fullName = typeof body?.fullName === "string" ? body.fullName.trim() : "";
  if (!body || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 ||
      (action !== "reset" && (!password || password.length > 1024)) ||
      (action === "signup" && (password.length < 8 || !fullName || fullName.length > 120))) {
    return securityResponse("Enter valid account details and try again.", 400);
  }

  try {
    const env = securityEnv();
    const rejected = await verifyTurnstile(env.TURNSTILE_SECRET_KEY, body.turnstileToken,
      action, new URL(request.url).hostname, request.headers.get("cf-connecting-ip"));
    if (rejected) return rejected;
    // A failed challenge must not consume someone else's email budget.
    const limited = await limitAuthEmail(env, email, action);
    if (limited) return limited;

    const supabase = await createClient();
    const next = withRequestedPlan(typeof body.next === "string" ? body.next : null,
      typeof body.plan === "string" ? body.plan : null);
    if (action === "signin") {
      const { data, error } = await supabase.auth.signInWithPassword({ email, password });
      if (error) return securityResponse("Unable to sign in. Check your email and password, then try again.", error.status === 429 ? 429 : 400, error.status === 429 ? 60 : undefined);
      await captureAccountCountry(data?.user?.id);
      return NextResponse.json({ signedIn: true }, { headers: { "Cache-Control": PRIVATE_CACHE_CONTROL } });
    }
    if (action === "signup") {
      const { data, error } = await supabase.auth.signUp({
        email, password,
        options: { data: { full_name: fullName, signup_channel: channelFromCookie(request.headers.get("cookie")) }, emailRedirectTo: absoluteUrl(`/auth/callback?next=${encodeURIComponent(next)}`) },
      });
      if (error) return securityResponse("Unable to create an account. Please try again later.", error.status === 429 ? 429 : 400, error.status === 429 ? 60 : undefined);
      await captureAccountCountry(data.user?.id);
      return NextResponse.json({ signedIn: Boolean(data.session) }, { headers: { "Cache-Control": PRIVATE_CACHE_CONTROL } });
    }
    const { error } = await supabase.auth.resetPasswordForEmail(email, {
      redirectTo: absoluteUrl("/auth/callback?next=/reset-password"),
    });
    if (error) return securityResponse("Unable to send a reset link. Please try again later.", error.status === 429 ? 429 : 400, error.status === 429 ? 60 : undefined);
    return NextResponse.json({ sent: true }, { headers: { "Cache-Control": PRIVATE_CACHE_CONTROL } });
  } catch {
    console.error("Protected web authentication unavailable");
    return securityResponse("Sign-in is temporarily unavailable. Please try again.", 503);
  }
}
