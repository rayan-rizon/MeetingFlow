import { build } from "esbuild";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const temp = await mkdtemp(path.join(tmpdir(), "meeting-flow-cloudflare-tests-"));
try {
  const entries = ["cloudflare-policy", "auth-routes", "marketing-tracking", "signup-acquisition", "billing-catalogue", "downloads", "error-states", "software-analytics", "plan-catalogue", "credit-runway", "content-security-policy", "sentry-tunnel", "safe-next", "session-middleware"];
  await build({
    entryPoints: entries.map((entry) => path.join(root, "tests", `${entry}.test.ts`)),
    outdir: temp, outExtension: { ".js": ".mjs" }, bundle: true,
    platform: "node", format: "esm", packages: "external",
    plugins: [{ name: "auth-test-dependencies", setup(builder) {
      builder.onResolve({ filter: /^@supabase\/ssr$/ }, () => ({ path: path.join(root, "tests/support/ssr-stub.ts") }));
      builder.onResolve({ filter: /^@\/lib\/supabase\/(server|admin)$|^@opennextjs\/cloudflare$/ }, () => ({ path: path.join(root, "tests/support/auth-stubs.ts") }));
      builder.onResolve({ filter: /^react$/ }, () => ({ path: pathToFileURL(path.join(root, "node_modules/react/index.js")).href, external: true }));
      builder.onResolve({ filter: /^next\/server$/ }, () => ({ path: pathToFileURL(path.join(root, "node_modules/next/server.js")).href, external: true }));
      builder.onResolve({ filter: /^@\// }, (args) => ({ path: path.join(root, args.path.slice(2) + ".ts") }));
    } }],
  });
  const result = spawnSync(process.execPath, ["--test", ...entries.map((entry) => path.join(temp, `${entry}.test.mjs`))], {
    stdio: "inherit", env: { ...process.env, NEXT_PUBLIC_SUPABASE_URL: "https://example.supabase.co",
      NEXT_PUBLIC_SUPABASE_ANON_KEY: "test-key", NEXT_PUBLIC_SITE_URL: "https://www.meetingflowapp.com" },
  });
  process.exitCode = result.status ?? 1;
} finally { await rm(temp, { recursive: true, force: true }); }
