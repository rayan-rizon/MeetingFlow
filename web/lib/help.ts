/**
 * Self-serve troubleshooting content.
 *
 * Kept as data rather than JSX so the help page and the contact page can draw
 * on the same entries without either becoming the other's source of truth.
 *
 * Two rules for anything added here. Write the symptom the way a person
 * describes it, not the way the system fails — nobody searches for "vision
 * request returned 403". And every entry must end in something the reader can
 * do; if the only answer is "contact us", it belongs on the contact page.
 */

export type HelpItem = {
  /** The complaint, in the user's words. */
  symptom: string;
  /** Why it happens — one sentence, no blame. */
  cause: string;
  /** What to do, in order. */
  steps: string[];
  link?: { label: string; href: string };
};

export type HelpTopic = {
  id: string;
  eyebrow: string;
  title: string;
  items: HelpItem[];
};

export const HELP_TOPICS: HelpTopic[] = [
  {
    id: "getting-started",
    eyebrow: "First run",
    title: "Getting started",
    items: [
      {
        symptom: "AI features are locked and I have already signed up",
        cause:
          "Confirming your email address is what unlocks AI. It is how we stop automated signups draining the free allowance, which is what lets the free tier exist at all.",
        steps: [
          "Check your inbox for the confirmation email, including spam and Promotions.",
          "Click the link. The desktop app picks up the change within a few seconds.",
          "No email after a few minutes? Sign in on the website and request a new one from the banner at the top.",
        ],
        link: { label: "Sign in", href: "/sign-in" },
      },
      {
        symptom: "The app cannot hear me",
        cause:
          "macOS holds microphone access per app, and a denied prompt is silent afterwards — nothing tells you it was refused.",
        steps: [
          "Open System Settings → Privacy & Security → Microphone.",
          "Turn Meeting Flow on. If it is not listed, quit and reopen the app so it asks again.",
          "Check Settings → Audio Sources in the app: the Microphone row should read Active while you talk.",
        ],
      },
      {
        symptom: "It transcribes me but not the other person",
        cause:
          "The other party's voice comes from system audio, which needs screen-recording permission on macOS — a separate grant from the microphone.",
        steps: [
          "Open System Settings → Privacy & Security → Screen & System Audio Recording.",
          "Enable Meeting Flow, then quit and reopen the app — macOS only applies this on relaunch.",
          "In Settings → Audio Sources, switch System Audio on and confirm the pill reads Active.",
        ],
      },
    ],
  },
  {
    id: "transcription",
    eyebrow: "During a meeting",
    title: "Transcription and answers",
    items: [
      {
        symptom: "The transcript stops partway through a meeting",
        cause:
          "The live transcription socket is renewed periodically, and a network drop during a renewal falls back to the slower batch engine rather than stopping.",
        steps: [
          "Check your connection — a VPN or a captive Wi-Fi portal is the usual culprit.",
          "Look for the warning in the app: it says explicitly when it has fallen back.",
          "Stop and restart listening. If it recurs on the same network, switch to a local engine in Settings → Speech Recognition.",
        ],
      },
      {
        symptom: "Answers take too long to appear",
        cause:
          "Model choice and transcription engine both affect this, and the batch engines add a fixed wait because they cannot tell when you have finished speaking.",
        steps: [
          "Settings → Speech Recognition: choose Deepgram Flux. It detects end-of-turn itself and removes the largest fixed delay.",
          "Settings → AI Model: prefer a fast model. Pro-tier reasoning models are slower by design.",
          "Shorten your context profile. Very long résumé and job-description text adds latency to every single answer.",
        ],
      },
      {
        symptom: "Suggested follow-ups stopped appearing mid-call",
        cause:
          "This is deliberate. When an account is sending requests unusually fast, background features pause first so the answer you are waiting on stays fast.",
        steps: [
          "Nothing to do — they resume on their own within a minute.",
          "If it happens constantly, something is retriggering requests. Tell us what you were doing and we will look.",
        ],
      },
      {
        symptom: "The wrong person is credited with what was said",
        cause:
          "Speaker attribution compares the loudness of your microphone against the incoming audio, so headphones-off speaker playback can bleed into your mic.",
        steps: [
          "Use headphones. This resolves nearly every case.",
          "Move the microphone away from your speakers, or lower the call volume.",
        ],
      },
    ],
  },
  {
    id: "credits",
    eyebrow: "Plans",
    title: "Credits and billing",
    items: [
      {
        symptom: "My credits ran out faster than I expected",
        cause:
          "Live transcription is the largest cost by a wide margin — far more than the AI answers. Two audio lanes cost roughly twice one.",
        steps: [
          "Run one lane when you only need the other person transcribed.",
          "Switch to the on-device engine in Settings → Speech Recognition. It costs no credits at all.",
          "Check Dashboard → Usage to see exactly where the month went.",
        ],
        link: { label: "See your usage", href: "/dashboard/usage" },
      },
      {
        symptom: "I need more credits before my cycle resets",
        cause:
          "Paid plans can add a Credit Boost pack for this. Boost credits last 30 days and are used only after the monthly allowance is gone.",
        steps: [
          "Open Dashboard → Billing and choose a Boost pack. On Free, choose a plan instead.",
          "If you are regularly running out, upgrading is better value per credit than repeat top-ups.",
        ],
        link: { label: "Compare plans", href: "/pricing" },
      },
      {
        symptom: "Screen capture says I need to upgrade",
        cause:
          "Free includes 5 screen captures a month and they reset at the start of each month. Once they are used, capture needs Starter or above. Pro and Premium additionally get the sharper vision model.",
        steps: [
          "Check which plan you are on in Dashboard → Billing.",
          "Starter and above have no capture cap beyond your credits; Pro and above unlock advanced screen and code analysis.",
        ],
        link: { label: "Compare plans", href: "/pricing" },
      },
      {
        symptom: "I want to cancel",
        cause:
          "Cancellation is self-service and takes effect at the end of the period you have already paid for.",
        steps: [
          "Open Dashboard → Billing and use the Stripe customer portal.",
          "Access continues until the current period ends; nothing renews after that.",
        ],
        link: { label: "Refund policy", href: "/refunds" },
      },
    ],
  },
  {
    id: "privacy",
    eyebrow: "Privacy",
    title: "Audio and data",
    items: [
      {
        symptom: "I do not want my audio leaving my computer",
        cause:
          "The default engine is a cloud service, because it is the only one fast enough to answer the moment a question ends. There is a fully local alternative.",
        steps: [
          "Open Settings → Speech Recognition.",
          "Choose Local Whisper Model or Apple System Dictation. Both are labelled as staying on your Mac.",
          "Answers still require sending transcript text to a model provider — only audio stays local.",
        ],
        link: { label: "How we handle audio", href: "/privacy" },
      },
      {
        symptom: "I want everything deleted",
        cause:
          "Account deletion is immediate and irreversible, and removes every record tied to your user id.",
        steps: [
          "Open Dashboard → Account and use the Danger zone.",
          "Stripe keeps invoice records separately, as tax law requires.",
        ],
        link: { label: "Privacy policy", href: "/privacy" },
      },
    ],
  },
];
