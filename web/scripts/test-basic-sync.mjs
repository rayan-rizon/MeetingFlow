import { build } from "esbuild";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const temporary = await mkdtemp(path.join(tmpdir(), "mf-basic-sync-test-"));
try {
  const outfile = path.join(temporary, "basic-sync.test.mjs");
  await build({ entryPoints: [path.join(root, "tests/basic-sync.test.ts")], outfile, bundle: true, platform: "node", format: "esm", packages: "external",
    plugins: [{ name: "sync-test-boundary", setup(builder) {
      builder.onResolve({ filter: /^@\/lib\/supabase\/client$/ }, () => ({ path: path.join(root, "tests/support/basic-sync-client-stub.ts") }));
      builder.onResolve({ filter: /^@\// }, args => ({ path: path.join(root, args.path.slice(2) + ".ts") }));
    } }],
  });
  process.exitCode = spawnSync(process.execPath, ["--test", outfile], { stdio: "inherit", env: { ...process.env, NEXT_PUBLIC_SUPABASE_URL: "https://example.supabase.co", NEXT_PUBLIC_SUPABASE_ANON_KEY: "test-key" } }).status ?? 1;
} finally { await rm(temporary, { recursive: true, force: true }); }
