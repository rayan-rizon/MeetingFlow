import { build } from "esbuild";
import { chromium } from "playwright";
import { expect } from "@playwright/test";
import { createServer } from "node:http";
import { once } from "node:events";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const bundle = await build({
  stdin: {
    contents: `import React from 'react'; import {createRoot} from 'react-dom/client'; import {HelpCenter} from './components/help/help-center';
      window.routes=[]; const root=createRoot(document.getElementById('root'));
      window.mount=topics=>root.render(<HelpCenter topics={topics}/>);`,
    resolveDir: root, loader: "tsx",
  },
  bundle: true, write: false, format: "iife", platform: "browser", jsx: "automatic",
  define: { "process.env.NODE_ENV": '"development"' },
  plugins: [{ name: "next-boundaries", setup(builder) {
    builder.onResolve({ filter: /^next\/(link|navigation)$/ }, args => ({ path: args.path, namespace: "stub" }));
    builder.onLoad({ filter: /.*/, namespace: "stub" }, args => ({
      contents: args.path === "next/link"
        ? `import React from 'react'; export default function Link(props) { return <a {...props}/>; }`
        : `export function useRouter() { return { push: path=>window.routes.push(path) }; }`,
      resolveDir: root, loader: "tsx",
    }));
  } }],
});
const server = createServer((req, res) => {
  res.setHeader("Content-Type", req.url === "/bundle.js" ? "text/javascript" : "text/html");
  res.end(req.url === "/bundle.js" ? bundle.outputFiles[0].contents : '<textarea id="other"></textarea><div id="root"></div><script src="/bundle.js"></script>');
}).listen(0, "127.0.0.1");
await once(server, "listening");
const browser = await chromium.launch({ headless: true });
const topics = [
  { id: "audio", title: "Audio", eyebrow: "Sound", blurb: "Audio help", icon: "audio", items: [
    { slug: "mic", symptom: "Microphone quiet", cause: "Check input", steps: ["Select the microphone"], aliases: ["voice"] },
    { slug: "speaker", symptom: "Speaker quiet", cause: "Check microphone settings", steps: ["Adjust volume"] },
  ] },
  { id: "billing", title: "Credits", eyebrow: "Allowance", blurb: "Billing help", icon: "coins", items: [
    { slug: "credits", symptom: "Credits missing", cause: "Check balance", steps: ["Open billing"], aliases: ["tokens"] },
  ] },
];
let passed = 0;
async function check(name, run) {
  const page = await browser.newPage();
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  try {
    await page.goto(`http://127.0.0.1:${server.address().port}`);
    await page.waitForFunction(() => Boolean(window.mount));
    await page.evaluate(topics => window.mount(topics), topics);
    await expect(page.getByRole("searchbox")).toBeVisible();
    await run(page);
    expect(errors).toEqual([]);
    console.log(`PASS ${name}`); passed++;
  } finally { await page.close(); }
}
const results = page => page.locator("[data-help-result]");
try {
  await check("initial view exposes every fix and topic anchor", async page => {
    await expect(results(page)).toHaveCount(3);
    await expect(page.getByRole("navigation", { name: "Help topics" }).getByRole("link").first()).toHaveAttribute("href", "#audio");
    await expect(page.locator("#audio")).toBeVisible();
    await page.getByRole("searchbox").fill("   ");
    await expect(results(page)).toHaveCount(3);
  });
  await check("search ranks symptom above cause and requires all tokens", async page => {
    await page.getByRole("searchbox").fill("MICROPHONE");
    await expect(results(page)).toHaveCount(2);
    await expect(results(page).first()).toHaveAttribute("href", "/help/mic");
    await page.getByRole("searchbox").fill("microphone volume");
    await expect(results(page)).toHaveCount(1);
    await expect(results(page).first()).toHaveAttribute("href", "/help/speaker");
  });
  await check("aliases and popular terms filter the real result links", async page => {
    await page.getByRole("searchbox").fill("tokens");
    await expect(results(page)).toHaveCount(1);
    await expect(results(page).first()).toHaveAttribute("href", "/help/credits");
    await page.getByRole("button", { name: "microphone", exact: true }).click();
    await expect(page.getByRole("searchbox")).toBeFocused();
    await expect(results(page)).toHaveCount(2);
  });
  await check("no results offers support and clearing restores topics", async page => {
    await page.getByRole("searchbox").fill("unmatchedword");
    await expect(page.getByText("Nothing here yet", { exact: true })).toBeVisible();
    await expect(page.getByRole("region", { name: "Search results" }).getByRole("link", { name: "Contact support" })).toHaveAttribute("href", "/contact");
    await page.getByRole("button", { name: "Clear search", exact: true }).first().click();
    await expect(results(page)).toHaveCount(3);
    await expect(page.getByRole("searchbox")).toBeFocused();
  });
  await check("Escape clears then blurs; Enter navigates to the top match; ArrowDown focuses it", async page => {
    const input = page.getByRole("searchbox");
    await input.fill("quiet"); await input.press("ArrowDown");
    await expect(results(page).first()).toBeFocused();
    await input.focus(); await input.press("Enter");
    expect(await page.evaluate(() => window.routes)).toEqual(["/help/mic"]);
    await input.press("Escape"); await expect(input).toHaveValue("");
    await input.press("Escape"); await expect(input).not.toBeFocused();
  });
  await check("slash respects text editing while Ctrl+K selects existing search text", async page => {
    const input = page.getByRole("searchbox");
    await page.keyboard.press("/"); await expect(input).toBeFocused();
    await input.fill("quiet"); await page.keyboard.press("Control+k");
    expect(await input.evaluate(el => [el.selectionStart, el.selectionEnd])).toEqual([0, 5]);
    await page.locator("#other").focus(); await page.keyboard.type("/");
    await expect(page.locator("#other")).toBeFocused();
    await expect(page.locator("#other")).toHaveValue("/");
  });
  console.log(`${passed} help-center browser checks passed`);
} finally { await browser.close(); await new Promise(resolve => server.close(resolve)); }
