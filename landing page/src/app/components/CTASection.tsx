import { motion, useInView } from "framer-motion";
import { useRef } from "react";
import { ArrowRight } from "lucide-react";

function AppleIcon({ size = 20, className = "" }: { size?: number; className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      xmlns="http://www.w3.org/2000/svg"
    >
      <path d="M14.8 3.2c1-1.2 1.2-2.7 1-3.2-1 0-2.2.7-2.9 1.5-.9 1.2-1.1 2.6-.9 3 .6.2 2-.3 2.8-1.3ZM9.2 20c1.2 0 1.6-.8 3.2-.8 1.5 0 1.8.8 3.1.8s2.3-1.2 3-2.5c1-1.4 1.3-2.8 1.4-2.8 0 0-2.6-1.2-2.6-4.1 0-2.5 2-3.7 2.1-3.8a4.5 4.5 0 0 0-3.9-2c-1.4 0-2.6.8-3.4.8-.8 0-1.9-.8-3.2-.8-2.3 0-4.8 2-4.8 6 0 2.3 1 4.8 2 6.5 1 1.5 1.9 2.7 3 2.7Z" />
    </svg>
  );
}

export function CTASection() {
  const ref = useRef(null);
  const inView = useInView(ref, { once: true });

  return (
    <section className="py-12 px-6 bg-[#0a0a0a] relative overflow-hidden">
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
          background: "radial-gradient(ellipse at center, rgba(254,209,4,0.15) 0%, transparent 50%)",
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
          backgroundImage: `radial-gradient(circle at 1px 1px, rgba(254,209,4,0.15) 1px, transparent 0)`,
          backgroundSize: "32px 32px",
        }}
      />

      <div className="max-w-4xl mx-auto text-center relative z-10">
        <motion.div
          ref={ref}
          initial={{ opacity: 0, y: 50, scale: 0.95 }}
          animate={inView ? { opacity: 1, y: 0, scale: 1 } : {}}
          transition={{ duration: 0.8, ease: "easeOut" }}
          className="bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#fed104]/20 py-8 px-6 md:py-10 md:px-12 rounded-[2rem] shadow-[0_20px_80px_rgba(254,209,4,0.08)] relative overflow-hidden"
        >
          {/* Top edge highlight */}
          <div className="absolute top-0 left-1/2 -translate-x-1/2 w-1/2 h-1 bg-gradient-to-r from-transparent via-[#fed104] to-transparent opacity-50" />

          <div
            className="inline-flex items-center gap-2 bg-[#fed104]/10 border border-[#fed104]/20 rounded-full px-4 py-1.5 mb-4"
          >
            <span className="w-2.5 h-2.5 rounded-full bg-[#fed104] shadow-[0_0_8px_#fed104] animate-pulse" />
            <span
              className="text-[#fed104]"
              style={{ fontSize: 'var(--label-large)', fontWeight: 500, letterSpacing: '0.05em' }}
            >
              Available now on macOS
            </span>
          </div>

          <h2
            className="text-white mb-3"
            style={{
              fontWeight: 800,
              fontSize: 'clamp(1.8rem, 4.5vw, 2.8rem)',
              lineHeight: 1.15,
              letterSpacing: '-0.02em',
              fontFamily: 'var(--font-display)'
            }}
          >
            Your next meeting could{" "}
            <br className="hidden sm:block" />
            <span
              style={{
                background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              change everything.
            </span>
          </h2>

          <p
            className="text-[#9ca3af] mb-4 mx-auto"
            style={{
              fontSize: 'clamp(0.85rem, 1.8vw, 0.925rem)',
              lineHeight: 1.5,
              letterSpacing: '0.01em',
              maxWidth: "520px",
              fontFamily: 'var(--font-body)'
            }}
          >
            Join 2,400+ professionals using MeetingFlow to show up sharper, 
            respond faster, and perform at their absolute peak. Start free — no credit card required.
          </p>

          <div className="flex flex-col sm:flex-row items-center justify-center gap-5">
            <button
              className="group relative flex items-center justify-center gap-2.5 w-full sm:w-auto px-5 py-2.5 rounded-xl text-black overflow-hidden transition-transform hover:scale-105 active:scale-95"
              style={{
                background: "linear-gradient(135deg, #fed104 0%, #c69400 100%)",
                fontWeight: 700,
                fontSize: 'var(--body-large)',
                boxShadow: "0 10px 30px rgba(254,209,4,0.25)",
              }}
            >
              <div className="absolute inset-0 bg-white/20 translate-y-full group-hover:translate-y-0 transition-transform duration-300" />
              <AppleIcon size={20} className="relative z-10" />
              <span className="relative z-10">Download for macOS — Free</span>
              <ArrowRight
                size={18}
                className="relative z-10 transition-transform group-hover:translate-x-1"
              />
            </button>
          </div>
          
          <div
            className="text-[#6b7280] mt-2.5"
            style={{ fontSize: 'var(--label-medium)', fontWeight: 600, letterSpacing: '0.05em' }}
          >
            macOS 13+ · 7-day trial · No card needed
          </div>

          {/* Stats row */}
          <div className="mt-5 grid grid-cols-1 sm:grid-cols-3 gap-4 border-t border-[#fed104]/10 pt-4">
            {[
              { value: "2,400+", label: "Active Professionals" },
              { value: "98%", label: "Response Accuracy" },
              { value: "2.1s", label: "Avg Response Time" },
            ].map((stat, i) => (
              <motion.div 
                key={stat.label} 
                initial={{ opacity: 0, y: 15 }}
                animate={inView ? { opacity: 1, y: 0 } : {}}
                transition={{ delay: 0.3 + (i * 0.08), duration: 0.4 }}
                className="text-center"
              >
                <div
                  className="text-white mb-0.5 tracking-tight drop-shadow-[0_0_10px_rgba(254,209,4,0.2)]"
                  style={{
                    fontFamily: "var(--font-display)",
                    fontWeight: 800,
                    fontSize: "clamp(1.4rem, 2.5vw, 1.8rem)",
                  }}
                >
                  {stat.value}
                </div>
                <div
                  className="text-[#fed104] text-[10px] font-semibold uppercase tracking-widest opacity-90"
                  style={{ fontFamily: "var(--font-body)" }}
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