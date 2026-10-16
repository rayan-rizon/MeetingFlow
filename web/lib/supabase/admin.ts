import { createClient as createSupabaseClient, type SupabaseClient } from "@supabase/supabase-js";
import { appConfig } from "@/lib/config";

/** Server-only privileged client for trusted account metadata writes.
 * Country is analytics metadata; all plans use USD regardless of location.
 * Returns null when service credentials are absent, including local development.
 * Never import from a Client Component or expose the service key to the browser.
 */
export function createAdminClient(): SupabaseClient | null {
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) return null;

  return createSupabaseClient(appConfig.supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}
