# Download installation artwork

Approved direction: soft matte objects on charcoal, based on the user's selected B concept. Generated with the built-in imagegen tool. Headings and instructions remain HTML; illustrations are decorative.

## Production files

- `web/public/images/download/open-dmg-v1.webp`
- `web/public/images/download/drag-app-v1.webp`
- `web/public/images/download/audio-access-v1.webp`
- `web/public/images/download/start-meeting-v1.webp`
- `web/public/images/download/meeting-flow-app-icon-v1.webp`

Illustrations are 960 × 640 WebP at quality 80. The authentic app icon is resized directly from `Sources/MeetingFlow/Resources/AppIcon.png` to 384 × 384 WebP at quality 88, retaining alpha. It is rendered separately over the installation artwork so the brand symbol is exact. Next Image supplies responsive sizes, lazy loading and intrinsic aspect ratios.

## Generation prompts

Shared prompt:

```
Use case: precise-object-edit. Asset type: production website installation-card illustration for Meeting Flow on Mac. Input image is the approved design reference. Extract and faithfully recreate ONLY the requested card's illustration as a standalone image, not the entire card or page. Output landscape 3:2 composition with flat neutral charcoal #202020 background edge to edge, soft neutral shadows, centered objects occupying about 75% of canvas height, safe 10% margin. Keep the reference's matte clay material, mild tilt, restrained depth and colors. No heading, card border, step number or body text. No orange glow, neon, scenery, chrome, dramatic shadows or decorative extra objects. Exact recognizable shapes from approved reference.
```

DMG subject: warm off-white disk-image document with softly folded upper-right corner, embossed gray disk outline and lowercase dmg label. Gentle 8-degree tilt, centered with soft shadow.

Applications final edit prompt:

```
Use case: precise-object-edit. Input image 1 is the edit target: the app-to-Applications artwork. Remove ONLY the entire left app tile and its shadow, reconstructing the plain charcoal background in that area. Keep the exact arrow in the middle and blue Applications folder on the right, keep their size, positions, colors, materials, background, lighting and 1536x1024 framing unchanged. The left 40 percent of image must be empty charcoal background, since the authentic existing app icon will be inserted there by the website as a separate native image. No new symbols, no text, no layout shift, no other changes.
```

Audio permissions prompt:

```
Use case: precise-object-edit. Asset type: production website installation-card illustration for Meeting Flow on Mac. Input image is the approved design reference. Extract and faithfully recreate ONLY the requested card's illustration as a standalone image, not the entire card or page. Output landscape 3:2 composition with flat neutral charcoal #202020 background edge to edge, soft neutral shadows, centered objects occupying about 75% of canvas height, safe 10% margin. Keep the reference's matte clay material, mild tilt, restrained depth and colors. No heading, card border, step number or body text. No orange glow, neon, scenery, chrome, dramatic shadows or decorative extra objects. Exact recognizable shapes from approved reference. Subject: THIRD illustration only: two matte charcoal softly rounded permission pills stacked vertically in the center. Top pill has white microphone symbol on left and small green enabled toggle with off-white knob on right. Bottom pill has white speaker symbol on left and identical enabled toggle on right. Match the approved reference's rounded shape, scale and gentle neutral lighting. No words, labels or waveforms. Pills slightly tilted together, balanced centered stack, soft shadow underneath.
```

Meeting overlay prompt:

```
Use case: precise-object-edit. Asset type: production website installation-card illustration for Meeting Flow on Mac. Input image is the approved design reference. Extract and faithfully recreate ONLY the requested card's illustration as a standalone image, not the entire card or page. Output landscape 3:2 composition with flat neutral charcoal #202020 background edge to edge, soft neutral shadows, centered objects occupying about 75% of canvas height, safe 10% margin. Keep the reference's matte clay material, mild tilt, restrained depth and colors. No heading, card border, step number or body text. No orange glow, neon, scenery, chrome, dramatic shadows or decorative extra objects. Exact recognizable shapes from approved reference. Subject: FOURTH illustration only: a small wide matte charcoal overlay panel in the upper center, gently tilted, with a simple row of orange waveform strokes across top and two subdued gray transcript strokes below. Beneath it a narrow off-white matte keyboard shortcut bar bearing exact dark gray "⌥ Space". Match approved reference shapes and gentle neutral lighting. No other words or controls. Balanced centered group, soft neutral shadows. Keyboard text should be accurate Option symbol and Space.
```
