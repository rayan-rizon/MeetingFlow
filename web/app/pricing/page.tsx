import { Metadata } from "next";
import PricingPageClient from "./PricingClient";
import { createClient } from "@/lib/supabase/server";

export const metadata: Metadata = {
  title: "Pricing — AI Meeting Assistant Plans from $9.99/mo",
  description:
    "Transparent Meeting Flow pricing: free plan with 100 AI credits, Starter $9.99/mo, Pro $14.99/mo, Premium $19.99/mo. Real-time AI interview and meeting assistance with localized BDT pricing for Bangladesh.",
  alternates: {
    canonical: "/pricing",
  },
};

const faqJsonLd = {
  "@context": "https://schema.org",
  "@type": "FAQPage",
  mainEntity: [
    {
      "@type": "Question",
      name: "Can I switch Meeting Flow plans later?",
      acceptedAnswer: {
        "@type": "Answer",
        text: "Yes — upgrade or downgrade at any time through your billing portal. Changes take effect at the next billing cycle.",
      },
    },
    {
      "@type": "Question",
      name: "What happens to unused AI credits?",
      acceptedAnswer: {
        "@type": "Answer",
        text: "Credits reset at the start of each billing cycle. They do not carry over to the next month.",
      },
    },
    {
      "@type": "Question",
      name: "Is there a free plan?",
      acceptedAnswer: {
        "@type": "Answer",
        text: "Yes. The Free plan includes 100 AI credits and 20 minutes of meeting runtime each month, with no credit card required.",
      },
    },
    {
      "@type": "Question",
      name: "Does Meeting Flow work on both macOS and Windows?",
      acceptedAnswer: {
        "@type": "Answer",
        text: "Yes. The desktop runtime supports both platforms. Download links are available from your account dashboard after subscribing.",
      },
    },
  ],
};

export default async function PricingPage() {
  const supabase = await createClient();
  const { data: plans } = await supabase
    .from("subscription_plans")
    .select("id,name,sort_order,price_usd_cents,price_bdt_cents,credit_limit,usage_limit_minutes,features")
    .eq("is_active", true)
    .order("sort_order");

  return (
    <>
      <script
        type="application/ld+json"
        suppressHydrationWarning
        dangerouslySetInnerHTML={{ __html: JSON.stringify(faqJsonLd) }}
      />
      <PricingPageClient dbPlans={plans ?? []} />
    </>
  );
}
