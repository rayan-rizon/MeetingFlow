import {
  assertEquals,
  assertStringIncludes,
  assertThrows,
} from "jsr:@std/assert@1";
import { renderEmailDocument } from "./email-layout.ts";
import {
  renderLifecycleEmail,
  retryableEmailStatus,
} from "./lifecycle-email.ts";
Deno.test("email escapes untrusted plan names and has a plain-text alternative", () => {
  const e = renderLifecycleEmail("plan_changed", {
    plan: '<script>alert("x")</script>',
  });
  assertEquals(e.html.includes("<script>"), false);
  assertStringIncludes(e.html, "&lt;script&gt;");
  assertStringIncludes(
    e.text,
    "https://www.meetingflowapp.com/dashboard/billing",
  );
  assertStringIncludes(e.html, 'lang="en"');
});
Deno.test("receipts format the actual payment currency and amount", () => {
  assertStringIncludes(
    renderLifecycleEmail("credits_purchased", {
      credits: 400,
      amount_cents: 499,
      currency: "USD",
    }).text,
    "$4.99",
  );
  assertStringIncludes(
    renderLifecycleEmail("subscription_renewed", {
      plan: "pro",
      amount_cents: 1299,
      currency: "USD",
      period_end: "2026-11-09T00:00:00Z",
    }).text,
    "November 9, 2026",
  );
  assertThrows(() => renderLifecycleEmail("unknown", {}));
});
Deno.test("only transient provider errors retry", () => {
  for (const s of [409, 429, 500, 503]) {
    assertEquals(retryableEmailStatus(s), true);
  }
  for (const s of [400, 401, 403, 422]) {
    assertEquals(retryableEmailStatus(s), false);
  }
});

Deno.test("professional layout has summary, preheader, mobile and email-client fallbacks", () => {
  const e = renderLifecycleEmail("subscription_renewed", {
    plan: "pro",
    amount_cents: 1299,
    currency: "USD",
    period_end: "2026-11-09T00:00:00Z",
  });
  assertStringIncludes(e.html, '<div lang="en" dir="ltr">');
  assertStringIncludes(e.html, "mso-hide:all");
  assertStringIncludes(e.html, "<!--[if mso]>");
  assertStringIncludes(e.html, "#101010");
  assertStringIncludes(e.html, "Amount paid");
  assertStringIncludes(e.html, "View billing");
  assertStringIncludes(e.text, "Plan: Pro");
  assertEquals((e.html.match(/<h1 /g) || []).length, 1);
});

Deno.test("compiled React Email preserves escaped values and removes absent actions", () => {
  const html = renderEmailDocument({
    title: "Verify",
    heading: "Verify",
    preheader: "Secure code",
    body: "MF_SLOT_CODE <script>",
    code: "123456",
    note: "Do not share this code",
  });
  assertStringIncludes(html, "MF_SLOT_CODE &lt;script&gt;");
  assertEquals(html.includes("MF_ACTION_"), false);
  assertEquals(html.includes('href=""'), false);
  assertStringIncludes(html, "display:none");
  assertStringIncludes(html, "123456");
});
