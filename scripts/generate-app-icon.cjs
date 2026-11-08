// Production exports from the approved transparent frosted-glass artwork.
// Run: node scripts/generate-app-icon.cjs (uses the web workspace's sharp).
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const root = path.resolve(__dirname, '..');
const sharp = require(require.resolve('sharp', { paths: [path.join(root, 'web')] }));
const resources = path.join(root, 'Sources/MeetingFlow/Resources');
const master = path.join(root, 'assets/brand/frosted-mark.png');
const whiteMaster = path.join(root, 'assets/brand/frosted-mark-white.png');
async function png(source, output, size, { padding = 0, trim = false } = {}) {
  let image = sharp(source);
  if (trim) image = image.trim({ background: { r: 0, g: 0, b: 0, alpha: 0 }, threshold: 8 });
  await image.resize(size - padding * 2, size - padding * 2, { fit: 'contain', background: '#00000000', kernel: 'lanczos3' })
    .extend({ top: padding, bottom: padding, left: padding, right: padding, background: '#00000000' })
    .png({ compressionLevel: 9 }).toFile(output);
}
async function renderNativeEdge(mode, artwork, output) {
  const work = path.join(root, `.build/icon-surface-${mode}.icon`);
  fs.mkdirSync(path.join(work, 'Assets'), { recursive: true });
  fs.copyFileSync(artwork, path.join(work, 'Assets/Artwork.png'));
  const settings = JSON.parse(fs.readFileSync(path.join(root, 'assets/AppIcon.icon/icon.json'), 'utf8'));
  settings.groups[0].layers[0]['image-name'] = 'Artwork.png';
  settings.groups[0].shadow.opacity = 0;
  fs.writeFileSync(path.join(work, 'icon.json'), JSON.stringify(settings));
  const developerDir = execFileSync('xcode-select', ['-p'], { encoding: 'utf8' }).trim();
  const renderer = path.resolve(developerDir, '../Applications/Icon Composer.app/Contents/Executables/ictool');
  const surface = path.join(work, 'surface.png');
  execFileSync(renderer, [work, '--export-image', '--output-file', surface,
    '--platform', 'macOS', '--rendition', 'Default', '--width', '1024', '--height', '1024', '--scale', '1']);
  // Keep only the system-rendered perimeter. The supplied orange artwork inside
  // remains untouched by Icon Composer's lighting and color treatment.
  const insetAlpha = await sharp(path.join(root, 'assets/brand/native-icon-mask.png'))
    .resize(1012, 1012).extend({ top: 6, bottom: 6, left: 6, right: 6, background: '#000000' })
    .toColourspace('b-w').raw().toBuffer();
  const center = await sharp(artwork)
    .joinChannel(insetAlpha, { raw: { width: 1024, height: 1024, channels: 1 } }).png().toBuffer();
  await sharp(surface).composite([{ input: center }]).png({ compressionLevel: 9 }).toFile(output);
  fs.rmSync(work, { recursive: true, force: true });
}
async function exportAppearanceIcons() {
  // Preserve the supplied artwork and its own lighting. Crop only the generous
  // outer canvas so the symbol occupies about 70% of the native icon tile.
  for (const mode of ['light', 'dark']) {
    await sharp(path.join(root, `assets/brand/app-icon-${mode}-original.png`))
      .extract({ left: 102, top: 102, width: 1050, height: 1050 })
      .resize(1024, 1024, { kernel: 'lanczos3', withoutEnlargement: true })
      .png({ compressionLevel: 9 })
      .toFile(path.join(root, `assets/AppIcon.icon/Assets/${mode === 'light' ? 'Inlay' : 'InlayDark'}.png`));
  }
  const catalog = path.join(root, 'assets/AppIcon.xcassets/AppIcon.appiconset');
  fs.mkdirSync(catalog, { recursive: true });
  const images = [];
  for (const mode of ['light', 'dark']) {
    const output = path.join(resources, mode === 'light' ? 'AppIconLight.png' : 'AppIconDark.png');
    await renderNativeEdge(mode,
      path.join(root, `assets/AppIcon.icon/Assets/${mode === 'light' ? 'Inlay' : 'InlayDark'}.png`), output);
    for (const size of [16, 32, 128, 256, 512]) {
      for (const scale of [1, 2]) {
        const filename = `${mode}-${size}@${scale}x.png`;
        await sharp(output).resize(size * scale).png().toFile(path.join(catalog, filename));
        images.push({ idiom: 'mac', size: `${size}x${size}`, scale: `${scale}x`, filename,
          ...(mode === 'dark' ? { appearances: [{ appearance: 'luminosity', value: 'dark' }] } : {}) });
      }
    }
  }
  fs.writeFileSync(path.join(catalog, 'Contents.json'), JSON.stringify({ images, info: { author: 'xcode', version: 1 } }, null, 2) + '\n');
}
async function main() {
  await exportAppearanceIcons();
  await png(master, path.join(resources, 'AppLogo.png'), 1024, { padding: 48, trim: true });
  await png(master, path.join(resources, 'AppLogoMark.png'), 512, { padding: 8, trim: true });
  await png(whiteMaster, path.join(resources, 'FrostedControlBarLogo.png'), 512, { padding: 8, trim: true });
  const controlBarMark = fs.readFileSync(path.join(resources, 'FrostedControlBarLogo.png'));
  for (const videoMark of [
    path.join(root, 'videos/meeting-flow-hero/assets/native-logo.png'),
    path.join(root, 'videos/meeting-flow-hero-mobile/assets/native-logo.png'),
  ]) fs.copyFileSync(path.join(resources, 'AppLogoMark.png'), videoMark);
  const embeddedPath = path.join(root, 'Sources/MeetingFlow/UI/Components/AppLogoMarkData.swift');
  const embedded = fs.readFileSync(embeddedPath, 'utf8');
  fs.writeFileSync(embeddedPath, embedded.replace(/static let base64 = """[\s\S]*?"""/, `static let base64 = """\n${controlBarMark.toString('base64').match(/.{1,116}/g).join('\n')}\n"""`));
  // Legacy ICNS has one appearance. Keep the familiar dark tile there.
  // Inset the system-rendered tile for legacy Dock sizing; never draw our own corners.
  const fallback = await sharp(path.join(resources, 'AppIconDark.png')).resize(928, 928)
    .extend({ top: 48, bottom: 48, left: 48, right: 48, background: '#00000000' }).png().toBuffer();
  fs.writeFileSync(path.join(resources, 'AppIcon.png'), fallback);
  const downloadIcon = path.join(root, 'web/public/images/download/meeting-flow-app-icon-v1.webp');
  await sharp(fallback).resize(384, 384, { kernel: 'lanczos3' }).webp({ quality: 88, alphaQuality: 100 }).toFile(downloadIcon);
  const companionPath = path.join(resources, 'companion.html');
  const companion = fs.readFileSync(companionPath, 'utf8');
  const hasCompanionIcons = /<link rel="icon" type="image\/png" href="data:image\/png;base64,[^"]+">/.test(companion)
    && /<link rel="apple-touch-icon" href="data:image\/png;base64,[^"]+">/.test(companion);
  if (!hasCompanionIcons) throw new Error('Could not find companion app icon data URIs to refresh.');
  const iconData = (await sharp(path.join(resources, 'AppIcon.png')).resize(180, 180)
    .png({ compressionLevel: 9 }).toBuffer()).toString('base64');
  const updatedCompanion = companion
    .replace(
      /<link rel="icon" type="image\/png" href="data:image\/png;base64,[^"]+">/,
      `<link rel="icon" type="image/png" href="data:image/png;base64,${iconData}">`,
    )
    .replace(
    /<link rel="apple-touch-icon" href="data:image\/png;base64,[^"]+">/,
    `<link rel="apple-touch-icon" href="data:image/png;base64,${iconData}">`,
    );
  fs.writeFileSync(companionPath, updatedCompanion);
  const iconset = path.join(root, '.build/brand-icon.iconset');
  fs.mkdirSync(iconset, { recursive: true });
  for (const size of [16, 32, 128, 256, 512]) {
    await sharp(fallback).resize(size, size).png().toFile(path.join(iconset, `icon_${size}x${size}.png`));
    await sharp(fallback).resize(size * 2, size * 2).png().toFile(path.join(iconset, `icon_${size}x${size}@2x.png`));
  }
  execFileSync('iconutil', ['-c', 'icns', iconset, '-o', path.join(resources, 'AppIcon.icns')]);
  fs.rmSync(iconset, { recursive: true });
  console.log('Exported the approved orange and white frosted artwork to app assets.');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
