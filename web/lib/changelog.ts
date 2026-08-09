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
    version: "1.4.0",
    date: "2026-08-10",
    title: "New account experience",
    summary:
      "The web account is now a proper workspace rather than a single page: sidebar navigation, usage analytics, and an editable context profile.",
    changes: [
      { kind: "added", text: "Context profile editor — role, company, job description and resume now live in your account and sync to the desktop app." },
      { kind: "added", text: "Usage page with a 30-day breakdown by day, model and request type." },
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
      { kind: "added", text: "DeepSeek Flash as the default streaming model, with Gemini as automatic fallback." },
      { kind: "improved", text: "Context window management keeps more of the recent transcript in scope." },
      { kind: "improved", text: "Quick actions — Elaborate, Give Example, Next Point — reuse the existing context instead of restarting the request." },
      { kind: "fixed", text: "Long meetings no longer drift off-topic after the transcript exceeded the window." },
    ],
  },
  {
    version: "1.2.0",
    date: "2026-06-22",
    title: "Windows build",
    summary:
      "Meeting Flow now runs natively on Windows 11 with the same overlay and capture-exclusion behaviour as macOS.",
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
      { kind: "added", text: "Local pricing in BDT for visitors in Bangladesh." },
      { kind: "improved", text: "Plan limits are enforced atomically, so parallel sessions cannot overspend." },
    ],
  },
];
