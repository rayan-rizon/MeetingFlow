import { build } from "esbuild";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const temp = await mkdtemp(path.join(tmpdir(), "mf-content-pages-"));
try {
  const outfile = path.join(temp, "content-pages.test.mjs");
  await build({
    entryPoints: [path.join(root, "tests/content-pages.test.tsx")], outfile,
    mainFields: ["module", "main"], bundle: true, platform: "node", format: "esm", jsx: "automatic",
    plugins: [{ name: "content-page-boundaries", setup(builder) {
      builder.onResolve({ filter: /^@\/lib\/seo-context$|^next\/navigation$/ }, () => ({ path: path.join(root, "tests/support/content-context.ts") }));
      builder.onResolve({ filter: /^next\/image$/ }, () => ({ path: path.join(root, "tests/support/content-image.tsx") }));
      builder.onResolve({ filter: /^next\/link$/ }, () => ({ path: path.join(root, "tests/support/content-link.tsx") }));
      builder.onResolve({ filter: /^(react|react\/jsx-runtime|react-dom\/server)$/ }, args => ({ path: import.meta.resolve(args.path), external: true }));
    } }],
  });
  process.exitCode = spawnSync(process.execPath, ["--test", outfile], { stdio: "inherit", env: { ...process.env, NEXT_PUBLIC_SUPABASE_URL: "https://example.supabase.co", NEXT_PUBLIC_SUPABASE_ANON_KEY: "test-key" } }).status ?? 1;
} finally { await rm(temp, { recursive: true, force: true }); }
