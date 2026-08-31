import type { Metadata } from "next";
import { LandingPage } from "@/components/landing-primary/LandingPage";
import { FAQS } from "@/components/landing-primary/FAQ";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { appConfig, absoluteUrl } from "@/lib/config";
import {
  ORGANIZATION_ID,
  WEBSITE_ID,
  keywordsFor,
  pageMetadata,
} from "@/lib/seo";

/**
 * The title leads with "AI meeting assistant" because that is the phrase with
 * the demand behind it (3.6k/mo US). The two qualifiers after the dash are the
 * ones this product can actually defend — competitors send a bot into the call
 * and show up in the participant list. See lib/seo.ts for the keyword map.
 */
export const metadata: Metadata = {
  ...pageMetadata({
    title: "AI Meeting Assistant — No Bot, Invisible on Screen Share",
    description:
      "Real-time AI meeting assistant for Zoom, Teams and Google Meet. Live transcription and grounded answers — no bot joins your call, and the overlay stays invisible on screen share.",
    path: "/",
    keywords: keywordsFor("home"),
    ogTitle: "Meeting Flow — Real-Time AI Meeting Assistant, No Bot Required",
    ogDescription:
      "Live transcription and AI answers in an overlay nobody else can see. No bot joins your call. Free plan, paid from $9.99/mo.",
  }),
  // The homepage is the one route that should not carry the "| Meeting Flow"
  // suffix — it leads with the category term instead.
  title: { absolute: "AI Meeting Assistant — No Bot, Invisible on Screen Share" },
};

function structuredData() {
  const faqJsonLd = {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    isPartOf: { "@id": WEBSITE_ID },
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
    publisher: { "@id": ORGANIZATION_ID },
    description:
      "Real-time AI meeting assistant for macOS and Windows: live transcription and context-aware answer suggestions in an overlay excluded from screen capture, for interviews, sales calls, client reviews and pitches. No meeting bot joins the call.",
    featureList: [
      "Runs without a meeting bot — nothing joins the participant list",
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
