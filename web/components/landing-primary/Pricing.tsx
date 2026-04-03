import Link from "next/link";
import { motion, useInView } from "framer-motion";
import { useEffect, useRef, useState } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { Check, Zap } from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

// Register ScrollTrigger
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

const plans = [
  {
    id: "starter",
    name: "Starter",
    price: { monthly: 9.99, annual: 7.99 },
    description: "Perfect for occasional interviews and job seekers.",
    color: "#6b7280",
    features: [
      "Gemini Flash model",
      "10 languages",
      "5s regeneration cooldown",
      "Basic session archive (7 days)",
      "Standard transcription",
      "Email support",
    ],
    cta: "Start Free Trial",
    popular: false,
  },
  {
    id: "professional",
    name: "Professional",
    price: { monthly: 14.99, annual: 11.99 },
    description: "The choice for active professionals and sales teams.",
    color: "#f6a50d",
    features: [
      "Gemini Pro + Flash",
      "10+ languages",
      "3s regeneration cooldown",
      "30-day session archive",
      "Screen capture support",
      "Priority support",
      "Performance analytics",
    ],
    cta: "Get Professional",
    popular: true,
  },
  {
    id: "premium",
    name: "Premium",
    price: { monthly: 19.99, annual: 15.99 },
    description: "Maximum power for executives and consulting teams.",
    color: "#d97706",
    features: [
      "Gemini Pro 1.5 + Pro",
      "10+ languages",
      "2s regeneration cooldown",
      "Unlimited session archive",
      "Unlimited screen captures",
      "Dedicated support",
      "Team sharing (up to 5)",
      "Custom AI persona",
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
    <section id="pricing" className="pt-20 pb-12 px-6 bg-[#0d0d0d]">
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
              fontFamily: "'Syne', sans-serif",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Invest in your{" "}
            <span
              style={{
                background: "linear-gradient(135deg, #f6a50d, #fbbf24)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              performance
            </span>
          </h2>
          <p
            className="text-[#6b7280] mt-4 max-w-xl mx-auto"
            style={{ fontFamily: "'Inter', sans-serif", fontSize: "1rem", lineHeight: 1.7 }}
          >
            Straightforward pricing with no hidden fees. Every plan includes a 7-day free trial.
            Cancel anytime.
          </p>

          {/* Toggle */}
          <div className="flex items-center justify-center gap-3 mt-8">
            <span
              className={`text-sm transition-colors ${!annual ? "text-white" : "text-[#4b5563]"}`}
              style={{ fontFamily: "'Inter', sans-serif" }}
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
              style={{ fontFamily: "'Inter', sans-serif" }}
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
                boxShadow: plan.popular ? "0 20px 60px rgba(246,165,13,0.15)" : "0 10px 40px rgba(0,0,0,0.5)",
                transformStyle: "preserve-3d",
              }}
              whileHover={{ 
                boxShadow: plan.popular 
                  ? "0 30px 80px rgba(246,165,13,0.25)" 
                  : "0 20px 50px rgba(0,0,0,0.6)",
              }}
            >
              {plan.popular && (
                <div className="absolute -top-4 left-1/2 -translate-x-1/2 shadow-xl shadow-[#f6a50d]/20 rounded-full">
                  <div
                    className="flex items-center gap-1.5 px-5 py-2 rounded-full text-[#1a0f00] text-xs"
                    style={{
                      background: "linear-gradient(135deg, #f6a50d, #d97706)",
                      fontFamily: "'Inter', sans-serif",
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
                    fontFamily: "'Syne', sans-serif",
                    fontWeight: 700,
                    fontSize: "1.2rem",
                  }}
                >
                  {plan.name}
                </h3>
                <p
                  className="text-[#6b7280] text-sm mb-5"
                  style={{ fontFamily: "'Inter', sans-serif" }}
                >
                  {plan.description}
                </p>
                <div className="flex items-baseline gap-1">
                  <span
                    style={{
                      fontFamily: "'Syne', sans-serif",
                      fontWeight: 800,
                      fontSize: "3rem",
                      letterSpacing: "-0.02em",
                      lineHeight: 1,
                      ...(plan.popular
                        ? {
                            background: "linear-gradient(135deg, #f6a50d, #fbbf24)",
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
                    style={{ fontFamily: "'Inter', sans-serif" }}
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
                      style={{ fontFamily: "'Inter', sans-serif" }}
                    >
                      {feat}
                    </span>
                  </li>
                ))}
              </ul>

              <Link
                href={`/sign-in?next=/app/billing&plan=${plan.id}`}
                className="relative inline-flex w-full items-center justify-center py-4 rounded-xl text-sm transition-all duration-300 overflow-hidden group/btn"
                style={{
                  fontFamily: "'Inter', sans-serif",
                  fontWeight: 600,
                  ...(plan.popular
                    ? {
                        background: "linear-gradient(135deg, #f6a50d, #d97706)",
                        color: "black",
                        boxShadow: "0 8px 30px rgba(245,158,11,0.4)",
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
          style={{ fontSize: "var(--body-small)", fontFamily: "'Inter', sans-serif" }}
        >
          Flexible access tiers with no usage tables. Choose the plan that matches how often you use MeetingFlow.
        </div>
      </div>
    </section>
  );
}
