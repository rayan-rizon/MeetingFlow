import { cp, readdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";

// OpenNext copies Node middleware dependencies from this trace before bundling
// them. Its ESM resolution needs files that Next's CommonJS trace doesn't list.
const esmRoot = path.resolve("node_modules/@opentelemetry/api/build/esm");
await cp(esmRoot, path.resolve(".next/standalone/node_modules/@opentelemetry/api/build/esm"), { recursive: true });

for (const name of ["middleware", "instrumentation"]) {
  const tracePath = path.resolve(`.next/server/${name}.js.nft.json`);
  let trace;
  try {
    trace = JSON.parse(await readFile(tracePath, "utf8"));
  } catch (error) {
    if (error.code === "ENOENT") continue;
    throw error;
  }
  const files = new Set(trace.files);
  async function includeDirectory(directory) {
    for (const entry of await readdir(directory, { withFileTypes: true })) {
      const filename = path.join(directory, entry.name);
      if (entry.isDirectory()) await includeDirectory(filename);
      else if (entry.name.endsWith(".js")) {
        files.add(path.relative(path.dirname(tracePath), filename).split(path.sep).join("/"));
      }
    }
  }
  await includeDirectory(esmRoot);
  trace.files = [...files];
  await writeFile(tracePath, JSON.stringify(trace));
}
