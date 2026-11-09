export type ChangeKind = "added" | "improved" | "fixed";

export type Release = {
  version: string;
  date: string;
  title: string;
  summary: string;
  changes: { kind: ChangeKind; text: string }[];
};

/**
 * Hand-maintained release notes. Kept in code rather than the database because
 * a changelog entry ships with the release it describes, and should be
 * reviewable in the same pull request.
 */
export const RELEASES: Release[] = [
  {
    version: "1.0.0",
    date: "2026-11-09",
    title: "Meeting Flow 1.0 for Mac",
    summary: "The first stable release: a five-step setup, an answer-first overlay, steadier live transcription, and automatic updates.",
    changes: [
      { kind: "added", text: "Setup is five steps: pick your use case, allow the microphone and screen & system audio, sign in, and try the shortcut." },
      { kind: "added", text: "The overlay leads with the answer, with a moment row above it and a one-line composer to ask your own question." },
      { kind: "added", text: "Capture solutions are run for real before they are shown, so code answers are checked." },
      { kind: "improved", text: "Live transcription is steadier when the other side is on your speakers, and questions you pause in the middle of are joined before an answer starts." },
      { kind: "improved", text: "Refreshed app icon and branding, following your light or dark appearance." },
      { kind: "fixed", text: "Choosing a use case in setup no longer risks a crash, and the floating control bar stays hidden until setup is done." },
    ],
  },
  {
    version: "1.4.0",
    date: "2026-08-10",
    title: "New account experience",
    summary:
      "The web account is now a proper workspace rather than a single page: sidebar navigation, usage analytics, and full session history.",
    changes: [
      { kind: "added", text: "Your plan, usage, and profile-slot limits now sync across signed-in devices; sensitive context profile content stays encrypted on each device." },
      { kind: "added", text: "Usage page with a 30-day breakdown by day and request type." },
      { kind: "added", text: "Full session history with pagination." },
      { kind: "added", text: "Self-service account deletion from Account → Danger zone." },
      { kind: "improved", text: "Billing shows period dates, cancellation state and payment problems up front." },
      { kind: "fixed", text: "Plan cards no longer render Premium under its internal id." },
    ],
  },
  {
    version: "1.3.0",
    date: "2026-07-12",
    title: "Response engine overhaul",
    summary:
      "Answers are now assembled from live meeting context instead of fixed templates, and the model stack picks a cheaper route when it can.",
    changes: [
      { kind: "added", text: "A faster default streaming route, with automatic fallback to a second provider if it stalls mid-answer." },
      { kind: "improved", text: "Context window management keeps more of the recent transcript in scope." },
      { kind: "improved", text: "Quick actions — Elaborate, Give Example, Next Point — reuse the existing context instead of restarting the request." },
      { kind: "fixed", text: "Long meetings no longer drift off-topic after the transcript exceeded the window." },
    ],
  },
  {
    version: "1.2.0",
    date: "2026-06-22",
    title: "Windows build in testing",
    summary:
      "The native Windows 11 client reached feature parity with macOS — same overlay, same capture-exclusion behaviour. It is not generally available yet; the download page is the source of truth for what is shipping.",
    changes: [
      { kind: "added", text: "Native WinUI 3 client with system-audio capture." },
      { kind: "added", text: "Screen-capture exclusion on Windows so the overlay stays out of shared screens." },
      { kind: "improved", text: "Shared transcription core between platforms, so both get model updates at the same time." },
    ],
  },
  {
    version: "1.1.0",
    date: "2026-05-04",
    title: "Credits and plans",
    summary:
      "Usage moved from an opaque request cap to a credit budget you can actually see.",
    changes: [
      { kind: "added", text: "Credit accounting per action, with live meters in the dashboard." },
      { kind: "added", text: "Annual billing at 20% off the monthly price." },
      { kind: "improved", text: "Plan limits are enforced atomically, so parallel sessions cannot overspend." },
    ],
  },
];
