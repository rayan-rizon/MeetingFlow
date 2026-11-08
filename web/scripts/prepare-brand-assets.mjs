import sharp from "sharp";
import { mkdir, writeFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";

const root = new URL("../", import.meta.url);
const output = new URL("public/brand/", root);
await mkdir(output, { recursive: true });
const source = fileURLToPath(new URL("../../assets/brand/frosted-mark.png", import.meta.url));
const resizeMark = (image, size, margin = Math.max(2, Math.round(size * 0.04))) => image
  .trim({ background: { r: 0, g: 0, b: 0, alpha: 0 }, threshold: 8 })
  .resize(size - margin * 2, size - margin * 2, {
    fit: "contain", kernel: "lanczos3", background: { r: 0, g: 0, b: 0, alpha: 0 },
  })
  .extend({ top: margin, bottom: margin, left: margin, right: margin, background: { r: 0, g: 0, b: 0, alpha: 0 } });
// Render every target size directly from the vector-derived master to avoid
// repeated resampling on small favicons and header marks.
for (const size of [32, 64, 96, 128, 192, 256, 512]) {
  await resizeMark(sharp(source), size).webp({ quality: 96, alphaQuality: 100, effort: 6 })
    .toFile(fileURLToPath(new URL(`logo-${size}.webp`, output)));
}
for (const [name, size] of [["icon.png", 512], ["apple-touch-icon.png", 180]]) {
  await resizeMark(sharp(source), size).png({ compressionLevel: 9 })
    .toFile(fileURLToPath(new URL(`public/${name}`, root)));
}
const favicon = await resizeMark(sharp(source), 32, 1).png().toBuffer();
const header = Buffer.alloc(22);
header.writeUInt16LE(1, 2); header.writeUInt16LE(1, 4);
header[6] = 32; header[7] = 32;
header.writeUInt16LE(1, 10); header.writeUInt16LE(32, 12);
header.writeUInt32LE(favicon.length, 14); header.writeUInt32LE(22, 18);
const ico = Buffer.concat([header, favicon]);
await writeFile(new URL("public/favicon.ico", root), ico);
console.log("Prepared frosted brand assets: WebP 32–512px, PNG icons, and favicon.");
