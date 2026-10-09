import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";

// Recovery links also work when opened from the desktop apps or on a different
// browser: the one-time token is verified here and the session becomes a cookie.
export async function GET(request: Request) {
  const { searchParams, origin } = new URL(request.url);
  const tokenHash = searchParams.get("token_hash");
  const type = searchParams.get("type");
  if (tokenHash && type === "recovery") {
    const supabase = await createClient();
    const { error } = await supabase.auth.verifyOtp({ token_hash: tokenHash, type: "recovery" });
    if (!error) {
      const response = NextResponse.redirect(new URL("/reset-password", origin));
      response.headers.set("Cache-Control", "no-store");
      response.headers.set("Referrer-Policy", "no-referrer");
      return response;
    }
  }
  const response = NextResponse.redirect(new URL("/sign-in?auth_error=link", origin));
  response.headers.set("Cache-Control", "no-store");
  response.headers.set("Referrer-Policy", "no-referrer");
  return response;
}
