import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import {
  Globe,
  Shield,
  Zap,
  BookOpen,
  RefreshCw,
  BarChart3,
  Layers,
} from "lucide-react";

const features = [
  {
    icon: Zap,
    title: "2–3s Response Time",
    description:
      "AI suggestions arrive before the silence gets awkward. Local audio preprocessing and model streaming minimize latency dramatically.",
    large: true,
    accent: "#fed104",
    accentRgb: "254, 209, 4",
  },
  {
    icon: Globe,
    title: "10+ Languages",
    description:
      "Transcribe and respond across English, Spanish, French, German, Mandarin, Japanese, and more — automatically detected.",
    accent: "#0ea5e9",
    accentRgb: "14, 165, 233",
  },
  {
    icon: Shield,
    title: "Privacy First",
    description:
      "All transcripts and context are encrypted. Row-level security ensures no unauthorized access. Zero third-party data sharing.",
    accent: "#10b981",
    accentRgb: "16, 185, 129",
  },
  {
    icon: BookOpen,
    title: "Personalized Context",
    description:
      "Load your resume, target company, and job description. Every response reflects your professional story — not a generic template.",
    large: true,
    accent: "#8b5cf6",
    accentRgb: "139, 92, 246",
  },
  {
    icon: Layers,
    title: "Conversation Memory",
    description:
      "Full session history with smart compression. Last 3 turns stay verbatim; older turns are summarized to preserve context without token bloat.",
    accent: "#6366f1",
    accentRgb: "99, 102, 241",
  },
  {
    icon: RefreshCw,
    title: "Model Fallback",
    description:
      "If the primary AI engine stalls, MeetingFlow automatically falls back to faster, lighter models — keeping responses flowing.",
    accent: "#f43f5e",
    accentRgb: "244, 63, 94",
  },
  {
    icon: BarChart3,
    title: "Credit Dashboard",
    description:
      "Track usage in real time. Know exactly how many credits each action costs and manage your plan with full transparency.",
    accent: "#fac842",
    accentRgb: "250, 200, 66",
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
  const Icon = feature.icon;

  const handleMouseMove = (e: React.MouseEvent<HTMLDivElement>) => {
    const card = cardRef.current;
    if (!card) return;
    const rect = card.getBoundingClientRect();
    const x = e.clientX - rect.left;
    const y = e.clientY - rect.top;
    card.style.setProperty("--mouse-x", `${x}px`);
    card.style.setProperty("--mouse-y", `${y}px`);
  };

  return (
    <motion.div
      ref={ref}
      initial={{ opacity: 0, y: 40 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.55, delay: (index % 4) * 0.1, ease: "easeOut" }}
      className={`group relative ${
        feature.large
          ? "md:col-span-2 lg:col-span-2"
          : (feature.title === "Usage Dashboard" || feature.title === "Credit Dashboard")
          ? "md:col-span-2 lg:col-span-1"
          : "md:col-span-1 lg:col-span-1"
      }`}
    >
      <div
        ref={cardRef}
        onMouseMove={handleMouseMove}
        className="h-full relative bg-gradient-to-b from-[#131418] to-[#0a0b0d] border border-white/[0.05] rounded-[2rem] p-7 transition-all duration-500 hover:-translate-y-1.5 overflow-hidden will-change-transform"
        style={{
          boxShadow: "0 10px 40px -10px rgba(0, 0, 0, 0.7)",
        }}
        onMouseEnter={(e) => {
          e.currentTarget.style.borderColor = `rgba(${feature.accentRgb}, 0.25)`;
          e.currentTarget.style.boxShadow = `0 10px 40px -10px rgba(0, 0, 0, 0.7), 0 0 30px rgba(${feature.accentRgb}, 0.04)`;
        }}
        onMouseLeave={(e) => {
          e.currentTarget.style.borderColor = "rgba(255, 255, 255, 0.05)";
          e.currentTarget.style.boxShadow = "0 10px 40px -10px rgba(0, 0, 0, 0.7)";
        }}
      >
        {/* Spotlight radial glow */}
        <div
          className="absolute inset-0 opacity-0 group-hover:opacity-100 transition-opacity duration-500 pointer-events-none"
          style={{
            background: `radial-gradient(280px circle at var(--mouse-x, 0px) var(--mouse-y, 0px), rgba(${feature.accentRgb}, 0.08), transparent 70%)`,
          }}
        />

        <div
          className="w-11 h-11 rounded-2xl flex items-center justify-center mb-5 border transition-all duration-500 group-hover:scale-110"
          style={{
            background: `rgba(${feature.accentRgb}, 0.1)`,
            borderColor: `rgba(${feature.accentRgb}, 0.25)`,
            boxShadow: `0 0 15px rgba(${feature.accentRgb}, 0.05)`,
          }}
        >
          <Icon size={20} style={{ color: feature.accent }} />
        </div>
        
        <h3
          className="text-white mb-3 tracking-wide"
          style={{
            fontFamily: "var(--font-display)",
            fontWeight: 700,
            fontSize: "1.2rem",
          }}
        >
          {feature.title}
        </h3>
        
        <p
          className="text-[#9ca3af] group-hover:text-[#d1d5db] leading-relaxed transition-colors duration-300"
          style={{ fontFamily: "var(--font-body)", fontSize: "0.95rem" }}
        >
          {feature.description}
        </p>

        {/* Corner accent */}
        <div
          className="absolute bottom-0 right-0 w-24 h-24 opacity-0 group-hover:opacity-100 transition-opacity duration-700 pointer-events-none"
          style={{
            background: `radial-gradient(circle at bottom right, rgba(${feature.accentRgb}, 0.15), transparent 70%)`,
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
      className="py-28 px-6"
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
          <span
            className="text-[#fed104] text-sm uppercase tracking-[0.2em] block mb-4"
            style={{ fontFamily: "var(--font-body)", fontWeight: 600 }}
          >
            Features
          </span>
          <h2
            className="text-white"
            style={{
              fontFamily: "var(--font-display)",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Everything you need to{" "}
            <br />
            <span
              style={{
                background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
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
            style={{ fontFamily: "var(--font-body)", fontSize: "1rem", lineHeight: 1.7 }}
          >
            Built for professionals who can't afford to hesitate. Every feature is 
            designed to keep you sharp, confident, and in control.
          </p>
        </motion.div>

        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
          {features.map((feature, i) => (
            <FeatureCard key={feature.title} feature={feature} index={i} />
          ))}
        </div>
      </div>
    </section>
  );
}