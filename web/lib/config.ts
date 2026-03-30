const fallbackSiteUrl = "http://localhost:3000";
const fallbackAnonKey =
  "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJhcGV3YnZ0eXlzY2Rqcm1wcXhjIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzI4MDc0ODcsImV4cCI6MjA4ODM4MzQ4N30.Xgzchz_WJf7Wen6HSvtIutkgjx3uCMmNc_IRsNphsyY";

function requireEnv(name: string, fallback?: string) {
  const value = process.env[name] ?? fallback;
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

export const appConfig = {
  name: "Meeting Flow",
  supabaseUrl: requireEnv(
    "NEXT_PUBLIC_SUPABASE_URL",
    "https://rapewbvtyyscdjrmpqxc.supabase.co"
  ),
  supabaseAnonKey: requireEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", fallbackAnonKey),
  siteUrl: requireEnv("NEXT_PUBLIC_SITE_URL", fallbackSiteUrl),
  downloads: {
    mac: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_MAC ?? "#",
    windows: process.env.NEXT_PUBLIC_DESKTOP_DOWNLOAD_WINDOWS ?? "#"
  }
};

export function absoluteUrl(path: string) {
  return new URL(path, appConfig.siteUrl).toString();
}
