import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import { appConfig } from "@/lib/config";
import { buildDownloadCta, getReleases } from "@/lib/downloads";

const installer = "https://downloads.meetingflowapp.com/windows/MeetingFlow-win-x64-Setup.exe";
const windowsAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64)";

beforeEach(() => {
  Object.assign(appConfig.downloads, { windows: installer, windowsReady: false, windowsVersion: undefined });
});

test("a configured installer stays unavailable until the release is explicitly enabled", () => {
  assert.equal(getReleases().find((release) => release.id === "windows")?.status, "soon");
  const cta = buildDownloadCta(windowsAgent);
  assert.equal(cta.available, false);
  assert.equal(cta.href, "/download");
});

test("an enabled release offers the Windows installer and x64 requirements", () => {
  Object.assign(appConfig.downloads, { windowsReady: true });
  const cta = buildDownloadCta(windowsAgent);
  assert.equal(cta.available, true);
  assert.equal(cta.href, installer);
  assert.match(cta.detail, /Windows 10.*x64/);
  assert.doesNotMatch(cta.detail, /ARM64/);
});

test("invalid or insecure installer URLs cannot activate a release", () => {
  for (const windows of ["#", "not a URL", "http://example.com/setup.exe", "javascript:alert(1)"]) {
    Object.assign(appConfig.downloads, { windows, windowsReady: true });
    assert.equal(buildDownloadCta(windowsAgent).available, false, windows);
    assert.equal(buildDownloadCta(windowsAgent).href, "/download", windows);
  }
});

test("generic visitors see only platforms that are available", () => {
  assert.doesNotMatch(buildDownloadCta("Linux").detail, /Windows/);
  Object.assign(appConfig.downloads, { windowsReady: true });
  assert.match(buildDownloadCta("Linux").detail, /macOS and Windows/);
});

test("Windows launch does not change the macOS download", () => {
  Object.assign(appConfig.downloads, { windowsReady: true });
  assert.equal(buildDownloadCta("Macintosh").href, appConfig.downloads.mac);
});

test("macOS beta CTA identifies the version and links to its immutable artifact", () => {
  const mac = getReleases().find((release) => release.id === "mac");
  const cta = buildDownloadCta("Macintosh");
  assert.equal(mac?.beta, true);
  assert.equal(mac?.version, appConfig.downloads.macVersion);
  assert.match(cta.detail, /Beta/);
  assert.ok(cta.detail.includes(appConfig.downloads.macVersion));
  assert.equal(cta.href, `https://downloads.meetingflowapp.com/mac/MeetingFlow-${mac?.version}.dmg`);
});


test("Windows download versions require an immutable matching installer filename", () => {
  Object.assign(appConfig.downloads, { windowsReady: true, windowsVersion: "1.2.3" });
  assert.equal(getReleases().find(r => r.id === "windows")?.version, undefined);
  Object.assign(appConfig.downloads, { windows: "https://downloads.meetingflowapp.com/windows/MeetingFlow-1.2.3-win-x64-Setup.exe" });
  assert.equal(getReleases().find(r => r.id === "windows")?.version, "1.2.3");
  Object.assign(appConfig.downloads, { windowsVersion: "1.2.4" });
  assert.equal(getReleases().find(r => r.id === "windows")?.version, undefined);
});
