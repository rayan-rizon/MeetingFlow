import Link from "next/link";
import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { ArrowRight } from "lucide-react";
import { SectionBadge } from "./SectionBadge";

export function CTASection() {
  const ref = useRef(null);
  const inView = useInView(ref, { once: true });

  return (
    <section className="py-32 px-6 bg-[#0a0a0a] relative overflow-hidden">
      {/* Animated abstract background */}
      <motion.div
        animate={{ 
          rotate: [0, 360], 
          scale: [1, 1.2, 1] 
        }}
        transition={{ 
          duration: 30, 
          repeat: Infinity, 
          ease: "linear" 
        }}
        className="absolute -top-[50%] -left-[10%] w-[120%] h-[200%] pointer-events-none opacity-20"
        style={{
          background: "radial-gradient(ellipse at center, rgba(245,158,11,0.15) 0%, transparent 50%)",
        }}
      />
      <div
        className="absolute inset-0 pointer-events-none opacity-[0.03]"
        style={{
          backgroundImage: `url("https://images.unsplash.com/photo-1767479524565-b1b78fa2bd24?w=1080&h=1080&fit=crop")`,
          backgroundSize: "cover",
          backgroundPosition: "center",
          mixBlendMode: "overlay"
        }}
      />
      <div
        className="absolute inset-0 pointer-events-none opacity-20"
        style={{
          backgroundImage: `radial-gradient(circle at 1px 1px, rgba(245,158,11,0.15) 1px, transparent 0)`,
          backgroundSize: "32px 32px",
        }}
      />

      <div className="max-w-5xl mx-auto text-center relative z-10">
        <motion.div
          ref={ref}
          initial={{ opacity: 0, y: 50, scale: 0.95 }}
          animate={inView ? { opacity: 1, y: 0, scale: 1 } : {}}
          transition={{ duration: 0.8, ease: "easeOut" }}
          className="bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#f6a50d]/20 p-8 md:p-12 rounded-[2.5rem] shadow-[0_20px_80px_rgba(245,158,11,0.08)] relative overflow-hidden"
        >
          {/* Top edge highlight */}
          <div className="absolute top-0 left-1/2 -translate-x-1/2 w-1/2 h-1 bg-gradient-to-r from-transparent via-[#f6a50d] to-transparent opacity-50" />

          <div className="mb-6 flex justify-center">
            <SectionBadge>Available now on macOS</SectionBadge>
          </div>

          <h2
            className="text-white mb-6"
            style={{
              fontWeight: 900,
              fontSize: 'clamp(2.2rem, 5.5vw, 3.8rem)',
              lineHeight: 1.1,
              letterSpacing: '-0.02em'
            }}
          >
            Your next meeting could{" "}
            <br className="hidden sm:block" />
            <span
              style={{
                background: "linear-gradient(135deg, #f6a50d 0%, #fbbf24 50%, #d97706 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              change everything.
            </span>
          </h2>

          <p
            className="text-[#9ca3af] mb-6 mx-auto"
            style={{
              fontSize: 'clamp(0.875rem, 2vw, 1rem)',
              lineHeight: 1.6,
              letterSpacing: '0.01em',
              maxWidth: "560px",
            }}
          >
            Join 2,400+ professionals using MeetingFlow to show up sharper, 
            respond faster, and perform at their absolute peak. Start free — no credit card required.
          </p>

          <div className="flex flex-col sm:flex-row items-center justify-center gap-5">
            <Link
              href="/sign-in"
              className="group relative flex items-center justify-center gap-2.5 w-full sm:w-auto px-4 py-2 rounded-xl text-[#1a0f00] overflow-hidden transition-transform hover:scale-105 active:scale-95"
              style={{
                background: "linear-gradient(135deg, #f6a50d 0%, #d97706 100%)",
                fontWeight: 700,
                fontSize: 'var(--body-large)',
                boxShadow: "0 10px 30px rgba(245,158,11,0.25)",
              }}
            >
              <div className="absolute inset-0 bg-white/20 translate-y-full group-hover:translate-y-0 transition-transform duration-300" />
              <span className="relative z-10">Create Free Account</span>
              <ArrowRight size={18} className="relative z-10 transition-transform group-hover:translate-x-1" />
            </Link>
          </div>
          
          <div
            className="text-[#6b7280] mt-4"
            style={{ fontSize: 'var(--label-medium)', fontWeight: 600, letterSpacing: '0.05em' }}
          >
            macOS 13+ · 7-day trial · No card needed
          </div>

          {/* Stats row */}
          <div className="mt-8 grid grid-cols-1 sm:grid-cols-3 gap-5 border-t border-[#f6a50d]/10 pt-6">
            {[
              { value: "2,400+", label: "Active Professionals" },
              { value: "98%", label: "Response Accuracy" },
              { value: "2.1s", label: "Avg Response Time" },
            ].map((stat, i) => (
              <motion.div 
                key={stat.label} 
                initial={{ opacity: 0, y: 20 }}
                animate={inView ? { opacity: 1, y: 0 } : {}}
                transition={{ delay: 0.4 + (i * 0.1), duration: 0.5 }}
                className="text-center"
              >
                <div
                  className="text-white mb-2 tracking-tight drop-shadow-[0_0_15px_rgba(245,158,11,0.3)]"
                  style={{
                    fontFamily: "'Syne', sans-serif",
                    fontWeight: 800,
                    fontSize: "clamp(1.8rem, 3vw, 2.5rem)",
                  }}
                >
                  {stat.value}
                </div>
                <div
                  className="text-[#f6a50d] text-xs font-semibold uppercase tracking-widest"
                  style={{ fontFamily: "'Inter', sans-serif" }}
                >
                  {stat.label}
                </div>
              </motion.div>
            ))}
          </div>
        </motion.div>
      </div>
    </section>
  );
}