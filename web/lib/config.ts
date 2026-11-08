import { LEGAL_ENTITY } from "@/lib/legal";

const fallbackSiteUrl =
  process.env.NODE_ENV === "production"
    ? "https://www.meetingflowapp.com"
    : "http://localhost:3000";

/**
 * Static access (`process.env.NEXT_PUBLIC_X`) is required — Next inlines these
 * at build time, so they cannot be read through a dynamic key.
 */
export const appConfig = {
  name: "Meeting Flow",
  supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL!,
  supabaseAnonKey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
  siteUrl: process.env.NEXT_PUBLIC_SITE_URL ?? fallbackSiteUrl,
  // Keep the contact surface usable when a deployment omits the optional
  // override. Legal pages already use this canonical support address.
  supportEmail: process.env.NEXT_PUBLIC_SUPPORT_EMAIL ?? LEGAL_ENTITY.supportEmail,
  downloads: {
    // Versioned beta artifact: the website and installed app identify the same build.
    // Deliberately not env-driven: a stale NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC
    // in a deployment once pointed the button at a placeholder domain.
    mac: "https://downloads.meetingflowapp.com/mac/MeetingFlow-1.0.1-beta.11.dmg" as string,
    macVersion: "1.0.1-beta.11",
    windows: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS?.trim() || "https://downloads.meetingflowapp.com/windows/MeetingFlow-win-x64-Setup.exe",
    /**
     * A configured Windows URL is not the same as a shipped Windows build —
     * the artifact can exist in storage long before it is ready to hand out.
     * Ship-readiness is an explicit decision, so it gets its own switch and
     * defaults to closed; set this to "true" on the day it launches.
     */
    windowsVersion: process.env.NEXT_PUBLIC_DESKTOP_WINDOWS_VERSION?.trim() || undefined,
    windowsReady: process.env.NEXT_PUBLIC_DESKTOP_WINDOWS_READY === "true",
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
