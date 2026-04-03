import { motion, useInView } from "framer-motion";
import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import {
  Globe,
  Shield,
  Zap,
  BookOpen,
  RefreshCw,
  BarChart3,
  Layers,
  Clock,
} from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

const BRAND = "#f6a50d";

// Register ScrollTrigger
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

const features = [
  {
    icon: Zap,
    title: "2–3s Response Time",
    description:
      "AI suggestions arrive before the silence gets awkward. Local audio preprocessing and model streaming minimize latency dramatically.",
    large: true,
  },
  {
    icon: Globe,
    title: "10+ Languages",
    description:
      "Transcribe and respond across English, Spanish, French, German, Mandarin, Japanese, and more — automatically detected.",
  },
  {
    icon: Shield,
    title: "Privacy First",
    description:
      "All transcripts and context are encrypted. Row-level security ensures no unauthorized access. Zero third-party data sharing.",
  },
  {
    icon: BookOpen,
    title: "Personalized Context",
    description:
      "Load your resume, target company, and job description. Every response reflects your professional story — not a generic template.",
    large: true,
  },
  {
    icon: Layers,
    title: "Conversation Memory",
    description:
      "Full session history with smart compression. Last 3 turns stay verbatim; older turns are summarized to preserve context without token bloat.",
  },
  {
    icon: RefreshCw,
    title: "Model Fallback",
    description:
      "If the primary AI engine stalls, MeetingFlow automatically falls back to faster, lighter models — keeping responses flowing.",
  },
  {
    icon: Clock,
    title: "Session Archives",
    description:
      "Every session is saved for replay and performance analysis. Learn from your best interactions and sharpen future responses.",
  },
  {
    icon: BarChart3,
    title: "Usage Dashboard",
    description:
      "Track activity in real time and manage your plan with full transparency.",
  },
];

function FeatureCard({
  feature,
  index,
}: {
  feature: (typeof features)[0];
  index: number;
}) {
  const ref = useRef(null);
  const cardRef = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, { once: true, margin: "-60px" });
  const reducedMotion = useReducedMotion();
  const Icon = feature.icon;

  // GSAP floating animation
  useEffect(() => {
    if (!cardRef.current || reducedMotion) return;

    // Subtle floating animation
    const floatTween = gsap.to(cardRef.current, {
      y: -6,
      duration: 2 + (index % 3) * 0.3,
      ease: "sine.inOut",
      yoyo: true,
      repeat: -1,
      delay: index * 0.15,
    });

    return () => {
      floatTween.kill();
    };
  }, [index, reducedMotion]);

  return (
    <motion.div
      ref={ref}
      initial={{ opacity: 0, y: 40 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.55, delay: (index % 4) * 0.1, ease: "easeOut" }}
      className={`group relative ${
        feature.large ? "md:col-span-2" : ""
      }`}
    >
      <div
        ref={cardRef}
        className="h-full bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-3xl p-8 hover:border-[#f6a50d]/40 transition-all duration-500 overflow-hidden will-change-transform"
      >
      {/* Hover glow */}
      <div
        className="absolute inset-0 opacity-0 group-hover:opacity-100 transition-opacity duration-700 pointer-events-none"
        style={{
          background:
            "radial-gradient(circle at 50% 0%, rgba(245,158,11,0.08), transparent 70%)",
        }}
      />

      <div
        className="w-12 h-12 rounded-2xl flex items-center justify-center mb-6 border border-[#f6a50d]/20 shadow-[0_0_15px_rgba(245,158,11,0.1)] group-hover:scale-110 transition-transform duration-500"
        style={{ background: "linear-gradient(135deg, rgba(245,158,11,0.15), rgba(217,119,6,0.05))" }}
      >
        <Icon size={22} className="text-[#f6a50d]" />
      </div>

      <h3
        className="text-white mb-3 tracking-wide"
        style={{
          fontFamily: "'Syne', sans-serif",
          fontWeight: 700,
          fontSize: "1.15rem",
        }}
      >
        {feature.title}
      </h3>
      <p
        className="text-[#8a8f98] leading-relaxed"
        style={{ fontFamily: "'Inter', sans-serif", fontSize: "0.95rem" }}
      >
        {feature.description}
      </p>

      {/* Corner accent */}
      <div
        className="absolute bottom-0 right-0 w-24 h-24 opacity-0 group-hover:opacity-100 transition-opacity duration-700 pointer-events-none"
        style={{
          background:
            "radial-gradient(circle at bottom right, rgba(245,158,11,0.2), transparent 70%)",
        }}
      />
      </div>
    </motion.div>
  );
}

export function Features() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section
      id="features"
      className="pt-20 pb-12 px-6"
      style={{ background: "linear-gradient(to bottom, #0d0d0d, #0a0a0a)" }}
    >
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-16"
        >
          <div className="mb-4 flex justify-center">
            <SectionBadge>Features</SectionBadge>
          </div>
          <h2
            className="text-white"
            style={{
              fontFamily: "'Syne', sans-serif",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Everything you need to{" "}
            <br />
            <span
              style={{
                background: "linear-gradient(135deg, #f6a50d, #fbbf24)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              perform at your best
            </span>
          </h2>
          <p
            className="text-[#6b7280] mt-4 max-w-xl mx-auto"
            style={{ fontFamily: "'Inter', sans-serif", fontSize: "1rem", lineHeight: 1.7 }}
          >
            Built for professionals who can't afford to hesitate. Every feature is 
            designed to keep you sharp, confident, and in control.
          </p>
        </motion.div>

        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
          {features.map((feature, i) => (
            <FeatureCard key={feature.title} feature={feature} index={i} />
          ))}
        </div>
      </div>
    </section>
  );
}