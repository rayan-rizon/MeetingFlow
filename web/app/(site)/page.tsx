import type { Metadata } from "next";
import { LandingPage } from "@/components/landing-primary/LandingPage";
import { FAQS } from "@/components/landing-primary/FAQ";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { appConfig, absoluteUrl } from "@/lib/config";

export const metadata: Metadata = {
  title: {
    absolute:
      "Meeting Flow — Real-Time AI Meeting Assistant | Invisible on Screen Share",
  },
  description:
    "Real-time AI meeting assistant for macOS and Windows. Live dual-channel transcription and context-grounded AI answers for sales calls, technical interviews, client reviews, and pitches — 100% invisible on screen shares.",
  keywords: [
    "AI meeting assistant",
    "real-time AI meeting assistant",
    "AI copilot for meetings",
    "invisible meeting overlay",
    "undetectable AI meeting assistant",
    "live meeting transcription app",
    "AI interview copilot",
    "sales call AI assistant",
    "Cluely alternative",
    "Final Round AI alternative",
    "LockedIn AI alternative",
    "cheapest AI meeting assistant",
    "on-device transcription macOS",
    "Zoom AI assistant",
    "Google Meet AI assistant",
    "Microsoft Teams AI assistant",
  ],
  alternates: { canonical: "/" },
  openGraph: {
    title: "Meeting Flow — Real-Time AI for Every Meeting",
    description:
      "Live transcription and AI answers in an overlay nobody else can see. Works in any call, not just interviews. Free plan, paid from $9.99/mo.",
    url: "/",
    type: "website",
  },
};

function structuredData() {
  const faqJsonLd = {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    mainEntity: FAQS.map((item) => ({
      "@type": "Question",
      name: item.q,
      acceptedAnswer: { "@type": "Answer", text: item.a },
    })),
  };

  const paid = ALL_PLAN_COPY.filter((plan) => plan.fallbackUsdCents > 0);
  const lowest = Math.min(...paid.map((plan) => plan.fallbackUsdCents));
  const highest = Math.max(...paid.map((plan) => plan.fallbackUsdCents));

  const productJsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: appConfig.name,
    applicationCategory: "BusinessApplication",
    applicationSubCategory: "AI meeting assistant",
    operatingSystem: "macOS 13 or later, Windows 11",
    url: appConfig.siteUrl,
    description:
      "Real-time AI meeting assistant for macOS and Windows: live transcription and context-aware answer suggestions in an overlay excluded from screen capture, for interviews, sales calls, client reviews and pitches.",
    featureList: [
      "Dual-channel live streaming audio capture",
      "Overlay excluded from screen sharing and recording on every plan",
      "Answers grounded in your own résumé, documents and job description",
      "Optional fully on-device Whisper transcription",
      "Live screen OCR and code analysis",
      "Post-meeting transcript and intelligence report",
      "Universal support for Zoom, Google Meet, Teams, Webex, and Slack",
    ],
    offers: {
      "@type": "AggregateOffer",
      priceCurrency: "USD",
      lowPrice: "0",
      highPrice: (highest / 100).toFixed(2),
      offerCount: ALL_PLAN_COPY.length,
      availability: "https://schema.org/InStock",
      offers: ALL_PLAN_COPY.map((plan) => ({
        "@type": "Offer",
        name: plan.name,
        price: (plan.fallbackUsdCents / 100).toFixed(2),
        priceCurrency: "USD",
        description: plan.tagline,
        url: absoluteUrl("/pricing"),
      })),
    },
    softwareHelp: absoluteUrl("/help"),
    isAccessibleForFree: true,
    slogan: `Real-time AI for every meeting, from ${formatMoney(lowest, "USD")} a month`,
  };

  const howToJsonLd = {
    "@context": "https://schema.org",
    "@type": "HowTo",
    name: "How to use Meeting Flow during any video call",
    description: "Four steps to get real-time, screen-share invisible AI assistance in your meetings.",
    step: [
      {
        "@type": "HowToStep",
        position: 1,
        name: "Add Your Context",
        text: "Upload your resume, deal notes, battlecards, or role guidelines once.",
      },
      {
        "@type": "HowToStep",
        position: 2,
        name: "Start Any Meeting",
        text: "Join Zoom, Google Meet, Teams, or Webex. Meeting Flow reads your system audio directly with zero bots.",
      },
      {
        "@type": "HowToStep",
        position: 3,
        name: "Read Real-Time Guidance",
        text: "Sub-second speech-to-text detects questions and streams grounded talking points into your private HUD.",
      },
      {
        "@type": "HowToStep",
        position: 4,
        name: "Get Post-Call Intel",
        text: "Review structured summaries, talk ratios, extracted commitments, and export to PDF or markdown.",
      },
    ],
  };

  const breadcrumbJsonLd = {
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    itemListElement: [
      {
        "@type": "ListItem",
        position: 1,
        name: "Home",
        item: appConfig.siteUrl,
      },
    ],
  };

  return [faqJsonLd, productJsonLd, howToJsonLd, breadcrumbJsonLd];
}

export default function HomePage() {
  return (
    <>
      {structuredData().map((graph, i) => (
        <script
          key={i}
          type="application/ld+json"
          suppressHydrationWarning
          dangerouslySetInnerHTML={{ __html: JSON.stringify(graph) }}
        />
      ))}
      <LandingPage />
    </>
  );
}
