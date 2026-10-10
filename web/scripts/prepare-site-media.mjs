import { createHash } from "node:crypto";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath } from "node:url";

// Use Next's existing image encoder; no additional media service is required.
const require = createRequire(import.meta.url);
const sharp = createRequire(require.resolve("next/package.json"))("sharp");
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const output = path.join(root, "public/media");
await mkdir(output, { recursive: true });

async function publish(name, extension, bytes) {
  const hash = createHash("sha256").update(bytes).digest("hex").slice(0, 16);
  const filename = `${name}.${hash}.${extension}`;
  await writeFile(path.join(output, filename), bytes);
  return `/media/${filename}`;
}

const manifest = {};
for (const name of ["hero", "context", "join", "answer", "report", "invisible", "refine", "screen", "phone"]) {
  const source = name === "hero" ? "meeting-flow-hero" : `site/${name}`;
  const poster = await readFile(path.join(root, `public/videos/${source}.webp`));
  const posterMobile = await sharp(poster).resize({ width: 640, withoutEnlargement: true }).webp({ quality: 85 }).toBuffer();
  manifest[name] = {
    desktop: await publish(name, "mp4", await readFile(path.join(root, `public/videos/${source}.mp4`))),
    mobile: await publish(`${name}-mobile`, "mp4", await readFile(path.join(root, `public/videos/${source}-mobile.mp4`))),
    poster: await publish(name, "webp", poster),
    posterMobile: await publish(`${name}-mobile`, "webp", posterMobile),
  };
}
await mkdir(path.join(root, "lib/generated"), { recursive: true });
await writeFile(path.join(root, "lib/generated/site-media.json"), `${JSON.stringify(manifest, null, 2)}\n`);
console.log(`Prepared ${Object.keys(manifest).length} content-versioned clips and responsive posters.`);
