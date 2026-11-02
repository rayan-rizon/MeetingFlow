/**
 * Self-serve help content.
 *
 * Kept as data rather than JSX so the help centre, each fix page and the
 * contact page draw on the same entries. Menu paths and setting names below
 * are the ones in the macOS app (Settings → Audio & Models → Speech
 * Recognition, "Offer to start when a call begins", and so on); when a label
 * changes in the app, change it here too.
 *
 * Two rules for anything added here. Write the symptom the way a person
 * describes it, not the way the system fails: nobody searches for "vision
 * request returned 403". And every entry must end in something the reader can
 * do; if the only answer is "contact us", it belongs on the contact page.
 */

export type HelpItem = {
  /** URL segment: /help/<slug>. Never change one that has been published. */
  slug: string;
  /** The complaint, in the user's words. */
  symptom: string;
  /** Other words people search for, so "stealth" finds the overlay entry. */
  aliases?: string[];
  /** Why it happens: one sentence, no blame. */
  cause: string;
  /** What to do, in order. */
  steps: string[];
  link?: { label: string; href: string };
};

export type HelpIcon = "rocket" | "audio" | "coins" | "shield" | "files";

export type HelpTopic = {
  id: string;
  eyebrow: string;
  title: string;
  /** One line under the topic tile on the help centre. */
  blurb: string;
  icon: HelpIcon;
  items: HelpItem[];
};

export const HELP_TOPICS: HelpTopic[] = [
  {
    id: "getting-started",
    eyebrow: "First run",
    title: "Getting started",
    blurb: "Permissions, shortcuts, your documents and what the overlay shows.",
    icon: "rocket",
    items: [
      {
        slug: "ai-features-locked-after-signup",
        symptom: "AI features are locked and I have already signed up",
        aliases: ["verify", "confirm email", "locked", "free plan"],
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
        slug: "app-cannot-hear-me",
        symptom: "The app cannot hear me",
        aliases: ["mic", "audio", "permission", "silent", "input"],
        cause:
          "macOS holds microphone access per app, and a denied prompt is silent afterwards. Nothing tells you it was refused.",
        steps: [
          "Open System Settings → Privacy & Security → Microphone and turn Meeting Flow on. If it is not listed, quit and reopen the app so it asks again.",
          "In the app, open Settings → Audio & Models → Audio Sources. The Microphone row should read Active while you talk.",
          "Using more than one microphone? Pick the one you speak into from the Microphone menu in the same section.",
        ],
      },
      {
        slug: "transcribes-me-not-the-other-person",
        symptom: "It transcribes me but not the other person",
        aliases: ["system audio", "speaker", "permission", "screen recording", "other side"],
        cause:
          "The other side's voice comes from system audio, which needs Screen & System Audio Recording permission on macOS. That is a separate grant from the microphone.",
        steps: [
          "Open System Settings → Privacy & Security → Screen & System Audio Recording and turn Meeting Flow on.",
          "Quit and reopen the app. macOS only applies this permission on relaunch.",
          "In Settings → Audio & Models → Audio Sources, make sure System Audio is on and reads Active.",
        ],
      },
      {
        slug: "start-meeting-automatically",
        symptom: "How do I start it when a call begins?",
        aliases: ["auto start", "detect", "zoom", "teams", "webex", "meet", "automatic"],
        cause:
          "Meeting Flow can notice when a call starts in Zoom, Teams, Webex or Google Meet and offer to start, so you do not have to remember.",
        steps: [
          "Open Settings → Audio & Models → Audio Sources and turn on Offer to start when a call begins.",
          "When a call starts, accept the offer. You can also start any time with Option + Command + G.",
          "Press Option + Command + G twice to end the meeting and build the report.",
        ],
      },
      {
        slug: "keyboard-shortcuts",
        symptom: "Which keyboard shortcuts does it have?",
        aliases: ["hotkey", "hotkeys", "keys", "shortcut", "keyboard"],
        cause:
          "Every action has a shortcut, so you never have to leave the call window. They work the same on every screen, and each one can be changed.",
        steps: [
          "Option + Space shows or hides the overlay. Option + Return answers what was just said.",
          "Option + Command + G starts a meeting, and pressing it twice ends it. Option + Command + S reads the screen, and Option + Tab adds an area to ask about.",
          "Esc stops an answer while it is being written. Option + Command + L pauses or resumes listening, and Option + Command + C copies the answer.",
          "Press Option + Command + / in the app to see every shortcut, or change any of them in Settings → Overlay & Assistance.",
        ],
      },
      {
        slug: "overlay-visible-when-sharing",
        symptom: "Will the other person see my overlay?",
        aliases: ["stealth", "hidden", "invisible", "screen share", "zoom", "teams", "meet", "undetectable"],
        cause:
          "The overlay asks the system to leave it out of screen shares, recordings and screenshots, and that works on your computer. It cannot hide anything from a camera pointed at your screen.",
        steps: [
          "Test before the real call: join a call with a friend or a second device, share your entire screen and ask what they can see.",
          "If you can see the overlay in the shared view, update to the latest version and note your macOS version and the call app, then write to us.",
          "Look at the overlay only on your own screen. Nothing outside your computer, such as a second camera, is covered.",
        ],
        link: { label: "How the overlay is hidden", href: "/security#overlay" },
      },
      {
        slug: "bluetooth-headphones-audio-cuts-out",
        symptom: "Music or video cuts out when I join a call on Bluetooth headphones",
        aliases: ["bluetooth", "airpods", "headset", "sound", "quality", "audio drops"],
        cause:
          "Using a Bluetooth headset's own microphone makes macOS switch it to a lower-quality call mode, which makes everything else sound thin or drop out.",
        steps: [
          "Open Settings → Audio & Models → Audio Sources.",
          "Turn on Use the Mac mic with Bluetooth headphones. Your voice is picked up by the Mac, and the headphones stay in full-quality mode.",
        ],
      },
      {
        slug: "stop-listening-when-muted",
        symptom: "Can it stop listening when I mute myself?",
        aliases: ["mute", "muted", "pause mic", "accessibility", "credits"],
        cause:
          "Your voice is not worth transcribing while you are muted, so Meeting Flow can pause your mic with you and save credits. If it is unsure, it keeps listening.",
        steps: [
          "Open Settings → Audio & Models → Audio Sources and turn on Pause my mic while I'm muted.",
          "Choose Allow and turn on Meeting Flow in System Settings, so it can follow the mute button in Zoom, Teams and Webex. Mac mute works without it.",
        ],
      },
      {
        slug: "add-my-documents",
        symptom: "How do I give it my own documents?",
        aliases: ["reference", "pdf", "resume", "cv", "price sheet", "notes", "upload", "context"],
        cause:
          "Reference documents such as price sheets, product briefs and notes let answers draw on your own material. Each answer reads only the parts it needs.",
        steps: [
          "Open Settings → Meeting Setup. Add your résumé and the job description or meeting context there.",
          "Under Reference Documents, choose Add Document and pick a file.",
          "Documents are stored encrypted on this Mac and indexed once in the cloud, so answers can find the right passage. Remove one any time from the same list.",
        ],
        link: { label: "How we handle your data", href: "/privacy" },
      },
      {
        slug: "supported-computers",
        symptom: "Can I use it on Windows or an Intel Mac?",
        aliases: ["mac", "intel", "m1", "windows", "download", "install", "requirements"],
        cause:
          "The Mac app is built for Apple silicon and needs macOS 14 or later. Windows is released separately.",
        steps: [
          "Open the Apple menu and choose About This Mac. A chip named M1 or later is Apple silicon.",
          "See the download page for the current status of the Windows build.",
        ],
        link: { label: "System requirements", href: "/download#requirements" },
      },
    ],
  },
  {
    id: "transcription",
    eyebrow: "During a meeting",
    title: "Transcription and answers",
    blurb: "Transcripts that stop, slow answers, languages and mixed-up speakers.",
    icon: "audio",
    items: [
      {
        slug: "transcript-stops-mid-meeting",
        symptom: "The transcript stops partway through a meeting",
        aliases: ["transcription", "stopped", "dropped", "network", "wifi", "vpn"],
        cause:
          "The live transcription connection is renewed periodically, and a network drop during a renewal falls back to the slower batch engine rather than stopping.",
        steps: [
          "Check your connection. A VPN or a captive Wi-Fi portal is the usual culprit.",
          "Look for the warning in the app: it says explicitly when it has fallen back.",
          "Stop and restart listening. If it keeps happening on the same network, open Settings → Audio & Models → Speech Recognition and choose Local Privacy, which does not need the connection to transcribe.",
        ],
      },
      {
        slug: "answers-take-too-long",
        symptom: "Answers take too long to appear",
        aliases: ["slow", "latency", "delay", "speed", "model", "flux"],
        cause:
          "The answer model and the transcription engine both affect this, and the batch engines add a fixed wait because they cannot tell when you have finished speaking.",
        steps: [
          "Settings → Audio & Models → AI Intelligence → Answer Model: prefer a fast model. Reasoning models are slower by design.",
          "Settings → Audio & Models → Speech Recognition: choose Cloud Quality, then set Engine to Deepgram Flux (Live). It has the lowest delay, and it uses more credits than Smart Saver.",
          "Shorten your context. Very long résumé and job-description text adds delay to every answer.",
        ],
      },
      {
        slug: "follow-ups-stopped-appearing",
        symptom: "Suggested follow-ups stopped appearing mid-call",
        aliases: ["suggestions", "background", "paused", "rate"],
        cause:
          "This is deliberate. When an account is sending requests unusually fast, background features pause first so the answer you are waiting on stays fast.",
        steps: [
          "Nothing to do. They resume on their own within a minute.",
          "If it happens constantly, something is retriggering requests. Tell us what you were doing and we will look.",
        ],
      },
      {
        slug: "wrong-speaker-credited",
        symptom: "The wrong person is credited with what was said",
        aliases: ["speaker", "attribution", "echo", "duplicate", "labels", "headphones"],
        cause:
          "Speaker attribution compares your microphone against the incoming audio, so speaker playback that bleeds into your mic can be credited to you.",
        steps: [
          "Use headphones. This resolves nearly every case, and the app asks for it because speakers echo into your mic.",
          "Move the microphone away from your speakers, or lower the call volume.",
        ],
      },
      {
        slug: "wrong-language-transcribed",
        symptom: "It mishears or ignores my language",
        aliases: ["language", "accent", "multilingual", "spanish", "french", "soniox", "translate"],
        cause:
          "Not every transcription engine covers every language equally. Smart Saver transcribes your voice on this Mac, while the other side uses live cloud captions.",
        steps: [
          "Open Settings → Audio & Models → Speech Recognition and choose Cloud Quality.",
          "Set Engine to Soniox (Live), which covers 60+ languages at the lowest cloud credit cost. AssemblyAI Universal-3.6 Pro covers 18 languages with technical terms.",
          "Cloud engines use more credits than Smart Saver and send audio for processing. Switch back when the call is over.",
        ],
      },
    ],
  },
  {
    id: "credits",
    eyebrow: "Plans",
    title: "Credits and billing",
    blurb: "Where credits go, topping up, cancelling and refunds.",
    icon: "coins",
    items: [
      {
        slug: "credits-ran-out-fast",
        symptom: "My credits ran out faster than I expected",
        aliases: ["billing", "usage", "cost", "minutes", "drain"],
        cause:
          "Live transcription is the largest cost by a wide margin, far more than the AI answers. Smart Saver, the default, transcribes your voice on this Mac, and Cloud Quality uses roughly four times as many credits per minute.",
        steps: [
          "Open Settings → Audio & Models → Speech Recognition and check the mode. Smart Saver is the balanced one. Local Privacy uses no transcription credits.",
          "Pause listening with Option + Command + L when you do not need answers. Lanes nobody is speaking into pause on their own.",
          "Check Dashboard → Usage to see exactly where the month went.",
        ],
        link: { label: "See your usage", href: "/dashboard/usage" },
      },
      {
        slug: "need-more-credits",
        symptom: "I need more credits before my cycle resets",
        aliases: ["top up", "boost", "billing", "buy", "extra"],
        cause:
          "Paid plans can add a Credit Boost pack for this. Boost credits last 30 days and are used only after the monthly allowance is gone.",
        steps: [
          "Open Dashboard → Billing and choose a Boost pack. On Free, choose a plan instead.",
          "If you are regularly running out, upgrading is better value per credit than repeat top-ups.",
        ],
        link: { label: "Compare plans", href: "/pricing" },
      },
      {
        slug: "auto-top-up-credits",
        symptom: "Can credits top up automatically?",
        aliases: ["auto top-up", "auto topup", "automatic", "boost", "run out", "card"],
        cause:
          "Auto top-up buys a Credit Boost pack on your saved card when about 10 minutes are left, so a long call never stops mid-sentence. It is limited to 3 times a month.",
        steps: [
          "Open Settings → Plan & Billing, find Credit boosts and turn on Auto top-up.",
          "Choose the pack to buy each time. It charges your saved card, and you can turn it off in the same place whenever you like.",
          "Boost credits expire 30 days after purchase, and Boost packs are for paid plans.",
        ],
        link: { label: "Plans and Boost packs", href: "/pricing" },
      },
      {
        slug: "screen-capture-needs-upgrade",
        symptom: "Screen capture says I need to upgrade",
        aliases: ["screenshot", "capture", "vision", "limit", "upgrade"],
        cause:
          "Free includes 5 screen captures a month, and they reset at the start of each month. Once they are used, capture needs Starter or above. Pro and Premium also get advanced screen and code analysis.",
        steps: [
          "Check which plan you are on in Dashboard → Billing.",
          "Starter and above have no capture cap beyond your credits. Read the screen with Option + Command + S, or press Option + Tab to pick an area to ask about.",
        ],
        link: { label: "Compare plans", href: "/pricing" },
      },
      {
        slug: "cancel-subscription",
        symptom: "I want to cancel",
        aliases: ["billing", "refund", "stop", "unsubscribe", "subscription"],
        cause:
          "Cancellation is self-service and takes effect at the end of the period you have already paid for.",
        steps: [
          "Open Dashboard → Billing and use the Stripe customer portal.",
          "Access continues until the current period ends. Nothing renews after that.",
        ],
        link: { label: "Refund policy", href: "/refunds" },
      },
    ],
  },
  {
    id: "meetings",
    eyebrow: "After the call",
    title: "Meetings and sharing",
    blurb: "Find a past meeting, send notes on, and read answers on your phone.",
    icon: "files",
    items: [
      {
        slug: "meeting-reports-and-sharing",
        symptom: "Where are my meeting reports, and can I send them on?",
        aliases: ["report", "notes", "follow-up", "email", "slack", "notion", "history", "search", "export"],
        cause:
          "Meeting reports are built and kept on your device. The Meetings view lists them, and each one can become a follow-up email or be sent to Slack or Notion.",
        steps: [
          "Open Meetings in the app's sidebar. Use the search field to find a past meeting.",
          "Open a meeting and choose Write follow-up to draft the email, or Open follow-up to edit one you already wrote.",
          "To send the notes on, choose Slack and paste a Slack webhook URL, or choose Notion and add an integration secret and the page link. They are sent only when you choose.",
        ],
        link: { label: "How reports are stored", href: "/privacy" },
      },
      {
        slug: "phone-companion",
        symptom: "How do I see answers on my phone?",
        aliases: ["phone", "mobile", "iphone", "android", "qr", "companion", "second screen"],
        cause:
          "Phone Companion shows live answers in your phone's browser, over your own Wi-Fi. It goes direct to your phone, and nothing touches our servers.",
        steps: [
          "Open Settings → Phone Companion and turn it on. A QR code appears.",
          "Point your phone's camera at the QR code and open the link. Your phone must be on the same Wi-Fi.",
          "Keep the page open during the meeting. Each link has a private key, and turning Phone Companion off ends the link.",
        ],
      },
    ],
  },
  {
    id: "privacy",
    eyebrow: "Privacy",
    title: "Audio and data",
    blurb: "Keep audio on your Mac, and delete your data.",
    icon: "shield",
    items: [
      {
        slug: "keep-audio-on-my-mac",
        symptom: "I do not want my audio leaving my computer",
        aliases: ["privacy", "local", "whisper", "offline", "on-device", "dictation"],
        cause:
          "The cloud engines are the fastest, so they are used for the other side's voice by default. Local Privacy transcribes both sides on your Mac, and transcription then uses no credits.",
        steps: [
          "Open Settings → Audio & Models → Speech Recognition and choose Local Privacy.",
          "Pick Local Whisper Model or Apple System Dictation as the engine. Both are on-device, and Whisper lets you trade accuracy against memory.",
          "Answers still need the cloud: transcript text, never audio, is sent to the answer model.",
        ],
        link: { label: "How we handle audio", href: "/privacy" },
      },
      {
        slug: "delete-my-account-and-data",
        symptom: "I want everything deleted",
        aliases: ["privacy", "gdpr", "remove", "erase", "account"],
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

export type HelpEntry = HelpItem & { topic: Pick<HelpTopic, "id" | "title" | "eyebrow"> };

/** Every fix with its topic attached, in reading order. */
export function allHelpEntries(): HelpEntry[] {
  return HELP_TOPICS.flatMap((topic) =>
    topic.items.map((item) => ({ ...item, topic: { id: topic.id, title: topic.title, eyebrow: topic.eyebrow } })),
  );
}

export function findHelpEntry(slug: string): HelpEntry | undefined {
  return allHelpEntries().find((entry) => entry.slug === slug);
}

export const HELP_SLUGS = allHelpEntries().map((entry) => entry.slug);
