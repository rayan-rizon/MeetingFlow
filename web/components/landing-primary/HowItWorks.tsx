import { motion, useInView } from "framer-motion";
import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { Mic, FileText, Cpu, Eye } from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

// Register ScrollTrigger
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

const steps = [
  {
    icon: Mic,
    number: "01",
    title: "Listen",
    description:
      "MeetingFlow continuously captures meeting audio using local voice activity detection, minimizing latency while prioritizing your privacy.",
    color: "#f6a50d",
  },
  {
    icon: FileText,
    number: "02",
    title: "Transcribe",
    description:
      "Powered by Whisper AI, speech is converted to text in real time. Cloud transcription adds precision for complex terminology.",
    color: "#fbbf24",
  },
  {
    icon: Cpu,
    number: "03",
    title: "Generate",
    description:
      "Gemini models craft contextual responses tailored to your resume, target role, and the conversation history — arriving in 2–3 seconds.",
    color: "#d97706",
  },
  {
    icon: Eye,
    number: "04",
    title: "Display",
    description:
      "Overlay suggestions appear instantly — discreet, on-screen prompts you can read during the conversation without breaking eye contact.",
    color: "#f6a50d",
  },
];

function StepCard({ step, index }: { step: typeof steps[0]; index: number }) {
  const ref = useRef(null);
  const cardRef = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, { once: true, margin: "-80px" });
  const reducedMotion = useReducedMotion();
  const Icon = step.icon;

  // GSAP entrance animation with scale
  useEffect(() => {
    if (!cardRef.current || reducedMotion) return;

    gsap.fromTo(
      cardRef.current,
      { opacity: 0, y: 50, scale: 0.95 },
      {
        opacity: 1,
        y: 0,
        scale: 1,
        duration: 0.6,
        delay: index * 0.15,
        ease: "power3.out",
        scrollTrigger: {
          trigger: cardRef.current,
          start: "top 85%",
          toggleActions: "play none none none",
        },
      }
    );
  }, [index, reducedMotion]);

  return (
    <motion.div
      ref={ref}
      initial={{ opacity: 0, y: 50 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.6, delay: index * 0.15, ease: "easeOut" }}
      className="pt-20 pb-12 px-6 relative overflow-hidden"
    >
      {/* Connector line (not on last) */}
      {index < steps.length - 1 && (
        <div className="hidden lg:block absolute top-10 left-[calc(100%_+_0px)] w-full h-px z-0">
          <motion.div
            initial={{ scaleX: 0 }}
            animate={inView ? { scaleX: 1 } : {}}
            transition={{ duration: 0.8, delay: index * 0.15 + 0.3, ease: "easeOut" }}
            className="h-px w-full origin-left"
            style={{
              background: "linear-gradient(to right, rgba(245,158,11,0.4), rgba(245,158,11,0.05))",
            }}
          />
        </div>
      )}

      <div
        ref={cardRef}
        className="relative z-10 bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-3xl p-6 hover:border-[#f6a50d]/40 transition-all duration-500 cursor-default will-change-transform hover:-translate-y-2"
        style={{
          boxShadow: "0 10px 40px rgba(0,0,0,0.5)",
        }}
        onMouseEnter={(e) => {
          (e.currentTarget as HTMLElement).style.boxShadow =
            "0 20px 60px rgba(245,158,11,0.12)";
        }}
        onMouseLeave={(e) => {
          (e.currentTarget as HTMLElement).style.boxShadow = "0 10px 40px rgba(0,0,0,0.5)";
        }}
      >
        {/* Step number */}
        <div className="flex items-center justify-between mb-6">
          <div
            className="w-14 h-14 rounded-2xl flex items-center justify-center shadow-inner"
            style={{ background: `linear-gradient(135deg, ${step.color}25, ${step.color}05)`, border: `1px solid ${step.color}30` }}
          >
            <Icon size={26} style={{ color: step.color }} />
          </div>
          <span
            className="text-[#1a1a1a] transition-colors duration-500 group-hover:text-[#2a2a2a]"
            style={{
              fontWeight: 800,
              fontSize: "3rem",
              lineHeight: 1,
            }}
          >
            {step.number}
          </span>
        </div>

        <h3
          className="text-white mb-2"
          style={{
            fontWeight: 700,
            fontSize: 'var(--headline-small)',
            letterSpacing: '-0.01em',
          }}
        >
          {step.title}
        </h3>
        <p
          className="text-[#8a8f98]"
          style={{ fontSize: 'var(--body-medium)', lineHeight: 1.6, letterSpacing: '0.01em' }}
        >
          {step.description}
        </p>
      </div>
    </motion.div>
  );
}

export function HowItWorks() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section id="how-it-works" className="pt-20 pb-12 px-6 bg-[#0a0a0a]">
      <div className="max-w-7xl mx-auto">
        <motion.div
          ref={titleRef}
          initial={{ opacity: 0, y: 30 }}
          animate={titleInView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.6 }}
          className="text-center mb-16"
        >
          <div className="mb-4 flex justify-center">
            <SectionBadge>How It Works</SectionBadge>
          </div>
          <h2
            className="text-white"
            style={{
              fontWeight: 800,
              fontSize: 'clamp(1.75rem, 4vw, 2.75rem)',
              lineHeight: 1.1,
              letterSpacing: '-0.02em',
            }}
          >
            Four steps to{" "}
            <span style={{
              background: "linear-gradient(135deg, #f6a50d, #fbbf24)",
              WebkitBackgroundClip: "text",
              WebkitTextFillColor: "transparent",
              backgroundClip: "text",
            }}>
              perfect responses
            </span>
          </h2>
          <p
            className="text-[#6b7280] mt-4 max-w-xl mx-auto"
            style={{ fontSize: 'var(--body-large)', lineHeight: 1.6, letterSpacing: '0.01em' }}
          >
            Our pipeline processes audio locally first, then intelligently routes to AI models — 
            delivering suggestions before the conversation moves on.
          </p>
        </motion.div>

        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-5">
          {steps.map((step, i) => (
            <StepCard key={step.number} step={step} index={i} />
          ))}
        </div>
      </div>
    </section>
  );
}