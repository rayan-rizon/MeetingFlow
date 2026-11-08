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
    version: "1.0.1-beta.11",
    date: "2026-11-08",
    title: "Setup crash fix",
    summary: "Fixes a crash in setup when choosing a use case, and keeps the floating control bar out of the way until setup is done.",
    changes: [
      { kind: "fixed", text: "Choosing a use case and pressing Continue in setup no longer crashes the app." },
      { kind: "fixed", text: "The floating control bar no longer shows up while you are still in setup." },
    ],
  },
  {
    version: "1.0.1-beta.10",
    date: "2026-11-08",
    title: "New setup and refreshed look",
    summary: "A shorter five-step setup, a refreshed app icon and branding with light and dark appearance, and updated answer preferences.",
    changes: [
      { kind: "added", text: "Setup is now five steps: pick your use case, grant access, sign in, and try the shortcut before you start." },
      { kind: "improved", text: "Refreshed app icon and frosted branding, following your light or dark appearance." },
      { kind: "improved", text: "Answer preferences are easier to adjust, and the control bar is tidier." },
    ],
  },
  {
    version: "1.0.1-beta.9",
    date: "2026-11-05",
    title: "Answer-first overlay",
    summary: "The overlay now puts the answer first, and live transcription is steadier when the other side is on your speakers.",
    changes: [
      { kind: "improved", text: "The overlay leads with the answer, with a moment row above it and a one-line composer to ask your own question." },
      { kind: "added", text: "Capture solutions are run for real before they are shown, so code answers are checked." },
      { kind: "improved", text: "Answer style settings are reworked, with a more natural tone and no talk about sources." },
      { kind: "fixed", text: "Questions you pause in the middle of are joined before an answer starts, and the other side's echo stays off your own row on laptop speakers." },
    ],
  },
  {
    version: "1.0.1-beta.8",
    date: "2026-10-26",
    title: "Bengali transcription on your Mac",
    summary: "Bengali now transcribes and streams on this Mac, and the language list tells you which settings each language works accurately in.",
    changes: [
      { kind: "fixed", text: "Bengali speech from your microphone is no longer dropped in Smart Saver and Local Privacy, and live captions stream while you speak." },
      { kind: "fixed", text: "Broken characters and repeated syllables no longer appear in on-device Bengali and Hindi transcripts." },
      { kind: "improved", text: "The language list shows which settings each language works accurately in; on-device Bengali is marked as needing Cloud Quality." },
      { kind: "added", text: "Shortcuts can be rebound in Settings, and system audio is captured through the macOS audio tap." },
    ],
  },
  {
    version: "1.0.1-beta.7",
    date: "2026-10-23",
    title: "Accurate transcripts and answers in every language",
    summary: "Your transcript no longer shows words nobody said, meetings stay in the language you choose, and answers arrive in all supported languages.",
    changes: [
      { kind: "fixed", text: "Your side of the transcript no longer shows sentences invented from background sound." },
      { kind: "fixed", text: "The other person's words no longer appear twice when your microphone picks up the speakers." },
      { kind: "fixed", text: "A meeting set to one language stays in it, including Bangla and other languages on Deepgram Nova-3." },
      { kind: "fixed", text: "Short answers in Bangla, Hindi, Chinese, Japanese and other languages are no longer withheld." },
      { kind: "improved", text: "Fill-in blanks in answers are written in the answer's language." },
      { kind: "improved", text: "Smart Saver is marked as recommended and shows its credit cost." },
    ],
  },
  {
    version: "1.0.1-beta.6",
    date: "2026-10-21",
    title: "More reliable answers and clearer updates",
    summary: "Complete answers reach you more reliably, with better handling of coding requests, clearer formatting and an in-app update banner.",
    changes: [
      { kind: "fixed", text: "Complete short answers and coding requests are no longer incorrectly rejected by answer checks." },
      { kind: "fixed", text: "Code identifiers stay intact, and answer bullets render on separate lines." },
      { kind: "improved", text: "The overlay grows to fit longer answers, including outside a live meeting." },
      { kind: "added", text: "An in-app banner shows when an update is ready, with a restart action." },
      { kind: "improved", text: "Clearer profile menus and sync controls." },
    ],
  },
  {
    version: "1.0.1-beta.4",
    date: "2026-10-20",
    title: "About, updates and clearer audio setup",
    summary: "Version details, updates and support now share one place, with calmer meeting preparation and clearer transcription setup.",
    changes: [
      { kind: "added", text: "About & Support brings version details, update controls, help and diagnostics together in Settings." },
      { kind: "improved", text: "Speech Recognition permission is requested when needed in Settings, without interrupting a cloud meeting for optional captions." },
      { kind: "improved", text: "AI preparation messages clear automatically, and temporary warm-up failures no longer flag a healthy meeting." },
      { kind: "fixed", text: "Your microphone transcript keeps the You label while system audio is captured." },
      { kind: "fixed", text: "The control bar stays steady when showing or hiding the transcript." },
    ],
  },
  {
    version: "1.0.1-beta.3",
    date: "2026-10-19",
    title: "Today's meetings and clearer settings",
    summary: "See today's meetings in the app and start with the meeting details ready, alongside clearer settings and sign-in screens.",
    changes: [
      { kind: "added", text: "Today's meetings appear in Meetings, with a Start action and an in-app reminder before they begin." },
      { kind: "improved", text: "Clearer controls and guidance for audio, screen sharing, shortcuts and Phone Companion." },
      { kind: "improved", text: "More consistent buttons across sign-in, onboarding and Settings." },
      { kind: "fixed", text: "The Settings window stays hidden from screen shares while Stealth Mode is on." },
    ],
  },
  {
    version: "1.0.1-beta.2",
    date: "2026-10-18",
    title: "Calmer overlay, phone controls and screen questions",
    summary: "A cleaner, readable overlay at a standard size, more ways to ask about your screen, and a phone mirror you can control.",
    changes: [
      { kind: "added", text: "Ask about up to four screenshots at once; select an area with ⌥⌘A at any time." },
      { kind: "added", text: "Phone mirror can capture your Mac's screen, ask questions and refine answers." },
      { kind: "added", text: "Choose when answers appear: questions only, everything said, or only when you ask." },
      { kind: "added", text: "Open a follow-up email from your meeting notes in your mail app." },
      { kind: "improved", text: "A standard 880pt overlay that stays readable at any opacity; widen it slightly if you like." },
      { kind: "improved", text: "Stealth mode now also hides quick settings and menus from screen sharing, and keeps the app out of the Dock." },
      { kind: "fixed", text: "Videos and music no longer cut out with Bluetooth headphones during a meeting." },
      { kind: "fixed", text: "A crash a few seconds into some meetings, and English questions answered in another language." },
    ],
  },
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
