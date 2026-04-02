import "../styles/fonts.css";
import { Navbar } from "./components/Navbar";
import { Hero } from "./components/Hero";
import { LogoBar } from "./components/LogoBar";
import { HowItWorks } from "./components/HowItWorks";
import { Features } from "./components/Features";
import { LiveDemo } from "./components/LiveDemo";
import { UseCases } from "./components/UseCases";
import { Testimonials } from "./components/Testimonials";
import { Pricing } from "./components/Pricing";
import { Privacy } from "./components/Privacy";
import { CTASection } from "./components/CTASection";
import { Footer } from "./components/Footer";

export default function App() {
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