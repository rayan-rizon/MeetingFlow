# Meeting Flow hero demo

Silent 19-second native-app demonstration created with HyperFrames 0.8.145.
Desktop: 1440 × 900. Phone companion composition: ../meeting-flow-hero-mobile, 720 × 1000.

The native UI is reconstructed from ControlBarView.swift, UnifiedView.swift,
OverlayView.swift, TranscriptPanelView.swift and the screenshots in assets/screenshots.
This is an animated product demonstration with sample conversation, not a screen recording.
The system font and AppLogoMark match the native app. Licensed talking footage by Theo Decker / Pexels provides the call backdrop. See ASSETS.md for provenance.

Run `npm run check` and `npm run render` from each composition directory.
Open Studio with `npx hyperframes@0.8.145 preview --background`.
The hero's web assets live in web/public/videos; encode the rendered MP4 with
H.264, yuv420p, CRF 24, no audio and faststart. Posters are extracted at 10 seconds.

The web player chooses the portrait video below 640px, respects reduced motion,
autoplays silently without player controls, and pauses outside the viewport or in a hidden browser tab. Data-saving connections show the poster.

The 12.5–16.7s reveal compares synchronized private and shared views. Desktop uses a horizontal comparison and mobile a vertical comparison. This is an animated product explanation, not a screen-share compatibility test or a recording of a real customer call.

The full meeting window remains behind the assistant. All overlay surfaces are dark translucent glass. The native panel rises from the lower toolbar position, holds the answer, then transitions through the private/shared divider.

Final logo / Download Meeting Flow CTA end card lasts two seconds (17–19s).

Mobile delivery uses the same complete landscape framing, encoded at 960×600, displayed at 8:5 with object-contain. The mobile source mirrors the desktop composition; regenerate its encode from the desktop render when editing the video.
