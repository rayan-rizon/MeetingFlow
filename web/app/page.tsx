import { MarketingShell } from "@/components/marketing/marketing-shell";
import { getMarketingPlans } from "@/lib/marketing-plans";

export default async function HomePage() {
  const plans = await getMarketingPlans();
  return <MarketingShell plans={plans} />;
}
