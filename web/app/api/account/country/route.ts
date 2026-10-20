import { captureAccountCountry } from "@/lib/account-country";
import { createClient } from "@/lib/supabase/server";
import { PRIVATE_CACHE_CONTROL, securityResponse } from "@/lib/cloudflare/edge-policy";

/** Desktop sessions bypass web auth. Accept only a verified bearer token,
 * never a client-provided user ID or country, and never cookie authentication.
 */
export async function POST(request: Request) {
  const match = /^Bearer (\S+)$/i.exec(request.headers.get("authorization") ?? "");
  if (!match) return securityResponse("Authentication required.", 401);
  try {
    const supabase = await createClient();
    const { data, error } = await supabase.auth.getUser(match[1]);
    if (error || !data.user) return securityResponse("Authentication required.", 401);
    const captured = await captureAccountCountry(data.user.id);
    return Response.json({ captured }, { headers: { "Cache-Control": PRIVATE_CACHE_CONTROL } });
  } catch {
    return securityResponse("Country capture temporarily unavailable.", 503);
  }
}
