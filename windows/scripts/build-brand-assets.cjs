// Regenerate Windows icon formats from the shared frosted-glass macOS master.
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '../..');
const sharp = require(require.resolve('sharp', { paths: [path.join(root, 'web')] }));
const assets = path.join(root, 'windows/MeetingFlow.WinUI/Assets');
async function exportIcon(master, filename) {
  const sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];
  const frames = await Promise.all(sizes.map(size => sharp(master).resize(size, size, { kernel: 'lanczos3' }).png().toBuffer()));
  const header = Buffer.alloc(6 + 16 * sizes.length);
  header.writeUInt16LE(1, 2); header.writeUInt16LE(sizes.length, 4);
  let offset = header.length;
  frames.forEach((frame, index) => {
    const entry = 6 + index * 16;
    header[entry] = header[entry + 1] = sizes[index] === 256 ? 0 : sizes[index];
    header.writeUInt16LE(1, entry + 4); header.writeUInt16LE(32, entry + 6);
    header.writeUInt32LE(frame.length, entry + 8); header.writeUInt32LE(offset, entry + 12);
    offset += frame.length;
  });
  fs.writeFileSync(path.join(assets, filename), Buffer.concat([header, ...frames]));
  console.log(`Created branded Windows icon (${sizes.join(', ')} px).`);
}
async function main() {
  fs.mkdirSync(assets, { recursive: true });
  for (const mode of ['Light', 'Dark']) {
    await exportIcon(path.join(root, `Sources/MeetingFlow/Resources/AppIcon${mode}.png`), `AppIcon${mode}.ico`);
  }
  fs.copyFileSync(path.join(assets, 'AppIconDark.ico'), path.join(assets, 'AppIcon.ico'));
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
