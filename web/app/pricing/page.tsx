import { Metadata } from "next";
import PricingPageClient from "./PricingClient";

export const metadata: Metadata = {
  title: "Pricing | Meeting Flow",
  description:
    "Simple, transparent pricing for Meeting Flow. Choose from Starter, Professional, or Unlimited plans. Localized BDT pricing for Bangladesh.",
};

export default function PricingPage() {
  return <PricingPageClient />;
}
