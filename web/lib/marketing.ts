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
    title: "Native desktop runtime",
    body:
      "Meeting Flow ships as native clients on macOS and Windows, with platform-specific audio capture and UI behavior.",
    points: [
      "macOS uses Swift/AppKit with SwiftUI surfaces",
      "Windows targets WinUI 3 with a maintained WPF fallback",
      "Shared domain logic is exposed through Rust bindings"
    ]
  },
  {
    id: "speech",
    title: "Hybrid speech pipeline",
    body:
      "The app combines local transcription engines with optional cloud transcription through the authenticated proxy path.",
    points: [
      "Dual-source capture for microphone and system audio",
      "Turn attribution and speech-activity handling in STT service",
      "Cloud transcription is usage-gated by subscription state"
    ]
  },
  {
    id: "context",
    title: "Context-aware response flow",
    body:
      "Profiles, session history, and prompt assembly are scoped per account so response behavior stays consistent.",
    points: [
      "Setup profile drives persona and meeting preferences",
      "Session and cache state are stored per authenticated user",
      "Response generation streams through the Supabase proxy"
    ]
  },
  {
    id: "billing",
    title: "Account and billing control surface",
    body:
      "The web app handles onboarding, setup, subscription management, and download distribution for native clients.",
    points: [
      "Authentication via Supabase with email/password or Google",
      "Stripe checkout and customer portal edge functions",
      "Usage summaries and plan limits in account workspace"
    ]
  },
  {
    id: "sync",
    title: "Local network mobile sync",
    body:
      "A built-in local web server can mirror live hints to a phone browser on the same network.",
    points: [
      "Random local port with generated pairing secret",
      "WebSocket push from desktop session to companion page",
      "Designed for LAN usage instead of public internet hosting"
    ]
  }
];

export const workflowSteps = [
  {
    step: "01",
    title: "Create an account",
    body:
      "Sign in with email/password or Google, then access the account workspace in the web control surface."
  },
  {
    step: "02",
    title: "Configure setup profile",
    body:
      "Define role, company context, resume details, and language preferences so prompts are tailored correctly."
  },
  {
    step: "03",
    title: "Run the native app",
    body:
      "Launch the macOS or Windows client, sign in with the same account, and start a meeting workflow."
  }
];

export const securityPoints = [
  "Tokens are stored in Keychain (macOS) or Windows Credential Manager.",
  "Cloud AI and transcription calls are proxied through authenticated Supabase endpoints.",
  "Profile, cache, and session artifacts are scoped per user account directory.",
  "Mobile Sync pairing relies on a generated local access token."
];

export const landingFaq = [
  {
    question: "Is the web app the live meeting runtime?",
    answer:
      "No. The web app is the account and billing layer. Live capture, transcription orchestration, and overlays run in the native desktop clients."
  },
  {
    question: "How are plan changes handled?",
    answer:
      "Checkout and customer-portal flows run through Stripe via Supabase edge functions, and subscription state is reflected in account usage gating."
  },
  {
    question: "What is Mobile Sync?",
    answer:
      "Mobile Sync is a local-network companion view served from your desktop app with a pairing secret. It is intended for same-network usage."
  },
  {
    question: "What usage scenarios are supported?",
    answer:
      "Repository guidance positions Meeting Flow for lawful practice, mock interview, and study workflows. Users are responsible for following platform and institutional rules."
  }
];
