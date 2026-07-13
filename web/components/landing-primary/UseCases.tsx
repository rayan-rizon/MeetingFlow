import Link from "next/link";
import { AnimatePresence, motion, useInView } from "framer-motion";
import { useRef, useState } from "react";
import { SectionBadge } from "./SectionBadge";

const cases = [
  {
    id: "interview",
    label: "Job Interviews",
    emoji: "🎯",
    headline: "Ace every interview question",
    description:
      "MeetingFlow listens to the interviewer's questions and surfaces tailored responses based on your resume, target role, and the company's focus areas. Never scramble for examples — the perfect STAR story is one glance away.",
    points: [
      "Auto-detect behavioral vs. technical questions",
      "Pull relevant experience from your resume",
      "Suggest follow-up questions to ask",
      "Archive session for self-review",
    ],
    image: "https://images.unsplash.com/photo-1758520144437-f068ecaf0d83?w=800&h=600&fit=crop",
  },
  {
    id: "pitch",
    label: "Investor Pitches",
    emoji: "🚀",
    headline: "Respond to tough investor questions",
    description:
      "When a VC asks about your burn rate, TAM, or defensibility, MeetingFlow generates crisp, data-backed responses in real time. Stay composed under pressure and turn every question into a confidence moment.",
    points: [
      "Pre-load pitch deck and financial context",
      "Surface market size and competitive data",
      "Flag follow-up objections to address",
      "Multi-participant transcription",
    ],
    image: "https://images.unsplash.com/photo-1765438864799-6e620d420a6d?w=800&h=600&fit=crop",
  },
  {
    id: "sales",
    label: "Sales Calls",
    emoji: "💼",
    headline: "Close deals with perfect timing",
    description:
      "Detect buying signals, surface relevant case studies, and handle objections smoothly. MeetingFlow equips your sales team with real-time context so every call feels personalized and prepared.",
    points: [
      "Objection handling suggestions",
      "Competitor comparison prompts",
      "Customer pain point tracking",
      "Post-call summary and next steps",
    ],
    image: "https://images.unsplash.com/photo-1723905103559-f2af9240200a?w=800&h=600&fit=crop",
  },
  {
    id: "board",
    label: "Board Presentations",
    emoji: "🏛️",
    headline: "Command the room with authority",
    description:
      "When board members probe your strategy, MeetingFlow gives you precise, measured responses. Pre-load your quarterly data, OKRs, and strategic roadmap for context-perfect answers every time.",
    points: [
      "Load financial reports and KPIs",
      "Strategic narrative consistency",
      "Handle unexpected deep-dives",
      "Formal tone and terminology",
    ],
    image: "https://images.unsplash.com/photo-1771147372634-976f022c0033?w=800&h=600&fit=crop",
  },
];

export function UseCases() {
  const [active, setActive] = useState("interview");
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  const current = cases.find((c) => c.id === active)!;

  return (
    <section
      id="use-cases"
      className="scroll-mt-28 bg-[#0a0a0a] px-6 py-16"
    >
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-14"
        >
          <div className="mb-4 flex justify-center">
            <SectionBadge>Use Cases</SectionBadge>
          </div>
          <h2
            className="text-white"
            style={{
              fontFamily: "var(--font-display)",
              fontWeight: 800,
              fontSize: "clamp(2rem, 4vw, 3rem)",
            }}
          >
            Built for every{" "}
            <span
              style={{
                background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              high-stakes moment
            </span>
          </h2>
        </motion.div>

        {/* Tabs */}
        <div className="flex flex-wrap justify-center gap-2 mb-12 relative">
          {cases.map((c) => (
            <button
              key={c.id}
              onClick={() => setActive(c.id)}
              className={`relative flex items-center gap-2 px-5 py-2.5 rounded-xl text-sm transition-all duration-300 ${
                active === c.id
                  ? "text-[#f6a50d]"
                  : "text-[#6b7280] hover:text-[#9ca3af]"
              }`}
              style={{ fontFamily: "var(--font-body)", fontWeight: 500 }}
            >
              {active === c.id && (
                <motion.div
                  layoutId="activeTab"
                  className="absolute inset-0 bg-[#f6a50d]/15 border border-[#f6a50d]/40 rounded-xl"
                  transition={{ type: "spring", bounce: 0.2, duration: 0.6 }}
                />
              )}
              <span className="relative z-10">{c.emoji}</span>
              <span className="relative z-10">{c.label}</span>
            </button>
          ))}
        </div>

        {/* Content */}
        <AnimatePresence mode="wait">
          <motion.div
            key={active}
            initial={{ opacity: 0, y: 20, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: -20, scale: 0.98 }}
            transition={{ duration: 0.4, ease: [0.22, 1, 0.36, 1] }}
            className="grid grid-cols-1 lg:grid-cols-2 gap-8 items-center"
          >
          {/* Text */}
          <div>
            <div className="text-4xl mb-4">{current.emoji}</div>
            <h3
              className="text-white mb-4"
              style={{
                fontFamily: "var(--font-display)",
                fontWeight: 700,
                fontSize: "1.7rem",
              }}
            >
              {current.headline}
            </h3>
            <p
              className="text-[#6b7280] mb-8 leading-relaxed"
              style={{ fontFamily: "var(--font-body)", fontSize: "1rem" }}
            >
              {current.description}
            </p>
            <ul className="space-y-3">
              {current.points.map((point) => (
                <li key={point} className="flex items-center gap-3">
                  <div className="w-5 h-5 rounded-full bg-[#f6a50d]/15 border border-[#f6a50d]/30 flex items-center justify-center flex-shrink-0">
                    <div className="w-1.5 h-1.5 rounded-full bg-[#f6a50d]" />
                  </div>
                  <span
                    className="text-[#9ca3af] text-sm"
                    style={{ fontFamily: "var(--font-body)" }}
                  >
                    {point}
                  </span>
                </li>
              ))}
            </ul>
            <Link
              href="/sign-in"
              className="mt-10 inline-flex items-center gap-2 px-4 py-3 rounded-xl text-[#1a0f00] text-sm relative overflow-hidden group/btn"
              style={{
                width: "fit-content",
                background: "linear-gradient(135deg, #f6a50d, #c47f06)",
                fontFamily: "var(--font-body)",
                fontWeight: 700,
                boxShadow: "0 8px 25px rgba(246, 165, 13,0.25)"
              }}
            >
              <div className="absolute inset-0 bg-white/20 translate-y-full group-hover/btn:translate-y-0 transition-transform duration-300" />
              <span className="relative z-10">Try for free</span>
              <span className="relative z-10 transition-transform group-hover/btn:translate-x-1">→</span>
            </Link>
          </div>

          {/* Image */}
          <div className="relative rounded-2xl overflow-hidden border border-[#2a2a2a] shadow-2xl group" style={{ aspectRatio: "16/10" }}>
            <motion.div 
              className="absolute inset-0 bg-gradient-to-tr from-[#f6a50d]/20 to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-500 z-10 pointer-events-none"
            />
            <motion.img
              initial={{ scale: 1.05 }}
              animate={{ scale: 1 }}
              transition={{ duration: 0.8, ease: "easeOut" }}
              src={current.image}
              alt={current.label}
              className="w-full h-full object-cover transition-transform duration-700 group-hover:scale-105"
            />
            <div
              className="absolute inset-0 z-0"
              style={{
                background:
                  "linear-gradient(135deg, rgba(10,10,10,0.8) 0%, transparent 70%)",
              }}
            />
            {/* Overlay badge */}
            <motion.div 
              initial={{ opacity: 0, x: -20 }}
              animate={{ opacity: 1, x: 0 }}
              transition={{ delay: 0.3, duration: 0.5 }}
              className="absolute bottom-6 left-6 right-6 sm:right-auto sm:max-w-xs bg-[#0a0a0a]/80 backdrop-blur-md border border-[#f6a50d]/30 rounded-xl px-5 py-4 z-20 shadow-[0_10px_40px_rgba(0,0,0,0.5)]"
            >
              <div className="flex items-center gap-2 mb-2">
                <div className="w-2 h-2 rounded-full bg-[#f6a50d] shadow-[0_0_8px_#f6a50d] animate-pulse" />
                <span className="text-[#f6a50d] text-xs uppercase tracking-widest" style={{ fontFamily: "var(--font-body)", fontWeight: 700 }}>
                  AI Response Ready
                </span>
              </div>
              <p className="text-[#e5e7eb] text-sm leading-relaxed" style={{ fontFamily: "var(--font-body)" }}>
                &ldquo;Our ARR grew 3x in 12 months, driven by reducing customer acquisition cost by 40% through...&rdquo;
              </p>
            </motion.div>
          </div>
        </motion.div>
      </AnimatePresence>
      </div>
    </section>
  );
}
