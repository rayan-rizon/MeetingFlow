import assert from "node:assert/strict";
import { test } from "node:test";
import { initialConsent, installerDetails, isMarketingPath, isTrackingUrlAllowed, parseConsent, publicPageDetails } from "../lib/marketing-tracking";

test("vendor SDKs never load on URLs carrying private parameters", () => {
  for (const suffix of ['?code=secret', '?email=person@example.com', '#access_token=secret', '?utm_source=person@example.com', '?next=/dashboard']) {
    assert.equal(isTrackingUrlAllowed('https://www.meetingflowapp.com/download'+suffix), false);
  }
  assert.equal(isTrackingUrlAllowed('https://www.meetingflowapp.com/download?utm_source=facebook&fbclid=publicClickId#mac'), true);
});

test("tracking excludes private and unknown routes", () => {
  for (const route of ["/dashboard", "/dashboard/billing", "/admin/users/123", "/sign-in", "/auth/callback", "/unknown"]) assert.equal(isMarketingPath(route), false);
  assert.equal(isMarketingPath("/download/"), true);
});
test("only installer links count as downloads", () => {
  assert.equal(installerDetails("https://downloads.meetingflowapp.com/mac/MeetingFlow-latest.dmg")?.platform, "macos");
  for (const url of ["https://www.meetingflowapp.com/download", "https://evil.example/mac/a.dmg", "https://downloads.meetingflowapp.com/not-installer.txt"]) assert.equal(installerDetails(url), null);
  assert.equal(installerDetails("https://downloads.meetingflowapp.com/windows/app.exe?token=secret")?.link_url, "https://downloads.meetingflowapp.com/windows/app.exe");
});
test("malformed or missing cookie choices do not grant permission", () => {
  for (const raw of [null, "bad", '{"analytics":"true","marketing":true}', "{}", "true"]) assert.equal(parseConsent(raw), null);
  assert.deepEqual(parseConsent('{"analytics":false,"marketing":true}'), { analytics: false, marketing: true });
});
test("event payload strips tokens, fragments, and private referrer paths", () => {
  const payload = publicPageDetails("https://www.meetingflowapp.com/download?token=secret&utm_source=facebook&utm_medium=paid_social&utm_campaign=launch#private", "https://example.com/user/private?email=a@example.com");
  assert.deepEqual(payload, { page_location: "https://www.meetingflowapp.com/download", page_path: "/download", page_referrer: "https://example.com", campaign_source: "facebook", campaign_medium: "paid_social", campaign_name: "launch" });
});

// Defaults apply only when there is no valid saved choice.
test("new-visitor defaults enable both channels and preserve saved rejections", () => {
  assert.deepEqual(initialConsent(null), { analytics: true, marketing: true });
  assert.deepEqual(initialConsent('bad'), { analytics: true, marketing: true });
  assert.deepEqual(initialConsent('{"analytics":false,"marketing":false}'), { analytics: false, marketing: false });
  assert.deepEqual(initialConsent('{"analytics":true,"marketing":false}'), { analytics: true, marketing: false });
});
