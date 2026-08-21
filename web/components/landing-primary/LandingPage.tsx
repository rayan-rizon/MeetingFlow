import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";
import { ValuePillars } from "./ValuePillars";
import { HowItWorks } from "./HowItWorks";
import { Features } from "./Features";
import { Stealth } from "./Stealth";
import { UseCases } from "./UseCases";
import { Comparison } from "./Comparison";
import { Pricing } from "./Pricing";
import { FAQ } from "./FAQ";
import { CTASection } from "./CTASection";

/**
 * The landing page ships as static HTML.
 *
 * Every section below is a server component with CSS-only motion, so the route
 * sends almost no page-level JavaScript — the only client bundles on this URL
 * are the site header and the pricing teaser, which needs the visitor's region
 * to pick a currency.
 *
 * Order follows the questions a visitor asks in sequence:
 *
 *   Hero          what is it, and can I have it now
 *   LogoBar       where does it work
 *   ValuePillars  why this one instead of the tool I already found
 *   HowItWorks    what do I actually have to do
 *   Features      what can it do
 *   Stealth       can anyone see it — the objection that decides the install
 *   UseCases      when would I reach for it
 *   Comparison    is it really better than the alternatives
 *   Pricing       what does it cost
 *   FAQ           everything still unanswered
 *   CTASection    the final ask and download
 *
 * ValuePillars and Comparison are the two additions that changed the page's
 * job: it used to explain the product, and now it argues for it. The pillars
 * make the case in eight seconds for a reader who will not scroll; the table
 * settles it for the one who will.
 */
export function LandingPage() {
  return (
    <>
      <Hero />
      <LogoBar />
      <ValuePillars />
      <HowItWorks />
      <Features />
      <Stealth />
      <UseCases />
      <Comparison />
      <Pricing />
      <FAQ />
      <CTASection />
    </>
  );
}
