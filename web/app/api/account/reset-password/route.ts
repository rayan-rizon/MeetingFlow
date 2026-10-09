import { NextResponse } from "next/server";
import { absoluteUrl } from "@/lib/config";
import { createClient } from "@/lib/supabase/server";
import { isSameOriginMutation, PRIVATE_CACHE_CONTROL, securityResponse } from "@/lib/cloudflare/edge-policy";
import { limitAuthEmail, securityEnv } from "@/lib/cloudflare/security";

// An existing verified session is the proof here. The signed-out reset form
// separately requires Turnstile; clients cannot choose a recipient in this API.
export async function POST(request: Request) {
  if (!isSameOriginMutation(request)) return securityResponse("Request origin is not allowed.", 403);
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user?.email) return securityResponse("Unauthorized", 401);
  try {
    const limited = await limitAuthEmail(securityEnv(), user.email, "reset");
    if (limited) return limited;
    const { error } = await supabase.auth.resetPasswordForEmail(user.email, {
      redirectTo: absoluteUrl("/auth/callback?next=/reset-password"),
    });
    if (error) return securityResponse("Could not send the password reset email. Please try again later.", error.status === 429 ? 429 : 400, error.status === 429 ? 60 : undefined);
    return NextResponse.json({ sent: true }, { headers: { "Cache-Control": PRIVATE_CACHE_CONTROL } });
  } catch {
    console.error("Protected account recovery unavailable");
    return securityResponse("Could not send the password reset email. Please try again later.", 503);
  }
}
