import { appConfig } from "@/lib/config";

export type PlatformId = "mac" | "windows";
export type ReleaseStatus = "live" | "soon";

export type PlatformRelease = {
  id: PlatformId;
  name: string;
  beta?: boolean;
  version?: string;
  /** Shown under the button — the actual system floor, not marketing copy. */
  requirement: string;
  href: string;
  status: ReleaseStatus;
  /** User-agent fragments used to guess the visitor's platform. */
  match: RegExp;
};

function isSecureDownload(href: string): boolean {
  try { return new URL(href).protocol === "https:"; }
  catch { return false; }
}

/** A mutable "latest" alias cannot establish which installer was served. */
function taggedWindowsVersion(href: string, version: string | undefined) {
  if (!version || !/^[A-Za-z0-9][A-Za-z0-9._+\-]{0,63}$/.test(version)) return undefined;
  try { return new URL(href).pathname.endsWith(`/MeetingFlow-${version}-win-x64-Setup.exe`) ? version : undefined; }
  catch { return undefined; }
}

/**
 * A platform is only "live" when an actual artifact URL is configured. This is
 * derived rather than hard-coded so the site can never advertise a download
 * that resolves to `#`.
 *
 * Only the two platforms we actually build for are listed. Linux used to sit
 * here as "planned", which put a third card on the download page and let a
 * Linux visitor be told their build was "coming soon" — a roadmap commitment
 * nobody had made. An unrecognised platform now falls through to the generic
 * call to action instead.
 */
export function getReleases(): PlatformRelease[] {
  const mac = appConfig.downloads.mac;
  const windows = appConfig.downloads.windows;

  return [
    {
      id: "mac",
      name: "macOS",
      beta: true,
      version: appConfig.downloads.macVersion,
      requirement: "macOS 14 Sonoma or later · Apple silicon (M1/M2/M3/M4)",
      href: mac,
      status: mac !== "#" ? "live" : "soon",
      match: /mac|darwin/i,
    },
    {
      id: "windows",
      name: "Windows",
      version: taggedWindowsVersion(windows, appConfig.downloads.windowsVersion),
      requirement: "Windows 10 (2004) or later · x64",
      href: windows,
      // Gated on the explicit ship switch as well as the URL: see
      // appConfig.downloads.windowsReady.
      status: isSecureDownload(windows) && appConfig.downloads.windowsReady ? "live" : "soon",
      match: /win/i,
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

/**
 * What the single "get the app" call to action should say and do for one
 * visitor, resolved from their platform.
 *
 * The app used to show both platform marks side by side everywhere, which
 * asks the reader to identify their own operating system before they can act
 * — and worse, offered a Windows build that does not exist yet. This resolves
 * the question once, on the server, from the User-Agent header: a Mac visitor
 * gets a real download, a Windows visitor is told plainly that their build is
 * coming, and anyone we cannot place is sent to the download page to choose.
 */
export type DownloadCta = {
  platform: PlatformId | null;
  /** False when there is nothing to hand this visitor yet. */
  available: boolean;
  label: string;
  /** Short line for surfaces with room for one. */
  detail: string;
  href: string;
  /** Internal landing page that explains the install before handing off to the artifact. */
  pageHref: string;
};

export function getDownloadPageHref(platform: PlatformId): string {
  return `/download?os=${platform === "mac" ? "mac-arm64" : "windows-x64"}`;
}

export function buildDownloadCta(userAgent: string): DownloadCta {
  const platform = detectPlatform(userAgent);
  const releases = getReleases();
  const release = releases.find((item) => item.id === platform) ?? null;

  if (release && release.status === "live") {
    return {
      platform: release.id,
      available: true,
      label: `Download for ${release.name}`,
      detail: `${release.beta ? `${release.version} · Beta · ` : ""}${release.requirement}`,
      href: release.href,
      pageHref: getDownloadPageHref(release.id),
    };
  }

  if (release) {
    return {
      platform: release.id,
      available: false,
      label: `${release.name} — coming soon`,
      detail: `The ${release.name} download is not available yet.`,
      href: "/download",
      pageHref: `/download#${release.id}`,
    };
  }

  const available = releases.filter((item) => item.status === "live");
  return {
    platform: null,
    available: available.length > 0,
    label: "Get the desktop app",
    detail: available.length ? `Available for ${available.map((item) => item.name).join(" and ")}.` : "Desktop downloads are coming soon.",
    href: "/download",
    pageHref: "/download",
  };
}


/** Every website installer handoff passes through the first-party counter. */
export function getInstallerDownloadHref(platform: PlatformId) {
  return `/api/download/${platform}`;
}
