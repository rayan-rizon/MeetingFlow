import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { GET as handoff, HEAD } from "../app/api/download/[platform]/route";
import { getReleases } from "../lib/downloads";
import { downloadEvent } from "../lib/software-downloads";
import { appConfig } from "../lib/config";
import { installerDetails, isTrackingUrlAllowed } from "../lib/marketing-tracking";
import { authState } from "./support/auth-stubs";

async function GET(request: Request, context: { params: Promise<{ platform: string }> }) {
  const response = await handoff(request, context);
  await Promise.all(authState.background);
  authState.background = [];
  return response;
}

const base = "https://www.meetingflowapp.com/api/download/";
const req = (platform = "mac", headers: Record<string, string> = {}) => new Request(base + platform + "?version=fake&url=https://evil.example", {
  headers: { "cf-connecting-ip": "203.0.113.1", ...headers },
});
const context = (platform = "mac") => ({ params: Promise.resolve({ platform }) });
beforeEach(() => {
  authState.background = [];
  authState.downloadWrites = []; authState.downloadError = null; authState.adminAvailable = true; authState.claims = null;
  authState.env.AUTH_RATE_LIMITER = { async limit() { return { success: true }; } };
  Object.assign(appConfig.downloads, { windowsReady: false });
});

test("installer handoff records catalogue-owned version data without account or browser metadata", async () => {
  authState.claims = { sub: "authenticated-user" };
  const response = await GET(req("mac", { cookie: "sb-example-auth-token=token" }), context());
  assert.equal(response.status, 307);
  assert.equal(response.headers.get("location"), appConfig.downloads.mac);
  assert.match(response.headers.get("cache-control")!, /no-store/);
  assert.equal(authState.downloadWrites.length, 1);
  const row = authState.downloadWrites[0];
  assert.equal(row.version, appConfig.downloads.macVersion);
  assert.equal(row.platform, "mac"); assert.equal(row.architecture, "arm64"); assert.equal(row.channel, "stable");
  assert.ok(!("user_id" in row));
  assert.equal(row.artifact_path, new URL(appConfig.downloads.mac).pathname);
  assert.deepEqual(Object.keys(row).sort(), ["event_id", "platform", "architecture", "version", "channel", "artifact_path"].sort());
});

test("repeat clicks share an event ID for the same release; a new release gets a new event", async () => {
  const first = await GET(req(), context());
  const cookie = first.headers.get("set-cookie")!.split(";")[0];
  await GET(req("mac", { cookie }), context());
  assert.equal(authState.downloadWrites[0].event_id, authState.downloadWrites[1].event_id);
  const release = getReleases()[0];
  const changed = downloadEvent(req("mac", { cookie }), { ...release, version: "2.0.0" });
  assert.notEqual(changed?.row.event_id, authState.downloadWrites[0].event_id);
});

test("HEAD, prefetch, bots, denied analytics and disabled platforms never count", async () => {
  await HEAD(new Request(base + "mac", { method: "HEAD" }), context());
  const excludedHeaders: Record<string, string>[] = [{ purpose: "prefetch" }, { "sec-purpose": "prefetch;prerender" }, { "user-agent": "Googlebot" }, { cookie: "mf-download-analytics=0" }];
  for (const headers of excludedHeaders) {
    const response = await GET(req("mac", headers), context());
    assert.equal(response.status, 307);
    assert.equal(response.headers.get("set-cookie"), null);
  }
  assert.equal((await GET(req("windows"), context("windows"))).status, 404);
  assert.equal((await GET(req("linux"), context("linux"))).status, 404);
  assert.equal(authState.downloadWrites.length, 0);
});

test("analytics outage, missing credentials and rate limiting preserve installer delivery", async () => {
  authState.downloadError = { code: "42P01" };
  const response = await GET(req(), context());
  assert.equal(response.status, 307); assert.ok(response.headers.get("set-cookie"));
  authState.downloadWrites = []; authState.adminAvailable = false;
  assert.equal((await GET(req(), context())).status, 307);
  authState.adminAvailable = true;
  authState.env.AUTH_RATE_LIMITER = { async limit() { return { success: false }; } };
  assert.equal((await GET(req(), context())).status, 307);
  assert.equal(authState.downloadWrites.length, 0);
});

test("download analytics excludes navigation links and recognises only live installer routes", () => {
  assert.equal(installerDetails(base + "mac")?.platform, "macos");
  assert.equal(installerDetails(base + "windows"), null);
  assert.equal(installerDetails("https://evil.example/api/download/mac"), null);
  assert.ok(isTrackingUrlAllowed("https://www.meetingflowapp.com/download?os=mac-arm64"));
  assert.ok(!isTrackingUrlAllowed("https://www.meetingflowapp.com/download?os=private-token"));
});

test("a pending analytics write does not hold the installer redirect", async () => {
  let release!: () => void;
  const pending = new Promise<void>(resolve => { release = resolve; });
  authState.env.AUTH_RATE_LIMITER = { async limit() { await pending; return { success: true }; } };
  const response = await handoff(req(), context());
  assert.equal(response.status, 307);
  assert.equal(authState.downloadWrites.length, 0);
  release();
  await Promise.all(authState.background);
  assert.equal(authState.downloadWrites.length, 1);
});
