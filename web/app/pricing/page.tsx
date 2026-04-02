import { MarketingShell } from "@/components/marketing/marketing-shell";
import { getMarketingPlans } from "@/lib/marketing-plans";

export default async function PricingPage() {
  const plans = await getMarketingPlans();
  return (
    <MarketingShell
      ctaHref="/sign-in?next=/app/billing"
      ctaLabel="Start with an account"
      showInlinePricing
      plans={plans}
    />
  );
}
