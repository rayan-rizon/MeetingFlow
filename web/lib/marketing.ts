export const stackBadges = [
  "Swift + AppKit",
  "WinUI 3",
  "Shared Rust Core",
  "Supabase Auth",
  "Stripe Billing",
  "Hybrid STT"
];

export const capabilityCards = [
  {
    id: "native",
    title: "Native desktop clients",
    body: "macOS and Windows with native audio capture and performance.",
    points: [
      "Swift/AppKit on macOS",
      "WinUI 3 with WPF fallback",
      "Shared Rust core"
    ]
  },
  {
    id: "speech",
    title: "Hybrid transcription",
    body: "Local + cloud speech pipelines, usage-controlled.",
    points: [
      "Dual-source audio capture",
      "Subscription-gated cloud access",
      "Local fallback ready"
    ]
  },
  {
    id: "context",
    title: "Context-first responses",
    body: "Setup profile shapes every answer. Consistent per user.",
    points: [
      "Profile-driven personalization",
      "Per-account session state",
      "Streamed via proxy"
    ]
  },
  {
    id: "billing",
    title: "Account control",
    body: "Setup, billing, and credential management in one place.",
    points: [
      "Email or Google auth",
      "Stripe-powered checkout",
      "Usage dashboard"
    ]
  },
  {
    id: "sync",
    title: "Mobile companion",
    body: "Mirror live hints to your phone on the same network.",
    points: [
      "Local network only",
      "Instant WebSocket sync",
      "Pairing-token secured"
    ]
  }
];

export const workflowSteps = [
  {
    step: "01",
    title: "Sign up",
    body: "Email or Google—instant account setup."
  },
  {
    step: "02",
    title: "Configure profile",
    body: "Role, context, and language—shape your responses."
  },
  {
    step: "03",
    title: "Launch app",
    body: "macOS or Windows. Stay signed in, start live."
  }
];

export const securityPoints = [
  "Tokens in Keychain (macOS) or Credential Manager (Windows)",
  "All cloud calls proxied through Supabase auth",
  "Session data scoped per user",
  "Mobile Sync uses pairing tokens"
];

export const landingFaq = [
  {
    question: "Is the web app the runtime?",
    answer:
      "No. The web app manages account, billing, and setup. Live capture and overlays run in the native desktop app."
  },
  {
    question: "How do plan changes work?",
    answer:
      "Stripe checkout and portal via Supabase. Usage limits update instantly."
  },
  {
    question: "What's Mobile Sync?",
    answer:
      "Local-network phone companion. Same network, pairing tokens only."
  },
  {
    question: "What workflows are supported?",
    answer:
      "Practice, mock interviews, study. Follow your platform and institution rules."
  }
];
