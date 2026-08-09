import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";
import { HowItWorks } from "./HowItWorks";
import { Features } from "./Features";
import { UseCases } from "./UseCases";
import { Pricing } from "./Pricing";
import { CTASection } from "./CTASection";

/**
 * The landing page ships as static HTML.
 *
 * Every section below is a server component with CSS-only motion, so the route
 * sends no page-level JavaScript at all — the only client bundle on this URL is
 * the site header. That is also why there are no `dynamic()` boundaries here
 * any more: there is nothing left to defer.
 */
export function LandingPage() {
  return (
    <>
      <Hero />
      <LogoBar />
      <HowItWorks />
      <Features />
      <UseCases />
      <Pricing />
      <CTASection />
    </>
  );
}
