import { motion, useInView, useScroll, useTransform } from "framer-motion";
import { useRef } from "react";
import { AnimatedTranscription } from "./AnimatedTranscription";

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
    <section ref={sectionRef} className="relative py-32 px-6 bg-[#0a0a0a] overflow-hidden">
      {/* Animated background particles */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        {[...Array(20)].map((_, i) => (
          <motion.div
            key={i}
            className="absolute w-1 h-1 bg-[#f5a40d] rounded-full"
            style={{
              left: `${Math.random() * 100}%`,
              top: `${Math.random() * 100}%`,
            }}
            animate={{
              opacity: [0.2, 0.8, 0.2],
              scale: [1, 1.5, 1],
            }}
            transition={{
              duration: 3 + Math.random() * 2,
              repeat: Infinity,
              delay: Math.random() * 2,
            }}
          />
        ))}
      </div>

      {/* Parallax gradient */}
      <motion.div
        style={{ y }}
        className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[600px] h-[600px] rounded-full opacity-10 blur-[120px] pointer-events-none"
      >
        <div
          style={{
            background: "radial-gradient(circle, #f5a40d 0%, transparent 70%)",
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
            className="inline-flex items-center gap-2 bg-[#f5a40d]/10 border border-[#f5a40d]/30 rounded-full px-4 py-1.5 mb-6"
          >
            <span className="w-2 h-2 rounded-full bg-[#f5a40d] animate-pulse" />
            <span
              className="text-[#f5a40d] uppercase"
              style={{ fontSize: 'var(--label-large)', fontWeight: 700, letterSpacing: '0.05em' }}
            >
              See It In Action
            </span>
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
                background: "linear-gradient(135deg, #f5a40d 0%, #fac842 50%, #f5a40d 100%)",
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
            <div className="bg-[#0a0a0a] border border-[#f5a40d]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(245,164,13,0.15)]">
              <div className="text-[#f5a40d] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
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
            <div className="bg-[#0a0a0a] border border-[#f5a40d]/30 rounded-xl p-3 shadow-[0_0_30px_rgba(245,164,13,0.15)]">
              <div className="text-[#f5a40d] mb-1" style={{ fontSize: 'var(--label-small)', fontWeight: 700 }}>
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
          className="mt-16 flex flex-wrap items-center justify-center gap-8"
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