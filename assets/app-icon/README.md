# Production app icon

App-icon appearances use the exact supplied `assets/brand/app-icon-light-original.png` and `app-icon-dark-original.png` artwork. The exporter crops 102px of excess canvas per side, downsamples once to 1024px, and applies the Icon Composer perimeter in a restrained 6px band, preserving the original artwork and color in the center. `assets/AppIcon.xcassets` contains the macOS sizes and dark appearance; Makefile compiles this catalog. The Dock controller and authentication views select the matching runtime PNG. Legacy ICNS and Windows ICO use the dark appearance.

The approved frosted-glass artwork is stored as transparent 1254px PNG masters in `assets/brand/frosted-mark.png` (brand orange) and `assets/brand/frosted-mark-white.png` (control bar). App and web outputs are resized from these approved originals; the logo is not redrawn or recolored by the exporter.

- The orange master is shared by light and dark modes, preserving the same brand color and glass shading.
- The white master is used only on the native orange control-bar backplate.
- Light and dark app-icon tiles use the same orange mark; Icon Composer owns the corner mask and tile appearance.

Run `node scripts/generate-app-icon.cjs`, then `make .build/app-icon/Assets.car`.
The exporter uses sharp from the existing web dependencies, Xcode's Icon Composer renderer, and macOS iconutil.

The exporter refreshes the app icon renditions, AppLogo resources, control-bar mark and embedded fallback, video marks, download icon, and companion icons. Website logos and favicons use `node web/scripts/prepare-brand-assets.mjs`; the Windows ICO uses `node windows/scripts/build-brand-assets.cjs`. These commands update local assets only; they do not publish a release.

Windows exports `AppIconLight.ico` and `AppIconDark.ico` with 16, 24, 32, 48, 64, 128 and 256px frames. WindowHelper selects the matching icon at launch and ThemeManager refreshes it when the theme changes. Onboarding uses the matching shared PNG. The executable, installer and tray retain the dark `AppIcon.ico` fallback because a Windows executable icon does not select an appearance at runtime.
