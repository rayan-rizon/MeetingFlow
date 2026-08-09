import type { Metadata } from "next";
import Link from "next/link";
import { ArrowRight } from "lucide-react";
import { createClient } from "@/lib/supabase/server";
import { PRICING_FAQ } from "@/lib/plans";
import { PricingTable, type DbPlan } from "./pricing-table";

export const metadata: Metadata = {
  title: "Pricing",
  description:
    "Meeting Flow pricing: a free tier with 100 AI credits, then Starter, Pro and Premium. Local pricing in BDT for Bangladesh. Cancel any time.",
  alternates: { canonical: "/pricing" },
};

const faqJsonLd = {
  "@context": "https://schema.org",
  "@type": "FAQPage",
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
      "id,name,price_usd_cents,price_bdt_cents,credit_limit,usage_limit_minutes,sort_order",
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
          <div className="absolute -top-52 left-1/2 h-[520px] w-[960px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.14),transparent_66%)]" />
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

      <section className="mx-auto my-24 max-w-content px-6 md:px-10">
        <div className="flex flex-col items-center gap-5 rounded-4xl border border-hairline bg-white/[0.02] px-8 py-14 text-center">
          <h2 className="font-display text-2xl font-bold text-ink">
            Try it on a real meeting first
          </h2>
          <p className="max-w-md text-[13px] leading-relaxed text-ink-tertiary">
            The free tier is enough to run a couple of full sessions. Judge it on
            your own call, not on a demo video.
          </p>
          <Link
            href="/download"
            className="mt-2 inline-flex h-11 items-center gap-2 rounded-full bg-brand-400 px-6 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
          >
            Download Meeting Flow
            <ArrowRight className="size-4" />
          </Link>
        </div>
      </section>
    </>
  );
}
