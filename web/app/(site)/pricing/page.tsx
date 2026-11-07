import type { Metadata } from "next";
import { getPlanCatalogue } from "@/lib/plan-catalogue";
import { PRICING_FAQ } from "@/lib/plans";
import { WEBSITE_ID, keywordsFor, pageMetadata } from "@/lib/seo";
import { SectionBadge } from "@/components/landing-primary/SectionBadge";
import { PricingTable, type DbPlan } from "./pricing-table";
import { CTASection } from "@/components/landing-primary/CTASection";

export const metadata: Metadata = pageMetadata({
  title: "Pricing & Free Plan",
  ogTitle: "Meeting Flow Pricing & Free Plan",
  description:
    "Compare Meeting Flow’s free AI meeting assistant plan, paid subscriptions and credit packs. Review transcription, live answer and screen analysis limits.",
  path: "/pricing",
  keywords: keywordsFor("pricing"),
});

const faqJsonLd = {
  "@context": "https://schema.org",
  "@type": "FAQPage",
  isPartOf: { "@id": WEBSITE_ID },
  mainEntity: PRICING_FAQ.map((item) => ({
    "@type": "Question",
    name: item.q,
    acceptedAnswer: { "@type": "Answer", text: item.a },
  })),
};

export default async function PricingPage() {
  const data = await getPlanCatalogue();

  return (
    <>
      <script
        type="application/ld+json"
        suppressHydrationWarning
        dangerouslySetInnerHTML={{ __html: JSON.stringify(faqJsonLd) }}
      />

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
            Compare AI meeting assistant plans, start free, and upgrade when a week gets heavy. Cancel from the portal in
            two clicks. No seats, no sales call, and a 48-hour refund on new subscriptions.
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
