import type { Metadata } from "next";
import { createClient } from "@/lib/supabase/server";
import { PRICING_FAQ } from "@/lib/plans";
import { WEBSITE_ID, keywordsFor, pageMetadata } from "@/lib/seo";
import { PricingTable, type DbPlan } from "./pricing-table";
import { CTASection } from "@/components/landing-primary/CTASection";

export const metadata: Metadata = pageMetadata({
  title: "AI Meeting Assistant Pricing — Free Plan, Paid From $9.99",
  description:
    "Meeting Flow pricing: a genuinely free AI meeting assistant plan, paid tiers from $9.99/mo, regional pricing, and optional credit packs. No per-seat minimum.",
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
  const supabase = await createClient();
  const { data } = await supabase
    .from("subscription_plans")
    .select(
      "id,name,price_usd_cents,price_bdt_cents,credit_limit,credit_limit_bdt,usage_limit_minutes,vision_tier,max_profiles,sort_order",
    )
    .eq("is_active", true)
    .order("sort_order");

  return (
    <>
      <script
        type="application/ld+json"
        suppressHydrationWarning
        dangerouslySetInnerHTML={{ __html: JSON.stringify(faqJsonLd) }}
      />

      <section className="relative isolate overflow-hidden bg-grain pt-32 pb-8">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-52 left-1/2 h-[520px] w-[960px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.14),transparent_66%)]" />
          <div className="absolute inset-0 bg-lattice-brand opacity-40" />
          <div className="absolute inset-x-0 bottom-0 h-48 bg-gradient-to-t from-surface-base to-transparent" />
        </div>

        <div className="mx-auto max-w-content px-6 text-center md:px-10">
          <p className="mf-eyebrow">Pricing</p>
          <h1 className="mx-auto mt-5 max-w-3xl font-display text-[clamp(2.2rem,5.5vw,3.6rem)] leading-[1.06] font-extrabold tracking-tight text-ink">
            Pay for the meetings
            <br />
            <span className="text-gradient-brand">that actually matter.</span>
          </h1>
          <p className="mx-auto mt-6 max-w-xl text-[15px] leading-relaxed text-ink-secondary">
            Start free, upgrade when a week gets heavy, cancel from the portal in
            two clicks. No seats, no annual lock-in, no sales call.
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
        description="The free tier is enough to run a couple of full sessions. Judge it on your own call, not on a demo video."
        showCompareLink={false}
      />
    </>
  );
}
