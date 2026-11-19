import { getPlanCatalogue } from "@/lib/plan-catalogue";
import type { Metadata } from "next";
import { LandingPage } from "@/components/landing-primary/LandingPage";
import { FAQS } from "@/components/landing-primary/FAQ";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { appConfig, absoluteUrl } from "@/lib/config";
import {
  HOME_SEO,
  ORGANIZATION_ID,
  PRODUCT_ID,
  WEBSITE_ID,
  keywordsFor,
  pageMetadata,
} from "@/lib/seo";

export const metadata: Metadata = {
  ...pageMetadata({
    ...HOME_SEO,
    path: "/",
    keywords: keywordsFor("home"),
  }),
  // The homepage owns its complete title, including the brand exactly once.
  title: { absolute: HOME_SEO.title },
};

async function structuredData() {
  const catalogue = await getPlanCatalogue();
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

  const paid = catalogue.filter((plan) => plan.price_usd_cents > 0);
  const lowest = paid.length ? Math.min(...paid.map((plan) => plan.price_usd_cents)) : 0;
  const highest = Math.max(0, ...paid.map((plan) => plan.price_usd_cents));

  const productJsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    "@id": PRODUCT_ID,
    name: appConfig.name,
    applicationCategory: "BusinessApplication",
    applicationSubCategory: "AI meeting assistant",
    operatingSystem: "macOS 14 or later (Apple silicon)",
    url: appConfig.siteUrl,
    publisher: { "@id": ORGANIZATION_ID },
    description:
      "Personal AI assistant for job interviews and freelance client calls, with live answers grounded in documents and screen context, transcription and post-call reports. Available for Mac; Windows is coming soon.",
    featureList: [
      "Live answers grounded in documents, profiles and screen context",
      "Dual-channel live streaming audio capture",
      "Overlay excluded from screen sharing and recording on every plan",
      "Answers grounded in agendas, documents, proposals, prior calls, or interview materials",
      "Optional fully on-device Whisper transcription",
      "Live screen OCR and code analysis",
      "Post-meeting transcript and intelligence report",
      "Universal support for Zoom, Google Meet, Teams, Webex, and Slack",
      "Runs without a meeting bot — nothing joins the participant list",
    ],
    offers: {
      "@type": "AggregateOffer",
      priceCurrency: "USD",
      lowPrice: "0",
      highPrice: (highest / 100).toFixed(2),
      offerCount: catalogue.length,
      availability: "https://schema.org/InStock",
      offers: catalogue.map((plan) => ({
        "@type": "Offer",
        name: plan.name,
        price: (plan.price_usd_cents / 100).toFixed(2),
        priceCurrency: "USD",
        description: ALL_PLAN_COPY.find(copy => copy.id === plan.id)?.tagline,
        url: absoluteUrl("/pricing"),
      })),
    },
    softwareHelp: absoluteUrl("/help"),
    isAccessibleForFree: true,
    slogan: `Real-time AI for every meeting, from ${formatMoney(lowest)} a month`,
  };

  const howToJsonLd = {
    "@context": "https://schema.org",
    "@type": "HowTo",
    name: "How to use Meeting Flow during any video call",
    description: "Four steps to get live AI answers grounded in your context during meetings.",
    step: [
      {
        "@type": "HowToStep",
        position: 1,
        name: "Add Your Context",
        text: "Upload your resume, proposals, battlecards, or role guidelines once.",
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

export default async function HomePage() {
  const paid = (await getPlanCatalogue()).filter(plan => plan.price_usd_cents > 0);
  const startingCents = paid.length ? Math.min(...paid.map(plan => plan.price_usd_cents)) : 0;
  return (
    <>
      {(await structuredData()).map((graph, i) => (
        <script
          key={i}
          type="application/ld+json"
          suppressHydrationWarning
          dangerouslySetInnerHTML={{ __html: JSON.stringify(graph).replace(/</g, "\\u003c") }}
        />
      ))}
      <LandingPage startingPrice={formatMoney(startingCents)} />
    </>
  );
}
