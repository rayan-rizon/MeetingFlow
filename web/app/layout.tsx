import type { Metadata, Viewport } from "next";
import "@/app/globals.css";
import { fontClassNames } from "@/lib/fonts";
import { appConfig } from "@/lib/config";

export const metadata: Metadata = {
  title: {
    default: "Meeting Flow — Real-Time AI Meeting Assistant for Every Call",
    template: "%s | Meeting Flow",
  },
  description:
    "Meeting Flow is a real-time AI meeting assistant for macOS. Live transcription and context-aware answer suggestions for sales calls, client reviews, interviews and pitches — in an overlay that is invisible on screen share, on every plan including free.",
  keywords: [
    "AI meeting assistant",
    "real-time AI meeting assistant",
    "invisible meeting overlay",
    "undetectable AI meeting assistant",
    "Cluely alternative",
    "real-time interview assistant",
    "AI interview copilot",
    "interview answer assistant",
    "live meeting transcription",
    "meeting transcription app",
    "real-time speech to text",
    "sales call AI assistant",
    "investor pitch assistant",
    "AI copilot for meetings",
    "on-device transcription option",
    "macOS meeting assistant",
    "Windows meeting assistant",
  ],
  metadataBase: new URL(appConfig.siteUrl),
  alternates: {
    canonical: "/",
  },
  robots: {
    index: true,
    follow: true,
  },
  // Keep the original gold logo in dark mode and add only a subtle edge in
  // light mode so the transparent mark stays legible without a background box.
  // Versioned URLs also prevent Safari from reusing an older cached favicon.
  icons: {
    icon: [
      {
        url: "/favicon-light-20260821.png",
        sizes: "512x512",
        type: "image/png",
        media: "(prefers-color-scheme: light)",
      },
      {
        url: "/favicon-full-20260821.png",
        sizes: "512x512",
        type: "image/png",
        media: "(prefers-color-scheme: dark)",
      },
      {
        url: "/favicon-light-20260821-32.png",
        sizes: "32x32",
        type: "image/png",
        media: "(prefers-color-scheme: light)",
      },
      {
        url: "/favicon-full-20260821-32.png",
        sizes: "32x32",
        type: "image/png",
        media: "(prefers-color-scheme: dark)",
      },
    ],
    shortcut: "/favicon-light-20260821.ico",
    apple: [
      {
        url: "/apple-touch-icon-light-20260821.png",
        sizes: "180x180",
        type: "image/png",
        media: "(prefers-color-scheme: light)",
      },
      {
        url: "/apple-touch-icon-full-20260821.png",
        sizes: "180x180",
        type: "image/png",
        media: "(prefers-color-scheme: dark)",
      },
    ],
  },
  manifest: "/site.webmanifest",
  openGraph: {
    title: "Meeting Flow | Real-Time AI Meeting Assistant",
    description:
      "Live transcription and AI answers in an overlay nobody else can see — for every meeting, not just interviews. Free plan, paid from $9.99/mo.",
    url: "/",
    siteName: "Meeting Flow",
    type: "website",
    images: [{ url: "/icon.png", width: 735, height: 735, alt: "Meeting Flow" }],
  },
  twitter: {
    card: "summary_large_image",
    title: "Meeting Flow | Real-Time AI Meeting Assistant",
    description:
      "Live AI transcription and answer suggestions for every meeting, hidden from screen share on every plan. Free to start.",
    images: ["/icon.png"],
  },
};

export const viewport: Viewport = {
  themeColor: "#07070a",
  colorScheme: "dark",
};


export default function RootLayout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en" className={fontClassNames} suppressHydrationWarning>
      <body className="min-h-screen overflow-x-hidden bg-surface-base font-sans text-ink-primary antialiased">
        <a
          href="#main"
          className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-100 focus:rounded-lg focus:bg-brand-400 focus:px-4 focus:py-2 focus:text-sm focus:font-bold focus:text-brand-fg"
        >
          Skip to content
        </a>
        {children}
      </body>
    </html>
  );
}
