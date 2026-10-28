// Production exports from one geometric SVG master; no generative recoloring.
// Run: node scripts/generate-app-icon.cjs (uses the web workspace's sharp).
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const sharp = require(require.resolve('sharp', { paths: [path.join(root, 'web')] }));
const dir = path.join(root, 'assets/app-icon');
const resources = path.join(root, 'Sources/MeetingFlow/Resources');
const master = fs.readFileSync(path.join(dir, 'mark.svg'), 'utf8');
async function png(source, output, size = 1024) {
  await sharp(Buffer.from(source), { density: 144 }).resize(size, size).png().toFile(output);
}
async function main() {
  // Fail visibly if either product changes its canonical orange.
  const web = fs.readFileSync(path.join(root, 'web/app/globals.css'), 'utf8');
  const native = fs.readFileSync(path.join(root, 'Sources/MeetingFlow/UI/Extensions/Color+Theme.swift'), 'utf8');
  if (!/--color-brand-400:\s*#ff5500/i.test(web) || !native.includes('green: 0x55/255.0')) throw new Error('Reconcile the app/web brand tokens before exporting icons.');
  await png(master, path.join(root, 'assets/AppIcon.icon/Assets/Inlay.png'));
  // Apple's renderer owns the actual macOS corner curve and material effects.
  const developerDir = execFileSync('xcode-select', ['-p'], { encoding: 'utf8' }).trim();
  const ictool = path.resolve(developerDir, '../Applications/Icon Composer.app/Contents/Executables/ictool');
  for (const [mode, rendition] of [['light', 'Default'], ['dark', 'Dark']]) {
    const output = path.join(resources, mode === 'light' ? 'AppIconLight.png' : 'AppIconDark.png');
    execFileSync(ictool, [path.join(root, 'assets/AppIcon.icon'), '--export-image',
      '--output-file', output, '--platform', 'macOS',
      '--rendition', rendition, '--width', '1024', '--height', '1024', '--scale', '1']);
  }
  await png(master, path.join(resources, 'AppLogo.png'));
  const smallMark = await sharp(Buffer.from(master), { density: 144 })
    .trim().resize(256, 256, { fit: 'contain', background: '#00000000' }).png().toBuffer();
  fs.writeFileSync(path.join(resources, 'AppLogoMark.png'), smallMark);
  const embeddedPath = path.join(root, 'Sources/MeetingFlow/UI/Components/AppLogoMarkData.swift');
  const embedded = fs.readFileSync(embeddedPath, 'utf8');
  fs.writeFileSync(embeddedPath, embedded.replace(/static let base64 = """[\s\S]*?"""/, `static let base64 = """\n${smallMark.toString('base64').match(/.{1,116}/g).join('\n')}\n"""`));
  // Legacy ICNS has one appearance. Keep the familiar dark tile there.
  // Inset the system-rendered tile for legacy Dock sizing; never draw our own corners.
  const fallback = await sharp(path.join(resources, 'AppIconDark.png')).resize(928, 928)
    .extend({ top: 48, bottom: 48, left: 48, right: 48, background: '#00000000' }).png().toBuffer();
  fs.writeFileSync(path.join(resources, 'AppIcon.png'), fallback);
  const iconset = path.join(root, '.build/brand-icon.iconset');
  fs.mkdirSync(iconset, { recursive: true });
  for (const size of [16, 32, 128, 256, 512]) {
    await sharp(fallback).resize(size, size).png().toFile(path.join(iconset, `icon_${size}x${size}.png`));
    await sharp(fallback).resize(size * 2, size * 2).png().toFile(path.join(iconset, `icon_${size}x${size}@2x.png`));
  }
  execFileSync('iconutil', ['-c', 'icns', iconset, '-o', path.join(resources, 'AppIcon.icns')]);
  fs.rmSync(iconset, { recursive: true });
  console.log('Exported exact #FF5500 mark, light/dark masters, Icon Composer layer, auth logo, and legacy ICNS.');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
