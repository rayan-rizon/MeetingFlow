import "../styles/fonts.css";
import { lazy, Suspense } from "react";
import { Navbar } from "./components/Navbar";
import { Hero } from "./components/Hero";
import { LogoBar } from "./components/LogoBar";

const SoftwareReel = lazy(() => import("./components/SoftwareReel").then((m) => ({ default: m.SoftwareReel })));
const HowItWorks = lazy(() => import("./components/HowItWorks").then((m) => ({ default: m.HowItWorks })));
const Features = lazy(() => import("./components/Features").then((m) => ({ default: m.Features })));
const LiveDemo = lazy(() => import("./components/LiveDemo").then((m) => ({ default: m.LiveDemo })));
const UseCases = lazy(() => import("./components/UseCases").then((m) => ({ default: m.UseCases })));
const Pricing = lazy(() => import("./components/Pricing").then((m) => ({ default: m.Pricing })));
const CTASection = lazy(() => import("./components/CTASection").then((m) => ({ default: m.CTASection })));
const Footer = lazy(() => import("./components/Footer").then((m) => ({ default: m.Footer })));

export default function App() {
  return (
    <div
      className="min-h-screen w-full scroll-smooth"
      style={{ background: "#0a0a0a", scrollBehavior: "smooth" }}
    >
      <Navbar />
      <Hero />
      <LogoBar />
      <Suspense fallback={<div className="h-[520px] bg-[#0a0a0a]" />}>
        <SoftwareReel />
        <HowItWorks />
        <Features />
        <LiveDemo />
        <UseCases />
        <Pricing />
        <CTASection />
        <Footer />
      </Suspense>
    </div>
  );
}
