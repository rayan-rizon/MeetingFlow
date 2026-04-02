"use client";

import { Navbar } from "./Navbar";
import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";
import { HowItWorks } from "./HowItWorks";
import { Features } from "./Features";
import { LiveDemo } from "./LiveDemo";
import { UseCases } from "./UseCases";
import { Testimonials } from "./Testimonials";
import { Pricing } from "./Pricing";
import { Privacy } from "./Privacy";
import { CTASection } from "./CTASection";
import { Footer } from "./Footer";

export function LandingPage() {
  return (
    <div
      className="min-h-screen w-full scroll-smooth"
      style={{ background: "#0a0a0a", scrollBehavior: "smooth" }}
    >
      <Navbar />
      <Hero />
      <LogoBar />
      <HowItWorks />
      <Features />
      <LiveDemo />
      <UseCases />
      <Testimonials />
      <Pricing />
      <Privacy />
      <CTASection />
      <Footer />
    </div>
  );
}
