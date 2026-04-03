"use client";

import { useEffect, useState } from "react";
import dynamic from "next/dynamic";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { Navbar } from "./Navbar";
import { Hero } from "./Hero";
import { LogoBar } from "./LogoBar";

// Dynamic imports for below-fold sections
const HowItWorks = dynamic(() => import("./HowItWorks").then((m) => ({ default: m.HowItWorks })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const Features = dynamic(() => import("./Features").then((m) => ({ default: m.Features })), {
  loading: () => <div className="h-96 bg-[#0d0d0d]" />,
});
const LiveDemo = dynamic(() => import("./LiveDemo").then((m) => ({ default: m.LiveDemo })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const UseCases = dynamic(() => import("./UseCases").then((m) => ({ default: m.UseCases })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const Testimonials = dynamic(() => import("./Testimonials").then((m) => ({ default: m.Testimonials })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const Pricing = dynamic(() => import("./Pricing").then((m) => ({ default: m.Pricing })), {
  loading: () => <div className="h-96 bg-[#0d0d0d]" />,
});
const Privacy = dynamic(() => import("./Privacy").then((m) => ({ default: m.Privacy })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const CTASection = dynamic(() => import("./CTASection").then((m) => ({ default: m.CTASection })), {
  loading: () => <div className="h-96 bg-[#0a0a0a]" />,
});
const Footer = dynamic(() => import("./Footer").then((m) => ({ default: m.Footer })), {
  loading: () => <div className="h-48 bg-[#080808]" />,
});

export function LandingPage() {
  const reducedMotion = useReducedMotion();
  const [gsapReady, setGsapReady] = useState(false);

  // Lazy load GSAP only when needed
  useEffect(() => {
    if (typeof window === "undefined" || reducedMotion) return;

    const initGSAP = async () => {
      const gsap = (await import("gsap")).default;
      const { ScrollTrigger } = await import("gsap/ScrollTrigger");
      
      gsap.registerPlugin(ScrollTrigger);
      
      // Configure GSAP defaults
      gsap.config({ nullTargetWarn: false });
      ScrollTrigger.defaults({ toggleActions: "play none none none" });
      
      // Refresh after fonts load
      document.fonts.ready.then(() => ScrollTrigger.refresh());
      
      setGsapReady(true);
    };

    initGSAP();

    return () => {
      // Cleanup will be handled by individual components
    };
  }, [reducedMotion]);

  return (
    <div
      className="min-h-screen w-full scroll-smooth"
      style={{ 
        background: "#0a0a0a", 
        scrollBehavior: "smooth",
      }}
    >
      <Navbar />
      <main>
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
      </main>
      <Footer />
    </div>
  );
}
