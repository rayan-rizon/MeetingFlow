const fallbackSiteUrl = "http://localhost:3000";

/**
 * Validates and retrieves an environment variable.
 * Using static access for NEXT_PUBLIC_ variables is required for client-side Next.js compatibility.
 */
export const appConfig = {
  name: "Meeting Flow",
  supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL!,
  supabaseAnonKey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
  siteUrl: process.env.NEXT_PUBLIC_SITE_URL ?? fallbackSiteUrl,
  downloads: {
    mac: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC ?? "#",
    windows: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS ?? "#",
  },
} as const;

// Runtime validation for critical variables (server-side check)
if (typeof window === "undefined") {
  if (!appConfig.supabaseUrl) throw new Error("Missing NEXT_PUBLIC_SUPABASE_URL");
  if (!appConfig.supabaseAnonKey) throw new Error("Missing NEXT_PUBLIC_SUPABASE_ANON_KEY");
}

export function absoluteUrl(path: string) {
  return new URL(path, appConfig.siteUrl).toString();
}
