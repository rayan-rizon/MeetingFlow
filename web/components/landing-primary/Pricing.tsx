import Link from "next/link";
import { motion, useInView } from "framer-motion";
import { useEffect, useRef, useState } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { Check, Zap } from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

gsap.registerPlugin(ScrollTrigger);

const plans = [
  {
    id: "starter",
    name: "Starter",
    price: { monthly: 9.99, annual: 7.99 },
    description: "Perfect for occasional interviews and job seekers.",
    color: "#6b7280",
    features: [
      "600 AI credits per month",
      "300 minutes of meeting runtime",
      "Fast streaming AI model",
      "Resume parsing & context profiles",
      "Job description matching",
      "Email support",
    ],
    cta: "Start with Starter",
    popular: false,
  },
  {
    id: "pro",
    name: "Pro",
    price: { monthly: 14.99, annual: 11.99 },
    description: "The choice for active professionals and sales teams.",
    color: "#f6a50d",
    features: [
      "3,000 AI credits per month",
      "900 minutes of meeting runtime",
      "Fast + advanced AI models",
      "Resume parsing & context profiles",
      "AI feedback & analytics",
      "Screen capture support",
    ],
    cta: "Go Pro",
    popular: true,
  },
  {
    id: "unlimited",
    name: "Premium",
    price: { monthly: 19.99, annual: 15.99 },
    description: "Maximum power for executives and consulting teams.",
    color: "#f6a50d",
    features: [
      "7,000 AI credits per month",
      "1,200 minutes of meeting runtime",
      "Fast + advanced AI models",
      "AI feedback & analytics",
      "Screen capture support",
      "Priority support",
    ],
    cta: "Go Premium",
    popular: false,
  },
];

export function Pricing() {
  const [annual, setAnnual] = useState(false);
  const titleRef = useRef(null);
  const cardsRef = useRef<HTMLDivElement>(null);
  const titleInView = useInView(titleRef, { once: true });
  const reducedMotion = useReducedMotion();

  // GSAP flip-in animation for pricing cards
  useEffect(() => {
    if (!cardsRef.current || reducedMotion) return;

    const cards = cardsRef.current.querySelectorAll(".pricing-card");

    gsap.fromTo(
      cards,
      { 
        opacity: 0, 
        y: 60, 
        rotateX: -15,
        scale: 0.95,
      },
      {
        opacity: 1,
        y: 0,
        rotateX: 0,
        scale: 1,
        duration: 0.8,
        stagger: 0.15,
        ease: "power3.out",
        scrollTrigger: {
          trigger: cardsRef.current,
          start: "top 85%",
          toggleActions: "play none none none",
        },
      }
    );
  }, [reducedMotion]);

  return (
    <section id="pricing" className="scroll-mt-28 bg-[#0d0d0d] px-6 py-16">
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-14"
        >
          <div className="mb-4 flex justify-center">
            <SectionBadge>Pricing</SectionBadge>
          </div>
          <h2
            className="text-white"
            style={{
              fontFamily: "var(--font-display)",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Plans that pay for themselves{" "}
            <span
              style={{
                background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              in one meeting
            </span>
          </h2>
          <p
            className="text-[#6b7280] mt-4 max-w-xl mx-auto"
            style={{ fontFamily: "var(--font-body)", fontSize: "1rem", lineHeight: 1.7 }}
          >
            Start free with 100 AI credits and 20 minutes of runtime every month — no card required.
            Upgrade when you need more. Cancel anytime.
          </p>

          {/* Toggle */}
          <div className="flex items-center justify-center gap-3 mt-8">
            <span
              className={`text-sm transition-colors ${!annual ? "text-white" : "text-[#4b5563]"}`}
              style={{ fontFamily: "var(--font-body)" }}
            >
              Monthly
            </span>
            <button
              onClick={() => setAnnual(!annual)}
              className={`relative w-12 h-6 rounded-full transition-colors ${
                annual ? "bg-[#f6a50d]" : "bg-[#2a2a2a]"
              }`}
            >
              <div
                className={`absolute top-1 w-4 h-4 rounded-full bg-white transition-transform ${
                  annual ? "translate-x-7" : "translate-x-1"
                }`}
              />
            </button>
            <span
              className={`text-sm transition-colors ${annual ? "text-white" : "text-[#4b5563]"}`}
              style={{ fontFamily: "var(--font-body)" }}
            >
              Annual{" "}
              <span className="text-[#f6a50d] text-xs ml-1">Save 20%</span>
            </span>
          </div>
        </motion.div>

        {/* Plans */}
        <div ref={cardsRef} className="grid grid-cols-1 md:grid-cols-3 gap-6 mb-16 items-center" style={{ perspective: "1000px" }}>
          {plans.map((plan) => (
            <motion.div
              key={plan.id}
              className={`pricing-card relative rounded-3xl p-8 flex flex-col border transition-all duration-300 group hover:-translate-y-2 ${
                plan.popular
                  ? "border-[#f6a50d]/50 bg-gradient-to-b from-[#1a1200] to-[#0f0a00] z-10"
                  : "border-[#1a1a1a] bg-[#0f0f0f] hover:border-[#f6a50d]/30 z-0"
              }`}
              style={{ 
                boxShadow: plan.popular ? "0 20px 60px rgba(246, 165, 13, 0.15)" : "0 10px 40px rgba(0,0,0,0.5)",
                transformStyle: "preserve-3d",
              }}
              whileHover={{ 
                boxShadow: plan.popular 
                  ? "0 30px 80px rgba(246, 165, 13, 0.25)" 
                  : "0 20px 50px rgba(0,0,0,0.6)",
              }}
            >
              {plan.popular && (
                <div className="absolute -top-4 left-1/2 -translate-x-1/2 shadow-xl shadow-[#f6a50d]/20 rounded-full">
                  <div
                    className="flex items-center gap-1.5 px-5 py-2 rounded-full text-[#1a0f00] text-xs"
                    style={{
                      background: "linear-gradient(135deg, #f6a50d 0%, #c47f06 100%)",
                      fontFamily: "var(--font-body)",
                      fontWeight: 700,
                      letterSpacing: "0.5px",
                    }}
                  >
                    <Zap size={13} className="fill-black" />
                    Most Popular
                  </div>
                </div>
              )}

              <div className="mb-6">
                <h3
                  className="text-white mb-1"
                  style={{
                    fontFamily: "var(--font-display)",
                    fontWeight: 700,
                    fontSize: "1.2rem",
                  }}
                >
                  {plan.name}
                </h3>
                <p
                  className="text-[#6b7280] text-sm mb-5"
                  style={{ fontFamily: "var(--font-body)" }}
                >
                  {plan.description}
                </p>
                <div className="flex items-baseline gap-1">
                  <span
                    style={{
                      fontFamily: "var(--font-display)",
                      fontWeight: 800,
                      fontSize: "3rem",
                      letterSpacing: "-0.02em",
                      lineHeight: 1,
                      ...(plan.popular
                        ? {
                            background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
                            WebkitBackgroundClip: "text",
                            WebkitTextFillColor: "transparent",
                            backgroundClip: "text",
                          }
                        : { color: "white" }),
                    }}
                  >
                    ${annual ? plan.price.annual : plan.price.monthly}
                  </span>
                  <span
                    className="text-[#4b5563] text-sm font-medium"
                    style={{ fontFamily: "var(--font-body)" }}
                  >
                    /mo
                  </span>
                </div>
              </div>

              <ul className="space-y-3 flex-1 mb-7">
                {plan.features.map((feat) => (
                  <li key={feat} className="flex items-center gap-3">
                    <Check
                      size={14}
                      style={{ color: plan.popular ? "#f6a50d" : "#4b5563", flexShrink: 0 }}
                    />
                    <span
                      className="text-[#9ca3af] text-sm"
                      style={{ fontFamily: "var(--font-body)" }}
                    >
                      {feat}
                    </span>
                  </li>
                ))}
              </ul>

              <Link
                href={`/sign-in?next=/dashboard/billing&plan=${plan.id}`}
                className="relative inline-flex w-full items-center justify-center py-4 rounded-xl text-sm transition-all duration-300 overflow-hidden group/btn"
                style={{
                  fontFamily: "var(--font-body)",
                  fontWeight: 600,
                  ...(plan.popular
                    ? {
                        background: "linear-gradient(135deg, #f6a50d 0%, #c47f06 100%)",
                        color: "black",
                        boxShadow: "0 8px 30px rgba(246, 165, 13,0.4)",
                      }
                    : {
                        background: "transparent",
                        color: "white",
                        border: "1px solid #2a2a2a",
                      }),
                }}
              >
                {plan.popular && (
                  <div className="absolute inset-0 bg-white/20 translate-y-full group-hover/btn:translate-y-0 transition-transform duration-300" />
                )}
                {!plan.popular && (
                  <div className="absolute inset-0 bg-[#f6a50d]/10 opacity-0 group-hover/btn:opacity-100 transition-opacity duration-300" />
                )}
                <span className="relative z-10">{plan.cta}</span>
              </Link>
            </motion.div>
          ))}
        </div>

        <div
          className="text-center max-w-2xl mx-auto text-[#6b7280]"
          style={{ fontSize: "var(--body-small)", fontFamily: "var(--font-body)" }}
        >
          Prices shown in USD. Localized BDT pricing is available in Bangladesh.{" "}
          <Link href="/pricing" className="text-[#f6a50d] hover:underline font-semibold">
            See the full plan comparison →
          </Link>
        </div>
      </div>
    </section>
  );
}
