export type SoftwarePlatform = "mac" | "windows";
export type SoftwareVersion = {
  platform: SoftwarePlatform; architecture: string; version: string;
  build: string; channel: string; users: number; devices: number; last_seen: string;
};
export type SoftwareAdoption = {
  generated_at: string; from: string;
  totals: { download_requests: number; app_users: number;
    devices: number; active_24h: number; active_7d: number; active_window: number; meeting_users: number };
  platforms: { platform: SoftwarePlatform; download_requests: number; active_users: number; devices: number }[];
  versions: SoftwareVersion[];
  download_versions: { platform: SoftwarePlatform; architecture: string; version: string | null; channel: string; requests: number }[];
  daily: { day: string; downloads: number; users: number }[];
  accounts: { user_id: string; email: string; full_name: string | null; devices: number; first_seen: string; last_seen: string }[];
};
export const softwarePlatformName = (platform: SoftwarePlatform) => platform === "mac" ? "macOS" : "Windows";
export const softwareVersionName = (version: string | null) => !version || version === "unknown" ? "Not reported" : version;
