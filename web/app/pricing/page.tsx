import { MarketingShell } from "@/components/marketing/marketing-shell";

export default function PricingPage() {
  return <MarketingShell ctaHref="/auth?next=/app/billing" ctaLabel="Start with an account" showInlinePricing />;
}
