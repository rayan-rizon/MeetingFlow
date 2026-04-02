import { motion, useInView } from "motion/react";
import { useRef, useState } from "react";
import { Check, Zap } from "lucide-react";

const plans = [
  {
    name: "Starter",
    price: { monthly: 9.99, annual: 7.99 },
    credits: 600,
    description: "Perfect for occasional interviews and job seekers.",
    color: "#6b7280",
    features: [
      "600 credits / month",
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
    name: "Professional",
    price: { monthly: 14.99, annual: 11.99 },
    credits: 2500,
    description: "The choice for active professionals and sales teams.",
    color: "#f5a40d",
    features: [
      "2,500 credits / month",
      "Gemini Pro + Flash",
      "10+ languages",
      "3s regeneration cooldown",
      "30-day session archive",
      "Screen capture (3 credits)",
      "Priority support",
      "Performance analytics",
    ],
    cta: "Get Professional",
    popular: true,
  },
  {
    name: "Premium",
    price: { monthly: 19.99, annual: 15.99 },
    credits: 7000,
    description: "Maximum power for executives and consulting teams.",
    color: "#f5a40d",
    features: [
      "7,000 credits / month",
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

const creditCosts = [
  { action: "AI Response (Flash)", cost: "1–2 credits" },
  { action: "AI Response (Pro)", cost: "3–5 credits" },
  { action: "Screen Capture", cost: "3 credits" },
  { action: "Cloud Transcription", cost: "1 credit / min" },
];

export function Pricing() {
  const [annual, setAnnual] = useState(false);
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section id="pricing" className="py-28 px-6 bg-[#0d0d0d]">
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-14"
        >
          <span
            className="text-[#f5a40d] text-sm uppercase tracking-[0.2em] block mb-4"
            style={{ fontFamily: "'Inter', sans-serif", fontWeight: 600 }}
          >
            Pricing
          </span>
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
                background: "linear-gradient(135deg, #f5a40d, #fac842)",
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
            Credit-based system with no hidden fees. Every plan includes a 7-day free trial. 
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
                annual ? "bg-[#f5a40d]" : "bg-[#2a2a2a]"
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
              <span className="text-[#f5a40d] text-xs ml-1">Save 20%</span>
            </span>
          </div>
        </motion.div>

        {/* Plans */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-6 mb-16 items-center">
          {plans.map((plan, i) => (
            <motion.div
              key={plan.name}
              initial={{ opacity: 0, y: 40 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true }}
              transition={{ duration: 0.55, delay: i * 0.12 }}
              className={`relative rounded-3xl p-8 flex flex-col border transition-all duration-300 group hover:-translate-y-2 ${
                plan.popular
                  ? "border-[#f5a40d]/50 bg-gradient-to-b from-[#111] to-[#0a0a0a] scale-105 z-10"
                  : "border-[#1a1a1a] bg-[#0f0f0f] hover:border-[#f5a40d]/30 z-0"
              }`}
              style={
                plan.popular
                  ? { boxShadow: "0 20px 80px rgba(245,164,13,0.15)" }
                  : { boxShadow: "0 10px 40px rgba(0,0,0,0.5)" }
              }
            >
              {plan.popular && (
                <div className="absolute -top-4 left-1/2 -translate-x-1/2 shadow-xl shadow-[#f5a40d]/20 rounded-full">
                  <div
                    className="flex items-center gap-1.5 px-5 py-2 rounded-full text-black text-xs"
                    style={{
                      background: "linear-gradient(135deg, #f5a40d, #f5a40d)",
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
                      fontSize: "2.8rem",
                      color: plan.popular ? "#f5a40d" : "white",
                      lineHeight: 1,
                    }}
                  >
                    ${annual ? plan.price.annual : plan.price.monthly}
                  </span>
                  <span
                    className="text-[#4b5563] text-sm"
                    style={{ fontFamily: "'Inter', sans-serif" }}
                  >
                    /mo
                  </span>
                </div>
                <div className="mt-2 flex items-center gap-1.5">
                  <span
                    className="text-xs px-2 py-0.5 rounded-full border"
                    style={{
                      borderColor: plan.popular ? "rgba(245,164,13,0.3)" : "#252525",
                      color: plan.popular ? "#f5a40d" : "#4b5563",
                      fontFamily: "'Inter', sans-serif",
                    }}
                  >
                    ⚡ {plan.credits.toLocaleString()} credits/mo
                  </span>
                </div>
              </div>

              <ul className="space-y-3 flex-1 mb-7">
                {plan.features.map((feat) => (
                  <li key={feat} className="flex items-center gap-3">
                    <Check
                      size={14}
                      style={{ color: plan.popular ? "#f5a40d" : "#4b5563", flexShrink: 0 }}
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

              <button
                className="w-full py-4 rounded-xl text-sm transition-all duration-300 relative overflow-hidden group/btn"
                style={{
                  fontFamily: "'Inter', sans-serif",
                  fontWeight: 600,
                  ...(plan.popular
                    ? {
                        background: "linear-gradient(135deg, #f5a40d, #f5a40d)",
                        color: "black",
                        boxShadow: "0 8px 30px rgba(245,164,13,0.4)",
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
                  <div className="absolute inset-0 bg-[#f5a40d]/10 opacity-0 group-hover/btn:opacity-100 transition-opacity duration-300" />
                )}
                <span className="relative z-10">{plan.cta}</span>
              </button>
            </motion.div>
          ))}
        </div>

        {/* Credit costs table */}
        <motion.div
          initial={{ opacity: 0, y: 30 }}
          whileInView={{ opacity: 1, y: 0 }}
          viewport={{ once: true }}
          transition={{ duration: 0.6 }}
          className="bg-[#0f0f0f] border border-[#1a1a1a] rounded-2xl p-8 max-w-2xl mx-auto"
        >
          <h4
            className="text-white mb-6 text-center"
            style={{ fontFamily: "'Syne', sans-serif", fontWeight: 700, fontSize: "1.1rem" }}
          >
            Credit Usage Reference
          </h4>
          <div className="space-y-3">
            {creditCosts.map((item) => (
              <div
                key={item.action}
                className="flex items-center justify-between py-3 border-b border-[#1a1a1a] last:border-0"
              >
                <span
                  className="text-[#9ca3af] text-sm"
                  style={{ fontFamily: "'Inter', sans-serif" }}
                >
                  {item.action}
                </span>
                <span
                  className="text-[#f5a40d] text-sm"
                  style={{ fontFamily: "'Inter', sans-serif", fontWeight: 600 }}
                >
                  {item.cost}
                </span>
              </div>
            ))}
          </div>
        </motion.div>
      </div>
    </section>
  );
}
