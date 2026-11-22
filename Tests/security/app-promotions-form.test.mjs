import assert from "node:assert/strict";
import test from "node:test";
import { parsePromotionForm } from "../../web/lib/app-promotions.ts";

const NOW = new Date("2026-11-22T10:00:00Z");
const form = (o = {}) => ({
  style: "strip", title: "30% off Pro", body: "Ends Sunday.", cta_label: "Claim offer",
  cta_url: "https://meetingflowapp.com/pricing", starts_at: "", ends_at: "2026-11-25T23:59",
  platform: "all", audience: "all", priority: "0", dismissible: "on", min_app_version: "", ...o,
});
const parse = (o) => parsePromotionForm(form(o), NOW);
const rejects = (o, field) => {
  const r = parse(o);
  assert.equal(r.ok, false, JSON.stringify(o));
  assert.equal(r.field, field, `${JSON.stringify(o)} -> ${r.field}: ${r.message}`);
};

test("a complete form becomes the exact row the database expects", () => {
  const r = parse();
  assert.equal(r.ok, true);
  assert.deepEqual(r.value, {
    style: "strip", title: "30% off Pro", body: "Ends Sunday.", cta_label: "Claim offer",
    cta_url: "https://meetingflowapp.com/pricing", starts_at: "2026-11-22T10:00:00.000Z",
    ends_at: "2026-11-25T23:59:00.000Z", platform: "all", audience: "all", priority: 0,
    dismissible: true, min_app_version: null, is_active: true,
  });
});

test("the end time is read as UTC, not the server's local zone", () => {
  assert.equal(parse({ ends_at: "2026-11-23T00:00" }).value.ends_at, "2026-11-23T00:00:00.000Z");
});

test("a scheduled start is kept", () => {
  assert.equal(parse({ starts_at: "2026-11-23T08:00", ends_at: "2026-11-30T08:00" }).value.starts_at, "2026-11-23T08:00:00.000Z");
});

test("an offer without a link is fine, with no button label either", () => {
  const r = parse({ cta_label: "", cta_url: "" });
  assert.equal(r.ok, true);
  assert.equal(r.value.cta_url, null);
  assert.equal(r.value.cta_label, null);
});

test("a link needs a label and a label needs a link", () => {
  rejects({ cta_label: "" }, "cta_label");
  rejects({ cta_url: "" }, "cta_url");
});

test("only https links on our own site are accepted", () => {
  for (const url of [
    "http://meetingflowapp.com/pricing", "https://evil.com/", "https://meetingflowapp.com.evil.com/",
    "https://meetingflowapp.com@evil.com/", "javascript:alert(1)", "https://evilmeetingflowapp.com/",
    "https://meetingflowapp.com/a b",
  ]) rejects({ cta_url: url }, "cta_url");
  assert.equal(parse({ cta_url: "https://www.meetingflowapp.com/pricing?promo=BF" }).ok, true);
});

test("text limits match the database", () => {
  rejects({ title: "   " }, "title");
  rejects({ title: "x".repeat(81) }, "title");
  rejects({ body: "x".repeat(201) }, "body");
  rejects({ cta_label: "x".repeat(25) }, "cta_label");
  assert.equal(parse({ title: "x".repeat(80) }).ok, true);
});

test("the window must be in the future, ordered, and at most 120 days", () => {
  rejects({ ends_at: "2026-11-22T09:00" }, "ends_at");
  rejects({ ends_at: "" }, "ends_at");
  rejects({ ends_at: "not a date" }, "ends_at");
  rejects({ starts_at: "2026-11-26T00:00", ends_at: "2026-11-25T00:00" }, "ends_at");
  rejects({ ends_at: "2027-06-01T00:00" }, "ends_at");
});

test("enumerations, priority and version floor are checked", () => {
  rejects({ style: "fullscreen" }, "style");
  rejects({ platform: "linux" }, "platform");
  rejects({ audience: "everyone" }, "audience");
  rejects({ priority: "1000" }, "priority");
  rejects({ priority: "1.5" }, "priority");
  rejects({ min_app_version: "v1" }, "min_app_version");
  assert.equal(parse({ min_app_version: "1.2.3" }).value.min_app_version, "1.2.3");
});

test("an unchecked dismissible box means not dismissible", () => {
  const { dismissible: _, ...rest } = form();
  assert.equal(parsePromotionForm(rest, NOW).value.dismissible, false);
});
