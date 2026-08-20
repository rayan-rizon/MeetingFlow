import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";
import { HowItWorks } from "./HowItWorks";
import { Features } from "./Features";
import { Stealth } from "./Stealth";
import { UseCases } from "./UseCases";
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
 * Order follows the questions a visitor asks in sequence: what is it (Hero),
 * where does it work (LogoBar), how do I use it (HowItWorks), what can it do
 * (Features), can anyone see it (Stealth — the objection that decides the
 * install), when would I reach for it (UseCases), what does it cost (Pricing),
 * and everything still unanswered (FAQ) before the last ask.
 */
export function LandingPage() {
  return (
    <>
      <Hero />
      <LogoBar />
      <HowItWorks />
      <Features />
      <Stealth />
      <UseCases />
      <Pricing />
      <FAQ />
      <CTASection />
    </>
  );
}
