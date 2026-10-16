import { getCloudflareContext } from "@opennextjs/cloudflare";
import { createAdminClient } from "@/lib/supabase/admin";
import { countryIdentity } from "@/lib/signup-acquisition";

/** Capture the first known country from Cloudflare's request metadata.
 * Never infer location from USD billing, browser locale, or client headers.
 * Missing runtime metadata or credentials must not interrupt authentication.
 */
export async function captureAccountCountry(userId: string | undefined) {
  if (!userId) return;
  try {
    const country = countryIdentity(getCloudflareContext().cf?.country ?? null);
    if (!country) return;
    const admin = createAdminClient();
    if (!admin) return;
    const { error } = await admin.from("profiles")
      .update({ country_code: country.code }).eq("id", userId).is("country_code", null);
    if (error) console.warn("Account country capture failed", error.code);
  } catch {
    console.warn("Account country capture unavailable");
  }
}
