"use client";

import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { AnimatedTranscription } from "./AnimatedTranscription";
import { SectionBadge } from "./SectionBadge";
import { useReducedMotion } from "@/hooks/useReducedMotion";

const backgroundParticles = [
  { left: 8, top: 18, duration: 3.2, delay: 0.1 },
  { left: 21, top: 72, duration: 4.4, delay: 1.2 },
  { left: 34, top: 39, duration: 3.8, delay: 0.7 },
  { left: 47, top: 84, duration: 4.7, delay: 1.8 },
  { left: 61, top: 12, duration: 3.5, delay: 0.4 },
  { left: 73, top: 58, duration: 4.1, delay: 1.5 },
  { left: 86, top: 29, duration: 4.8, delay: 0.9 },
  { left: 94, top: 76, duration: 3.6, delay: 0.2 },
] as const;

export function LiveDemo() {
  const contentRef = useRef(null);
  const inView = useInView(contentRef, { once: true, margin: "-100px" });
  const reducedMotion = useReducedMotion();

  return (
    <section id="live-demo" className="relative py-16 px-6 bg-[#0a0a0a] overflow-hidden">
      {/* Animated background particles */}
      {!reducedMotion && (
        <div className="absolute inset-0 overflow-hidden pointer-events-none">
          {backgroundParticles.map((particle, i) => (
            <motion.div
              key={i}
              className="absolute w-1 h-1 bg-[#f6a50d] rounded-full"
              style={{
                left: `${particle.left}%`,
                top: `${particle.top}%`,
              }}
              animate={{
                opacity: [0.2, 0.8, 0.2],
                scale: [1, 1.5, 1],
              }}
              transition={{
                duration: particle.duration,
                repeat: Infinity,
                delay: particle.delay,
              }}
            />
          ))}
        </div>
      )}

      {/* Parallax gradient */}
      {!reducedMotion && (
        <motion.div
          animate={{ y: [24, -24, 24], scale: [1, 1.06, 1] }}
          transition={{ duration: 12, repeat: Infinity, ease: "easeInOut" }}
          className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[600px] h-[600px] rounded-full opacity-10 blur-[120px] pointer-events-none"
        >
          <div
            style={{
              background: "radial-gradient(circle, #f6a50d 0%, transparent 70%)",
            }}
            className="w-full h-full"
          />
        </motion.div>
      )}

      <div className="max-w-6xl mx-auto relative z-10">
        <motion.div
          ref={contentRef}
          initial={{ opacity: 0, y: 40 }}
          animate={inView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.7 }}
          className="text-center mb-16"
        >
          <motion.div
            initial={{ opacity: 0, scale: 0.9 }}
            animate={inView ? { opacity: 1, scale: 1 } : {}}
            transition={{ delay: 0.2, duration: 0.5 }}
            className="mb-6 flex justify-center"
          >
            <SectionBadge>See It In Action</SectionBadge>
          </motion.div>

          <h2
            className="text-white mb-5"
            style={{
              fontWeight: 800,
              fontSize: 'clamp(2rem, 5vw, 3.5rem)',
              lineHeight: 1.1,
              letterSpacing: '-0.02em',
            }}
          >
            AI that{" "}
            <span
              style={{
                background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              speaks your language
            </span>
          </h2>

          <p
            className="text-[#9ca3af] max-w-2xl mx-auto"
            style={{
              fontSize: 'var(--body-large)',
              lineHeight: 1.6,
              letterSpacing: '0.01em',
            }}
          >
            Watch how MeetingFlow transcribes conversations in real-time and generates 
            contextual AI responses tailored to your professional background.
          </p>
        </motion.div>

        {/* Animated demo */}
        <motion.div
          initial={{ opacity: 0, scale: 0.95 }}
          animate={inView ? { opacity: 1, scale: 1 } : {}}
          transition={{ delay: 0.4, duration: 0.8 }}
          className="relative"
        >
          <AnimatedTranscription />
          
          {/* Floating feature badges */}
          <motion.div
            initial={{ opacity: 0, x: -20 }}
            animate={inView ? { opacity: 1, x: 0 } : {}}
            transition={{ delay: 0.8, duration: 0.6 }}
            className="absolute -left-4 top-1/4 hidden lg:block"
          >
            <div className="bg-[#0a0a0a] border border-[#f6a50d]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(246, 165, 13,0.15)]">
              <div className="text-[#f6a50d] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
                ⚡ 2.1s
              </div>
              <div className="text-[#6b7280]" style={{ fontSize: 'var(--label-small)' }}>
                Response Time
              </div>
            </div>
          </motion.div>

          <motion.div
            initial={{ opacity: 0, x: 20 }}
            animate={inView ? { opacity: 1, x: 0 } : {}}
            transition={{ delay: 1, duration: 0.6 }}
            className="absolute -right-4 top-2/3 hidden lg:block"
          >
            <div className="bg-[#0a0a0a] border border-[#f6a50d]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(246, 165, 13,0.15)]">
              <div className="text-[#f6a50d] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
                Consent-aware
              </div>
              <div className="text-[#6b7280]" style={{ fontSize: 'var(--label-small)' }}>
                Privacy controls
              </div>
            </div>
          </motion.div>
        </motion.div>

        {/* Bottom stat line */}
        <motion.div
          initial={{ opacity: 0, y: 20 }}
          animate={inView ? { opacity: 1, y: 0 } : {}}
          transition={{ delay: 1.2, duration: 0.6 }}
          className="mt-12 flex flex-wrap items-center justify-center gap-8"
        >
          {[
            { label: "Languages Supported", value: "10+" },
            { label: "Audio Sources", value: "2" },
            { label: "Response Delivery", value: "Streaming" },
          ].map((stat) => (
            <div key={stat.label} className="text-center">
              <div
                className="text-white mb-1"
                style={{ fontSize: 'var(--headline-small)', fontWeight: 800, letterSpacing: '-0.01em' }}
              >
                {stat.value}
              </div>
              <div
                className="text-[#6b7280]"
                style={{ fontSize: 'var(--label-medium)', fontWeight: 600, letterSpacing: '0.05em' }}
              >
                {stat.label}
              </div>
            </div>
          ))}
        </motion.div>
      </div>
    </section>
  );
}
