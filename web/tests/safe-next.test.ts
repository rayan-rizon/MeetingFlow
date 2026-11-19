import { test } from "node:test";
import assert from "node:assert/strict";
import { normalizeNextPath, withRequestedPlan } from "../lib/safe-next";

test("local paths pass through unchanged", () => {
  assert.equal(normalizeNextPath("/dashboard/billing?plan=pro#plans"), "/dashboard/billing?plan=pro#plans");
  assert.equal(normalizeNextPath("/a/../b"), "/b");
  assert.equal(normalizeNextPath(null), "/dashboard");
});

test("anything that could leave the site falls back to the dashboard", () => {
  for (const hostile of [
    "//example.test", "/\\example.test", "https://example.test/x", "/a/..//example.test", "/x/..//evil.com/path",
    "/a/../..//evil.com", "/%2e%2e//evil.com", "javascript:alert(1)", "/\n/evil.com", "///evil.com",
  ]) {
    const result = normalizeNextPath(hostile);
    assert.ok(result.startsWith("/") && !result.startsWith("//") && !result.includes("\\"), `${hostile} -> ${result}`);
    assert.doesNotMatch(result, /evil\.com|example\.test/, `${hostile} -> ${result}`);
  }
  assert.equal(withRequestedPlan("/a/..//example.test", "pro"), "/dashboard");
});
