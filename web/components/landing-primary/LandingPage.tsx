import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";
import { ValuePillars } from "./ValuePillars";
import { HowItWorks } from "./HowItWorks";
import { Features } from "./Features";
import { Comparison } from "./Comparison";
import { FAQ } from "./FAQ";
import { CTASection } from "./CTASection";
import { LandingScrollReveal } from "./LandingScrollReveal";

export function LandingPage() {
  return (
    <LandingScrollReveal>
      <Hero />
      <LogoBar />
      <ValuePillars />
      <HowItWorks />
      <Features />
      <Comparison />
      <FAQ />
      <CTASection />
    </LandingScrollReveal>
  );
}
