# Production app icon

The editable source is `mark.svg`. All runtime artwork is exported from this single geometric master. Discarded exploration images and duplicate exports have been removed.

- Brand: `#FF5500`, matching `Color.brandOrange` and web `--color-brand-400`.
- Light native background: pearl gradient `#FAFAFB` to `#EAEAED`, giving the system's white edge highlight visible contrast.
- Dark background: `#0B0B0B`, matching web `--color-surface-raised`.
- Main circular arcs: shared center `(480,465)`, radius `282`, stroke `42`.
- Face outline: `35`; eyes: `28`. Stroke weights reduced 12.5% from the bold revision for clearer small-size rendering.
- Dots: radius `24`, horizontal centers `408,480,552`, y `318`.
- Face and eye arches are symmetric around x `480`.
- Both appearances reuse the same foreground, without geometry regeneration.

Run `node scripts/generate-app-icon.cjs`, then `make .build/app-icon/Assets.car`.
The exporter uses sharp from the existing web dependencies, Xcode's Icon Composer renderer, and macOS iconutil.

The exporter writes `AppIconLight.png` and `AppIconDark.png` directly into `Sources/MeetingFlow/Resources` using Icon Composer's macOS renderer, including system corner masking and material treatment. System rendering can alter displayed colors. Icon Composer uses the transparent `assets/AppIcon.icon/Assets/Inlay.png` layer at scale 1, light/dark backgrounds, and a restrained neutral shadow. Legacy `AppIcon.png` and `AppIcon.icns` keep the dark appearance with a 48px inset at 1024px because ICNS provides a single appearance. The running app's appearance controller selects the appropriate light/dark resource. Intermediate iconset files are removed after export.

Design reference: https://developer.apple.com/design/human-interface-guidelines/app-icons

The export also updates AppIconLight/AppIconDark for the appearance-aware sign-in and About views, AppLogo, and the small AppLogoMark resource plus its compiled Swift fallback. The control bar uses the same identity; menu-bar template rendering retains its existing system color behavior.

These changes affect local app source assets. They do not publish a release or update website assets.
