import type { Metadata } from "next";
import { getPlanCatalogue } from "@/lib/plan-catalogue";
import { ALL_PLAN_COPY, PRICING_FAQ } from "@/lib/plans";
import { appConfig, absoluteUrl } from "@/lib/config";
import {
  ORGANIZATION_ID,
  PRODUCT_ID,
  breadcrumbJsonLd,
  faqJsonLd,
  keywordsFor,
  pageMetadata,
} from "@/lib/seo";
import { SectionBadge } from "@/components/landing-primary/SectionBadge";
import { PricingTable, type DbPlan } from "./pricing-table";
import { CTASection } from "@/components/landing-primary/CTASection";

export const metadata: Metadata = pageMetadata({
  title: "Pricing & Plans",
  ogTitle: "Meeting Flow Pricing & Plans",
  description:
    "Compare Meeting Flow’s AI meeting assistant plans and subscriptions. Review transcription, live answer and screen analysis limits.",
  path: "/pricing",
  keywords: keywordsFor("pricing"),
});

export default async function PricingPage() {
  const data = await getPlanCatalogue();
  const plans = (data ?? []) as DbPlan[];

  const faqData = faqJsonLd(PRICING_FAQ);
  const breadcrumbData = breadcrumbJsonLd([
    { name: "Home", path: "/" },
    { name: "Pricing", path: "/pricing" },
  ]);

  const paid = plans.filter((plan) => plan.price_usd_cents > 0);
  const lowest = paid.length ? Math.min(...paid.map((plan) => plan.price_usd_cents)) : 0;
  const highest = Math.max(0, ...paid.map((plan) => plan.price_usd_cents));
  const hasFree = plans.some((plan) => plan.price_usd_cents === 0);

  const productJsonLd = {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    "@id": PRODUCT_ID,
    name: appConfig.name,
    applicationCategory: "BusinessApplication",
    applicationSubCategory: "AI meeting assistant",
    operatingSystem: "macOS 14 or later (Apple silicon)",
    url: absoluteUrl("/pricing"),
    publisher: { "@id": ORGANIZATION_ID },
    description:
      "Personal AI assistant for job interviews and client calls, with live answers grounded in documents and screen context, transcription and post-call reports.",
    offers: {
      "@type": "AggregateOffer",
      priceCurrency: "USD",
      lowPrice: hasFree ? "0" : (lowest / 100).toFixed(2),
      highPrice: (highest / 100).toFixed(2),
      offerCount: plans.length,
      availability: "https://schema.org/InStock",
      offers: plans.map((plan) => {
        const copy = ALL_PLAN_COPY.find((c) => c.id === plan.id);
        return {
          "@type": "Offer",
          name: plan.name,
          price: (plan.price_usd_cents / 100).toFixed(2),
          priceCurrency: "USD",
          description: copy?.tagline,
          url: absoluteUrl("/pricing"),
          availability: "https://schema.org/InStock",
        };
      }),
    },
  };

  const structuredData = [faqData, productJsonLd, breadcrumbData];

  return (
    <>
      {structuredData.map((graph, i) => (
        <script
          key={i}
          type="application/ld+json"
          suppressHydrationWarning
          dangerouslySetInnerHTML={{ __html: JSON.stringify(graph).replace(/</g, "\\u003c") }}
        />
      ))}

      <section className="relative isolate overflow-hidden bg-grain pt-28 pb-6 sm:pt-32 sm:pb-8">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-52 left-1/2 h-[520px] w-[960px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.14),transparent_66%)]" />
          <div className="absolute inset-0 bg-lattice-brand opacity-40" />
          <div className="absolute inset-x-0 bottom-0 h-48 bg-gradient-to-t from-surface-base to-transparent" />
        </div>

        <div className="mx-auto max-w-content px-4 text-center sm:px-6 md:px-10">
          <div className="flex justify-center">
            <SectionBadge>Pricing</SectionBadge>
          </div>
          <h1 className="mx-auto mt-4 sm:mt-5 max-w-3xl font-display text-[clamp(2.55rem,7.5vw,4.5rem)] leading-[1.06] sm:leading-[1.08] font-extrabold tracking-[-0.035em] text-balance text-ink">
            Pay for the meetings
            <br />
            <span className="text-gradient-brand">that actually matter.</span>
          </h1>
          <p className="mx-auto mt-3.5 sm:mt-5 max-w-xl text-[14.5px] sm:text-[15px] md:text-base leading-relaxed text-pretty text-ink-secondary">
            Compare AI meeting assistant plans and choose the right fit for your workflow. Upgrade or cancel from the
            portal in two clicks. No seats, no sales calls, and no long-term commitments.
          </p>
        </div>
      </section>

      <PricingTable dbPlans={(data ?? []) as DbPlan[]} />

      <CTASection
        badge="Try it first"
        title={
          <>
            Try it on a{" "}
            <span className="text-gradient-brand">real meeting first.</span>
          </>
        }
        description="Free gives you about 26 minutes of live meeting help and 5 screen captures a month, enough to judge it on your own call, not on a demo video."
        showCompareLink={false}
      />
    </>
  );
}
