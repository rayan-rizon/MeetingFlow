const fallbackSiteUrl = "http://localhost:3000";

/**
 * Static access (`process.env.NEXT_PUBLIC_X`) is required — Next inlines these
 * at build time, so they cannot be read through a dynamic key.
 */
export const appConfig = {
  name: "Meeting Flow",
  supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL!,
  supabaseAnonKey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
  siteUrl: process.env.NEXT_PUBLIC_SITE_URL ?? fallbackSiteUrl,
  supportEmail: process.env.NEXT_PUBLIC_SUPPORT_EMAIL ?? "",
  downloads: {
    mac: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC ?? "#",
    windows: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS ?? "#",
  },
} as const;

// Fail loudly at boot rather than at the first broken query.
if (typeof window === "undefined") {
  if (!appConfig.supabaseUrl) throw new Error("Missing NEXT_PUBLIC_SUPABASE_URL");
  if (!appConfig.supabaseAnonKey)
    throw new Error("Missing NEXT_PUBLIC_SUPABASE_ANON_KEY");
}

export function absoluteUrl(path: string) {
  return new URL(path, appConfig.siteUrl).toString();
}
