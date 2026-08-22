import { createClient as createSupabaseClient, type SupabaseClient } from "@supabase/supabase-js";
import { appConfig } from "@/lib/config";

/**
 * Service-role client for the handful of writes a signed-in user must not be
 * able to make for themselves.
 *
 * Right now that is exactly one thing: `profiles.country_code` and
 * `profiles.currency`. Those two columns decide which price list an account
 * checks out against, so they are locked away from the `authenticated` role by
 * a database trigger and written only from here, using a country the hosting
 * platform measured rather than one the client claimed.
 *
 * Returns `null` when `SUPABASE_SERVICE_ROLE_KEY` is not configured, which is
 * the normal state in local development. Callers must treat that as "skip the
 * write", never as a reason to fall back to the user's own client — falling
 * back would hand the privilege straight back to the browser.
 *
 * Never import this from a Client Component. The key grants full read/write
 * across every table and bypasses RLS entirely.
 */
export function createAdminClient(): SupabaseClient | null {
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) return null;

  return createSupabaseClient(appConfig.supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}
