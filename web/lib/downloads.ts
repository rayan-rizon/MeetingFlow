import { appConfig } from "@/lib/config";

export type PlatformId = "mac" | "windows" | "linux";
export type ReleaseStatus = "live" | "soon";

export type PlatformRelease = {
  id: PlatformId;
  name: string;
  /** Shown under the button — the actual system floor, not marketing copy. */
  requirement: string;
  href: string;
  status: ReleaseStatus;
  /** User-agent fragments used to guess the visitor's platform. */
  match: RegExp;
};

/**
 * A platform is only "live" when an actual artifact URL is configured. This is
 * derived rather than hard-coded so the site can never advertise a download
 * that resolves to `#`.
 */
export function getReleases(): PlatformRelease[] {
  const mac = appConfig.downloads.mac;
  const windows = appConfig.downloads.windows;

  return [
    {
      id: "mac",
      name: "macOS",
      requirement: "macOS 13 Ventura or later · Apple silicon & Intel",
      href: mac,
      status: mac !== "#" ? "live" : "soon",
      match: /mac|darwin/i,
    },
    {
      id: "windows",
      name: "Windows",
      requirement: "Windows 11 · x64 and ARM64",
      href: windows,
      status: windows !== "#" ? "live" : "soon",
      match: /win/i,
    },
    {
      id: "linux",
      name: "Linux",
      requirement: "Planned — AppImage and .deb",
      href: "#",
      status: "soon",
      match: /linux|x11/i,
    },
  ];
}

/** First shipping platform, used for the single-button CTAs in nav and hero. */
export function getPrimaryRelease(): PlatformRelease | null {
  return getReleases().find((release) => release.status === "live") ?? null;
}

/**
 * Where a "Download" button should point when we only have room for one.
 * Falls back to the download page so the CTA is never a dead `#`.
 */
export function getPrimaryDownloadHref(): string {
  return getPrimaryRelease()?.href ?? "/download";
}

export function detectPlatform(userAgent: string): PlatformId | null {
  return getReleases().find((r) => r.match.test(userAgent))?.id ?? null;
}
