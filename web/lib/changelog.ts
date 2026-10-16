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
    version: "1.0.1-beta.1",
    date: "2026-10-16",
    title: "macOS beta release",
    summary: "The latest macOS app is available as a beta for Apple silicon Macs running macOS 14 or later.",
    changes: [
      { kind: "added", text: "Signed and notarized beta DMG with a dedicated beta update feed." },
      { kind: "improved", text: "Clearer first-run guidance and error recovery across the macOS app." },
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
