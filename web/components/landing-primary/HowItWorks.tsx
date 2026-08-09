"use client";

import { motion, useInView } from "framer-motion";
import { useEffect, useRef, useState } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";
import { MicAnim, FileAnim, CpuAnim, EyeAnim } from "./animations/StepIcons";

// Register ScrollTrigger helper for GSAP if in browser context
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

const steps = [
  {
    icon: MicAnim,
    number: "01",
    title: "Listen",
    description:
      "MeetingFlow continuously captures meeting audio using local voice activity detection, minimizing latency while prioritizing your privacy.",
    detail: "Local VAD processing • Noise reduction • Multi-language support",
    color: "#f6a50d",
  },
  {
    icon: FileAnim,
    number: "02",
    title: "Transcribe",
    description:
      "Powered by Whisper AI, speech is converted to text in real time. Cloud transcription adds precision for complex terminology.",
    detail: "OpenAI Whisper • 10+ languages • Real-time streaming",
    color: "#f8b93e",
  },
  {
    icon: CpuAnim,
    number: "03",
    title: "Generate",
    description:
      "Low-latency AI models craft contextual responses tailored to your resume, target role, and the conversation history, streamed as they arrive.",
    detail: "DeepSeek Flash • Gemini fallback • Conversation memory",
    color: "#f6a50d",
  },
  {
    icon: EyeAnim,
    number: "04",
    title: "Display",
    description:
      "Overlay suggestions appear instantly — discreet, on-screen prompts you can read during the conversation without breaking eye contact.",
    detail: "Floating overlay • One-click copy • Regenerate on demand",
    color: "#f6a50d",
  },
];

function StepCard({ step, index }: { step: typeof steps[0]; index: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const cardRef = useRef<HTMLDivElement>(null);
  const inView = useInView(ref, { once: true, margin: "-80px" });
  const reducedMotion = useReducedMotion();
  const Icon = step.icon;

  const [coords, setCoords] = useState({ x: 0, y: 0 });
  const [isHovered, setIsHovered] = useState(false);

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

  const handleMouseMove = (e: React.MouseEvent<HTMLDivElement>) => {
    const rect = e.currentTarget.getBoundingClientRect();
    setCoords({
      x: e.clientX - rect.left,
      y: e.clientY - rect.top,
    });
  };

  return (
    <motion.div
      ref={ref}
      initial={{ opacity: 0, y: 50 }}
      animate={inView ? { opacity: 1, y: 0 } : {}}
      transition={{ duration: 0.6, delay: index * 0.15, ease: "easeOut" }}
      className="relative group h-full"
    >
      {/* Connector line (not on last) */}
      {index < steps.length - 1 && (
        <div className="hidden lg:block absolute top-12 left-[calc(100%_-_10px)] w-[calc(100%_+_20px)] h-px z-0 pointer-events-none">
          <div
            className="h-px w-full"
            style={{
              background: `linear-gradient(to right, ${step.color}60, rgba(246, 165, 13,0.02))`,
            }}
          />
        </div>
      )}

      <div
        ref={cardRef}
        onMouseMove={handleMouseMove}
        onMouseEnter={() => setIsHovered(true)}
        onMouseLeave={() => setIsHovered(false)}
        className="relative p-[1.5px] rounded-[24px] overflow-hidden transition-all duration-500 h-full cursor-default"
        style={{
          background: isHovered
            ? `radial-gradient(250px circle at ${coords.x}px ${coords.y}px, ${step.color}80, rgba(31, 31, 31, 0.4))`
            : "rgba(31, 31, 31, 0.4)",
          boxShadow: isHovered 
            ? `0 20px 50px -12px ${step.color}15, 0 10px 30px rgba(0,0,0,0.7)`
            : "0 10px 40px rgba(0,0,0,0.5)",
        }}
      >
        <div
          className="relative z-10 bg-gradient-to-b from-[#0f0f11] to-[#070708] rounded-[22px] p-6 h-full flex flex-col justify-between overflow-hidden"
        >
          {/* Spotlight hover overlay */}
          {isHovered && (
            <div
              className="absolute inset-0 pointer-events-none transition-opacity duration-500"
              style={{
                background: `radial-gradient(350px circle at ${coords.x}px ${coords.y}px, ${step.color}08, transparent)`
              }}
            />
          )}

          {/* Giant Watermark Step Number */}
          <span
            className="absolute top-2 right-4 text-[4.75rem] font-extrabold select-none pointer-events-none transition-all duration-700 leading-none text-transparent"
            style={{
              WebkitTextStroke: isHovered ? `1px ${step.color}50` : "1px rgba(255,255,255,0.12)",
              color: isHovered ? `${step.color}15` : "rgba(255,255,255,0.02)",
              textShadow: isHovered ? `0 0 25px ${step.color}15` : "none",
            }}
          >
            {step.number}
          </span>

          <div className="relative z-20">
            {/* Icon box container */}
            <div className="flex items-center justify-between mb-5">
              <div
                className="w-12 h-12 rounded-xl flex items-center justify-center relative overflow-hidden border transition-all duration-500 shadow-md"
                style={{
                  background: isHovered ? `linear-gradient(135deg, ${step.color}20, ${step.color}03)` : "rgba(255, 255, 255, 0.02)",
                  borderColor: isHovered ? `${step.color}40` : "rgba(255, 255, 255, 0.08)",
                  boxShadow: isHovered ? `0 0 20px ${step.color}20, inset 0 1px 1px rgba(255,255,255,0.05)` : "inset 0 1px 1px rgba(255,255,255,0.02)",
                }}
              >
                <Icon color={step.color} />
                <motion.div
                  className="absolute inset-0 bg-white/5 opacity-0 group-hover:opacity-100 transition-opacity pointer-events-none"
                  animate={{ x: ["-100%", "100%"] }}
                  transition={{ duration: 1.5, repeat: Infinity, ease: "linear" }}
                />
              </div>
            </div>

            <h3
              className="text-white mb-2 font-bold tracking-tight transition-all duration-300"
              style={{
                fontSize: "1.25rem",
                textShadow: isHovered ? `0 0 12px ${step.color}20` : "none",
              }}
            >
              {step.title}
            </h3>
            
            <p
              className="text-zinc-400 mb-5 transition-colors duration-300 text-xs leading-relaxed"
            >
              {step.description}
            </p>
          </div>

          {/* Tags list */}
          <div className="flex flex-wrap gap-1.5 mt-auto relative z-20">
            {step.detail.split(" • ").map((tag) => (
              <span
                key={tag}
                className="text-[9px] font-semibold uppercase tracking-wider px-2 py-1 rounded-md transition-all duration-300"
                style={{
                  background: isHovered ? `${step.color}08` : "rgba(255,255,255,0.02)",
                  border: isHovered ? `1px solid ${step.color}20` : "1px solid rgba(255,255,255,0.05)",
                  color: isHovered ? "#ffffff" : "rgba(255,255,255,0.4)",
                }}
              >
                {tag}
              </span>
            ))}
          </div>
        </div>
      </div>
    </motion.div>
  );
}

export function HowItWorks() {
  const titleRef = useRef(null);
  const titleInView = useInView(titleRef, { once: true });

  return (
    <section id="how-it-works" className="scroll-mt-28 bg-[#0a0a0a] px-6 py-16">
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
            Spoken question to confident answer{" "}
            <span style={{
              background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
              WebkitBackgroundClip: "text",
              WebkitTextFillColor: "transparent",
              backgroundClip: "text",
            }}>
              in under 3 seconds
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
