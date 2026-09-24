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
 * The title keeps the category phrase intact, then leads with the product's
 * defensible difference: private assistance that never appears in a screen
 * share. See lib/seo.ts for the keyword map and dated research notes.
 */
export const metadata: Metadata = {
  ...pageMetadata({
    title: "Invisible AI Meeting Assistant for Every Call | Meeting Flow",
    description:
      "Get real-time answers, live transcription and meeting notes in Zoom, Teams, Meet and more. Meeting Flow stays invisible on screen share—no meeting bot.",
    path: "/",
    keywords: keywordsFor("home"),
    ogTitle: "Invisible AI for Every Meeting | Meeting Flow",
    ogDescription:
      "Private, real-time answers and transcription for sales calls, client meetings, team syncs, presentations and interviews. No bot joins the call.",
  }),
  // Keep the homepage title absolute so the root template cannot append the
  // brand a second time.
  title: {
    absolute: "Invisible AI Meeting Assistant for Every Call | Meeting Flow",
  },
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
    operatingSystem: "macOS 14 or later, Windows 11",
    url: appConfig.siteUrl,
    publisher: { "@id": ORGANIZATION_ID },
    description:
      "Invisible AI meeting assistant for macOS and Windows with live transcription, meeting notes and context-aware answers for sales calls, client meetings, team syncs, presentations and interviews. No meeting bot joins the call.",
    featureList: [
      "Runs without a meeting bot — nothing joins the participant list",
      "Dual-channel live streaming audio capture",
      "Overlay excluded from screen sharing and recording on every plan",
      "Answers grounded in agendas, documents, deal notes, prior meetings, or interview materials",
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
