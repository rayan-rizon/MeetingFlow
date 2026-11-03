import { build } from "esbuild";
import { chromium } from "playwright";
import { expect } from "@playwright/test";
import { createServer } from "node:http";
import { once } from "node:events";
import { fileURLToPath } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const bundle = await build({
  stdin: {
    contents: `import React from 'react'; import {createRoot} from 'react-dom/client'; import {PlanSelector} from './components/app/plan-selector';
      const root = createRoot(document.getElementById('root')); let key = 0;
      window.mount = props => root.render(<PlanSelector key={++key} {...props}/>);`,
    resolveDir: root, loader: "tsx",
  },
  bundle: true, write: false, platform: "browser", format: "iife", jsx: "automatic",
  define: { "process.env.NODE_ENV": '"development"' },
  plugins: [{ name: "next-link", setup(builder) {
    builder.onResolve({ filter: /^next\/link$/ }, () => ({ path: "next/link", namespace: "stub" }));
    builder.onLoad({ filter: /.*/, namespace: "stub" }, () => ({
      contents: `import React from 'react'; export default function Link({href,children,...props}) { return <a href={href} {...props}>{children}</a>; }`,
      loader: "tsx", resolveDir: root,
    }));
  } }],
});
const server = createServer((req, res) => {
  res.setHeader("Content-Type", req.url === "/bundle.js" ? "text/javascript" : "text/html");
  res.end(req.url === "/bundle.js" ? bundle.outputFiles[0].contents : '<div id="root"></div><script src="/bundle.js"></script>');
}).listen(0, "127.0.0.1");
await once(server, "listening");
const browser = await chromium.launch({ headless: true });
const base = `http://127.0.0.1:${server.address().port}`;
const plans = [
  { id: "pro", name: "Pro", price_usd_cents: 2999, price_usd_annual_cents: 29999, credit_limit: 50000, usage_limit_minutes: 0 },
  { id: "free", name: "Free", price_usd_cents: 0, credit_limit: 500, usage_limit_minutes: 0 },
  { id: "starter", name: "Starter", price_usd_cents: 1499, price_usd_annual_cents: 14999, credit_limit: 25000, usage_limit_minutes: 0 },
];
let passed = 0;
async function check(name, props, run) {
  const page = await browser.newPage({ reducedMotion: "reduce" });
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  try {
    await page.goto(base);
    await page.waitForFunction(() => Boolean(window.mount));
    await page.evaluate(props => window.mount(props), { plans, currentPlanId: "free", hasPaidPlan: false, ...props });
    await expect(page.getByRole("radiogroup", { name: "Billing interval" })).toBeVisible();
    await run(page);
    expect(errors).toEqual([]);
    console.log(`PASS ${name}`);
    passed++;
  } finally { await page.close(); }
}
const starter = page => page.locator("#plan-starter");
const choose = page => starter(page).getByRole("button");
async function intercept(page, status, body, requests = []) {
  await page.route("**/api/billing/**", async route => {
    requests.push({ url: route.request().url(), body: route.request().postDataJSON(), headers: route.request().headers() });
    await route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) });
  });
}
try {
  await check("paid plans sort by price and retain annual and monthly amounts", {}, async page => {
    await expect(page.locator("article h2")).toHaveText(["Starter", "Pro"]);
    await expect(page.getByRole("radio", { name: "Annual", exact: true })).toHaveAttribute("aria-checked", "true");
    await expect(starter(page)).toContainText("$149.99 billed yearly");
    await page.getByRole("radio", { name: "Monthly", exact: true }).click();
    await expect(starter(page).locator(".sr-only")).toHaveText("$14.99");
    await expect(starter(page)).toContainText("Billed monthly");
  });
  await check("current plan disables checkout and retains both Stripe flows", { currentPlanId: "starter", hasPaidPlan: true }, async page => {
    await expect(choose(page)).toBeDisabled();
    await expect(choose(page)).toHaveText("Your current plan");
    await expect(page.getByPlaceholder("Enter code")).toHaveCount(0);
    const requests = [];
    await intercept(page, 500, {}, requests);
    await page.getByRole("button", { name: "Manage in Stripe" }).click();
    await expect(page.getByRole("alert")).toBeVisible();
    expect(requests[0].body).toEqual({});
    await page.getByRole("button", { name: "Cancel subscription" }).click();
    await expect.poll(() => requests.length).toBe(2);
    expect(requests[1].body).toEqual({ flow: "cancel" });
  });
  await check("cancelling subscription offers renewal through the cancellation portal", { hasPaidPlan: true, cancelling: true }, async page => {
    const requests = [];
    await intercept(page, 500, {}, requests);
    await page.getByRole("button", { name: "Renew subscription" }).click();
    await expect.poll(() => requests.length).toBe(1);
    expect(requests[0].body).toEqual({ flow: "cancel" });
  });
  await check("checkout retains promo and reuses idempotency key on retry", {}, async page => {
    const requests = [];
    await intercept(page, 502, { error: "private provider details" }, requests);
    await page.getByPlaceholder("Enter code").fill(" save10 ");
    await choose(page).click();
    await expect(page.getByRole("alert")).toBeVisible();
    await expect(page.getByRole("alert")).not.toContainText("private provider details");
    expect(requests[0].body).toEqual({ planId: "starter", billingInterval: "annual", expectedPriceCents: 14999, promoCode: "SAVE10" });
    expect(requests[0].headers["idempotency-key"]).toBeTruthy();
    await page.getByRole("button", { name: "Try again" }).click();
    await expect.poll(() => requests.length).toBe(2);
    expect(requests[1].headers["idempotency-key"]).toBe(requests[0].headers["idempotency-key"]);
    await expect(choose(page)).toBeEnabled();
    await page.getByRole("radio", { name: "Monthly", exact: true }).click();
    await choose(page).click();
    await expect.poll(() => requests.length).toBe(3);
    expect(requests[2].body.expectedPriceCents).toBe(1499);
    expect(requests[2].headers["idempotency-key"]).not.toBe(requests[0].headers["idempotency-key"]);
  });
  await check("invalid promo can be edited and cleared", {}, async page => {
    await intercept(page, 400, { error: "Invalid promo code." });
    await page.getByPlaceholder("Enter code").fill("bad");
    await choose(page).click();
    await expect(page.getByPlaceholder("Enter code")).toHaveAttribute("aria-invalid", "true");
    await page.getByRole("button", { name: "Edit promo code" }).click();
    await expect(page.getByPlaceholder("Enter code")).toBeFocused();
    await page.getByRole("button", { name: "Clear promo code" }).click();
    await expect(page.getByRole("alert")).toHaveCount(0);
    await expect(page.getByPlaceholder("Enter code")).toHaveValue("");
  });
  await check("pending checkout disables actions and success navigates", {}, async page => {
    let complete;
    const pending = new Promise(resolve => { complete = resolve; });
    await page.route("**/api/billing/checkout", async route => {
      await pending;
      await route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify({ url: `${base}/checkout-destination` }) });
    });
    await choose(page).click();
    await expect(page.locator("article button:enabled")).toHaveCount(0);
    complete();
    await page.waitForURL("**/checkout-destination");
  });
  await check("requested unknown catalogue plan stays highlighted and selectable", { requestedPlanId: "custom", plans: [...plans, { ...plans[0], id: "custom", name: "Custom" }] }, async page => {
    await expect(page.locator("#plan-custom")).toContainText("Selected");
    await expect(page.locator("#plan-custom").getByRole("button")).toHaveText("Choose Custom");
  });
  console.log(`${passed} plan selector browser checks passed`);
} finally { await browser.close(); await new Promise(resolve => server.close(resolve)); }
