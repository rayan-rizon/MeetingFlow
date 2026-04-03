"use client";

import { motion, useInView, useScroll, useTransform } from "framer-motion";
import { useRef } from "react";
import { AnimatedTranscription } from "./AnimatedTranscription";
import { SectionBadge } from "./SectionBadge";

export function LiveDemo() {
  const sectionRef = useRef(null);
  const contentRef = useRef(null);
  const inView = useInView(contentRef, { once: true, margin: "-100px" });
  
  const { scrollYProgress } = useScroll({
    target: sectionRef,
    offset: ["start end", "end start"]
  });
  
  const y = useTransform(scrollYProgress, [0, 1], [100, -100]);

  return (
    <section id="live-demo" ref={sectionRef} className="relative pt-20 pb-12 px-6 bg-[#0a0a0a] overflow-hidden">
      {/* Animated grid background */}
      <div className="absolute inset-0 opacity-[0.03]">
        <div 
          className="absolute inset-0"
          style={{
            backgroundImage: `
              linear-gradient(rgba(245,158,11,0.3) 1px, transparent 1px),
              linear-gradient(90deg, rgba(245,158,11,0.3) 1px, transparent 1px)
            `,
            backgroundSize: '60px 60px',
          }}
        />
      </div>

      {/* Floating gradient orbs */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        {[...Array(5)].map((_, i) => (
          <motion.div
            key={`orb-${i}`}
            className="absolute rounded-full blur-[100px]"
            style={{
              width: 300 + i * 100,
              height: 300 + i * 100,
              left: `${20 + i * 15}%`,
              top: `${10 + i * 20}%`,
              background: i % 2 === 0 
                ? 'radial-gradient(circle, rgba(245,158,11,0.15) 0%, transparent 70%)'
                : 'radial-gradient(circle, rgba(251,191,36,0.1) 0%, transparent 70%)',
            }}
            animate={{
              x: [0, 50, -30, 0],
              y: [0, -40, 30, 0],
              scale: [1, 1.2, 0.9, 1],
            }}
            transition={{
              duration: 15 + i * 3,
              repeat: Infinity,
              ease: "easeInOut",
              delay: i * 2,
            }}
          />
        ))}
      </div>

      {/* Animated light beams */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        {[...Array(3)].map((_, i) => (
          <motion.div
            key={`beam-${i}`}
            className="absolute h-[1px] w-[200%]"
            style={{
              top: `${30 + i * 25}%`,
              left: '-50%',
              background: 'linear-gradient(90deg, transparent 0%, rgba(245,158,11,0.3) 50%, transparent 100%)',
            }}
            animate={{
              x: ['-100%', '100%'],
              opacity: [0, 1, 0],
            }}
            transition={{
              duration: 8 + i * 2,
              repeat: Infinity,
              ease: "easeInOut",
              delay: i * 3,
            }}
          />
        ))}
      </div>

      {/* Pulsing rings */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        {[...Array(3)].map((_, i) => (
          <motion.div
            key={`ring-${i}`}
            className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 rounded-full border border-[#f59e0b]/20"
            style={{
              width: 200 + i * 150,
              height: 200 + i * 150,
            }}
            animate={{
              scale: [1, 1.3, 1],
              opacity: [0.1, 0.3, 0.1],
            }}
            transition={{
              duration: 4 + i,
              repeat: Infinity,
              ease: "easeInOut",
              delay: i * 1.5,
            }}
          />
        ))}
      </div>

      {/* Animated background particles */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        {[...Array(30)].map((_, i) => (
          <motion.div
            key={i}
            className="absolute w-1 h-1 bg-[#f59e0b] rounded-full"
            style={{
              left: `${(i * 7) % 100}%`,
              top: `${(i * 13) % 100}%`,
            }}
            animate={{
              opacity: [0.1, 0.6, 0.1],
              scale: [1, 2, 1],
              y: [0, -20, 0],
            }}
            transition={{
              duration: 4 + (i % 5) * 0.5,
              repeat: Infinity,
              delay: (i % 8) * 0.3,
            }}
          />
        ))}
      </div>

      {/* Parallax gradient */}
      <motion.div
        style={{ y }}
        className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[800px] h-[800px] rounded-full opacity-15 blur-[150px] pointer-events-none"
      >
        <div
          style={{
            background: "radial-gradient(circle, #f59e0b 0%, #fbbf24 30%, transparent 70%)",
          }}
          className="w-full h-full"
        />
      </motion.div>

      <div className="max-w-6xl mx-auto relative z-10">
        <motion.div
          ref={contentRef}
          initial={{ opacity: 0, y: 40 }}
          animate={inView ? { opacity: 1, y: 0 } : {}}
          transition={{ duration: 0.7 }}
          className="text-center mb-16"
        >
          <motion.span
            initial={{ opacity: 0, scale: 0.9 }}
            animate={inView ? { opacity: 1, scale: 1 } : {}}
            transition={{ delay: 0.2, duration: 0.5 }}
            className="mb-6"
          >
            <SectionBadge>See It In Action</SectionBadge>
          </motion.span>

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
                background: "linear-gradient(135deg, #f59e0b 0%, #fbbf24 50%, #d97706 100%)",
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
          
          {/* Floating feature badges with animation */}
          <motion.div
            initial={{ opacity: 0, x: -20 }}
            animate={inView ? { 
              opacity: 1, 
              x: 0,
              y: [0, -10, 0],
            } : {}}
            transition={{ 
              opacity: { delay: 0.8, duration: 0.6 },
              x: { delay: 0.8, duration: 0.6 },
              y: { duration: 4, repeat: Infinity, ease: "easeInOut" }
            }}
            className="absolute -left-4 top-1/4 hidden lg:block"
          >
            <div className="bg-[#0a0a0a] border border-[#f59e0b]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(245,158,11,0.15)]">
              <div className="text-[#f59e0b] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
                ⚡ 2.1s
              </div>
              <div className="text-[#6b7280]" style={{ fontSize: 'var(--label-small)' }}>
                Response Time
              </div>
            </div>
          </motion.div>

          <motion.div
            initial={{ opacity: 0, x: 20 }}
            animate={inView ? { 
              opacity: 1, 
              x: 0,
              y: [0, 10, 0],
            } : {}}
            transition={{ 
              opacity: { delay: 1, duration: 0.6 },
              x: { delay: 1, duration: 0.6 },
              y: { duration: 5, repeat: Infinity, ease: "easeInOut", delay: 1 }
            }}
            className="absolute -right-4 top-2/3 hidden lg:block"
          >
            <div className="bg-[#0a0a0a] border border-[#f59e0b]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(245,158,11,0.15)]">
              <div className="text-[#f59e0b] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
                🔒 100%
              </div>
              <div className="text-[#6b7280]" style={{ fontSize: 'var(--label-small)' }}>
                Private & Secure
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
            { label: "Accuracy Rate", value: "98%" },
            { label: "Models Available", value: "3" },
          ].map((stat, i) => (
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