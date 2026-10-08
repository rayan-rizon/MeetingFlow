# Meeting Flow selected app icon

Selected by the user: Orange inlay (02-satin-inlay.png). Generated using the built-in imagegen tool on 2026-10-08. Original square RGBA source, matte black background, orange inset mark and subtle depth. Production PNG is 1024 x 1024; ICNS contains the macOS size representations. Rejected drafts and redundant iconsets were moved outside the repository.

## Final prompt

Use case: logo-brand. Asset type: one Meeting Flow app-icon concept, square 1:1. Input image is the previous clean orange icon, identity reference. Preserve recognizable robot face, two smiling arch eyes, three dots, circular speech bubble, camera wedge on right, flowing tail. Background: a single matte BLACK rounded-square tile, close to #09090B, evenly inset about 6% from canvas edges, transparent outside tile. Orange #FF5500 remains the only accent. Center the mark optically, equal balanced spacing, logo occupies about 62% of canvas. A contemporary macOS icon with restrained dimensionality, clean geometry and confident silhouette. MOSTLY MATTE, very subtle depth only. User rejected excessive glass: absolutely no glossy plastic, transparent glass tubes, glowing outlines, bloom, neon, chrome, strong specular streaks, bright white bevels, layered nested-square frames, mockup scene, perspective tilt, extra objects, text or watermark. Render ONE icon only, no collage.
Variation 2 — Satin inlay: same robot speech-bubble identity in elegant slightly narrower orange strokes, pressed into the black tile as a shallow orange enamel inlay. Gentle inward shade on the lower inner edge, completely matte finish. Very clean contours and generous negative space; no luminous frame.


## Native macOS composition

`assets/AppIcon.icon/` is the native Icon Composer source. Its glass and translucency are disabled; the selected raster inlay is scaled to 1.16 to extend the original background to the system mask. macOS supplies one outer frame. This removes the nested rounded tile seen when macOS wrapped the legacy ICNS.

The Makefile compiles the icon with actool and packages Assets.car; debug, local release and distribution assembly all include it. CFBundleIconName selects the native icon. The full-size legacy ICNS remains as an older-macOS fallback. Build, launch, strict signature validation and the runtime-resolved icon were verified locally. Rejected concepts are archived outside Git.
