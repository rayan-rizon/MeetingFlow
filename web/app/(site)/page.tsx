import type { Metadata } from "next";
import { LandingPage } from "@/components/landing-primary/LandingPage";
import { FAQS } from "@/components/landing-primary/FAQ";
import { ALL_PLAN_COPY, formatMoney } from "@/lib/plans";
import { appConfig, absoluteUrl } from "@/lib/config";

export const metadata: Metadata = {
  // `absolute` so the root layout's "%s | Meeting Flow" template does not
  // append the brand name to a title that already contains it.
  title: {
    absolute:
      "Meeting Flow — Real-Time AI Meeting Assistant for macOS | Free Plan",
  },
  description:
    "Free real-time AI meeting assistant for macOS. Live transcription and answer suggestions for interviews, sales calls, client reviews and pitches — in an overlay that is invisible on screen share, on every plan. Paid plans from $9.99/mo.",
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

/**
 * Structured data.
 *
 * Three graphs rather than one blob, because they serve different surfaces:
 * the FAQ powers the expandable results Google shows under a listing, the
 * offer catalogue is what price-comparison snippets read, and the breadcrumb
 * keeps the site name in the result rather than a bare URL.
 *
 * The FAQ entries are generated from the same array the page renders, so the
 * markup can never describe questions the page does not answer — the exact
 * mismatch that gets rich results dropped.
 */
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
    operatingSystem: "macOS 13 or later",
    url: appConfig.siteUrl,
    description:
      "Real-time AI meeting assistant for macOS: live transcription and context-aware answer suggestions in an overlay excluded from screen capture, for interviews, sales calls, client reviews and pitches.",
    featureList: [
      "Live streaming transcription of system audio and microphone",
      "Overlay excluded from screen sharing and recording on every plan",
      "Answers grounded in your own résumé, documents and job description",
      "Optional fully on-device transcription",
      "Screen and code analysis",
      "Post-meeting transcript and report",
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
    // Stated here as well as in the copy: it is the fact the category's search
    // results are competing on, and the one we win.
    softwareHelp: absoluteUrl("/help"),
    isAccessibleForFree: true,
    // `lowest` is the entry paid price the marketing copy quotes; keeping it
    // derived means the two can never disagree.
    slogan: `Real-time AI for every meeting, from ${formatMoney(lowest, "USD")} a month`,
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

  return [faqJsonLd, productJsonLd, breadcrumbJsonLd];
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
