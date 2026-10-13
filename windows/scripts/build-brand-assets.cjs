// Regenerate Windows icon formats from the macOS master and the optical SVG mark.
const fs = require('node:fs');
const path = require('node:path');
const sharp = require('sharp');
const root = path.resolve(__dirname, '../..');
const assets = path.join(root, 'windows/MeetingFlow.WinUI/Assets');
async function main() {
  fs.mkdirSync(assets, { recursive: true });
  const master = path.join(root, 'Sources/MeetingFlow/Resources/AppIcon.png');
  const sizes = [16, 24, 32, 48, 64, 128, 256];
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
  fs.writeFileSync(path.join(assets, 'AppIcon.ico'), Buffer.concat([header, ...frames]));
  const svg = fs.readFileSync(path.join(assets, 'AppLogoMark.svg'), 'utf8');
  await sharp(Buffer.from(svg.replaceAll('#FFFAED', '#FF5500')), { density: 384 }).resize(256, 256, { fit: 'contain', background: '#00000000' }).png().toFile(path.join(assets, 'AppTrayMark.png'));
  console.log(`Created branded Windows icon (${sizes.join(', ')} px) and tray mark.`);
}
main().catch(error => { console.error(error.message); process.exitCode = 1; });
