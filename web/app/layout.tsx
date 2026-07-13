import type { Metadata } from "next";
import "@/app/globals.css";
import { TopNav } from "@/components/app/top-nav";
import { PageTransition } from "@/components/app/page-transition";
import { createClient } from "@/lib/supabase/server";
import { appConfig } from "@/lib/config";

export const metadata: Metadata = {
  title: {
    default: "Meeting Flow — Real-Time AI Meeting Assistant & Interview Copilot",
    template: "%s | Meeting Flow",
  },
  description:
    "Meeting Flow is a real-time AI meeting assistant for macOS and Windows. Get live meeting transcription and instant, context-aware answer suggestions for job interviews, sales calls, investor pitches, and board meetings — powered by Whisper and Gemini.",
  keywords: [
    "AI meeting assistant",
    "real-time interview assistant",
    "AI interview copilot",
    "interview answer assistant",
    "live meeting transcription",
    "meeting transcription app",
    "real-time speech to text",
    "sales call AI assistant",
    "investor pitch assistant",
    "AI copilot for meetings",
    "Whisper transcription app",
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
  icons: {
    icon: [{ url: "/icon.png", type: "image/png" }],
    apple: [{ url: "/icon.png", type: "image/png" }],
  },
  openGraph: {
    title: "Meeting Flow | Real-Time AI Meeting Assistant",
    description:
      "Live transcription, contextual AI response suggestions, dashboard billing, and desktop downloads for high-stakes meetings.",
    url: "/",
    siteName: "Meeting Flow",
    type: "website",
    images: [{ url: "/icon.png", width: 735, height: 735, alt: "Meeting Flow" }],
  },
  twitter: {
    card: "summary_large_image",
    title: "Meeting Flow | Real-Time AI Meeting Assistant",
    description:
      "AI-powered live transcription and response suggestions for interviews, sales calls, pitches, and board meetings.",
    images: ["/icon.png"],
  },
  other: {
    preconnect: "https://images.unsplash.com",
    "dns-prefetch": "https://images.unsplash.com",
  },
};

export default async function RootLayout({
  children
}: Readonly<{
  children: React.ReactNode;
}>) {
  const supabase = await createClient();
  const {
    data: { user }
  } = await supabase.auth.getUser();
  const softwareJsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: appConfig.name,
    applicationCategory: "BusinessApplication",
    operatingSystem: "macOS, Windows",
    description:
      "Real-time AI meeting assistant with live transcription, contextual response suggestions, account management, billing, and desktop downloads.",
    url: appConfig.siteUrl,
    offers: {
      "@type": "AggregateOffer",
      lowPrice: "0",
      highPrice: "19.99",
      priceCurrency: "USD",
      offerCount: 4,
      availability: "https://schema.org/InStock",
    },
  };

  return (
    <html lang="en">
      <body className="min-h-screen bg-graphite font-sans text-white antialiased overflow-x-hidden">
        <script
          type="application/ld+json"
          suppressHydrationWarning
          dangerouslySetInnerHTML={{ __html: JSON.stringify(softwareJsonLd) }}
        />
        <TopNav isAuthenticated={Boolean(user)} />
        <PageTransition>
          {children}
        </PageTransition>
      </body>
    </html>
  );
}
