"use client";

import { motion } from "framer-motion";
import { Lock, ShieldCheck, EyeOff, Server, Key, UserCheck } from "lucide-react";
import { SectionBadge } from "./SectionBadge";

const privacyPoints = [
  {
    icon: Lock,
    title: "End-to-End Encryption",
    description: "Transcripts and context are encrypted at rest and in transit via AES-256.",
  },
  {
    icon: Server,
    title: "Local-First Processing",
    description: "Audio is processed locally on-device before any data leaves your Mac.",
  },
  {
    icon: ShieldCheck,
    title: "Row-Level Security",
    description: "Strict database isolation per user account prevents any cross-account leakage.",
  },
  {
    icon: EyeOff,
    title: "Zero Third-Party Sharing",
    description: "We never sell or share your data. Your context stays strictly between you and us.",
  },
  {
    icon: Key,
    title: "You Own Your Data",
    description: "Export or delete your data anytime. Full GDPR and CCPA compliance included.",
  },
  {
    icon: UserCheck,
    title: "Role-Based Access",
    description: "Strict team permission controls. Admins manage access with full audit logs.",
  },
];

const cardVariants = {
  hidden: { opacity: 0, y: 20, scale: 0.95 },
  visible: { opacity: 1, y: 0, scale: 1, transition: { duration: 0.5, ease: "easeOut" } },
};

function PrivacyCard({ point }: { point: typeof privacyPoints[0] }) {
  const Icon = point.icon;

  return (
    <motion.div
      variants={cardVariants}
      whileHover={{ y: -4, scale: 1.02 }}
      className="group relative p-[1px] rounded-2xl overflow-hidden cursor-default h-full bg-zinc-900/50"
    >
      {/* Animated gradient border on hover */}
      <div className="absolute inset-0 bg-gradient-to-br from-yellow-500/0 via-yellow-500/0 to-yellow-500/0 group-hover:from-yellow-500/20 group-hover:via-yellow-500/10 group-hover:to-transparent transition-all duration-500" />
      
      <div className="relative z-10 bg-gradient-to-b from-[#111113] to-[#0a0a0b] rounded-[15px] p-5 h-full flex flex-col justify-between overflow-hidden border border-white/5 group-hover:border-yellow-500/20 transition-colors duration-500">
        
        {/* Subtle background glow effect on hover */}
        <div className="absolute -top-10 -right-10 w-32 h-32 bg-yellow-500/10 blur-3xl rounded-full opacity-0 group-hover:opacity-100 transition-opacity duration-700 pointer-events-none" />

        <div>
          {/* Icon Container */}
          <div className="w-10 h-10 rounded-xl flex items-center justify-center mb-4 transition-all duration-500 bg-yellow-500/5 border border-yellow-500/10 group-hover:bg-yellow-500/10 group-hover:border-yellow-500/30 group-hover:shadow-[0_0_20px_rgba(254,209,4,0.15)] relative overflow-hidden">
            <div className="absolute inset-0 bg-gradient-to-tr from-transparent via-white/5 to-transparent translate-x-[-100%] group-hover:translate-x-[100%] transition-transform duration-1000 ease-in-out" />
            <Icon size={18} className="text-[#fed104] filter drop-shadow-[0_0_4px_rgba(254,209,4,0.3)] transition-transform duration-300 group-hover:scale-110" />
          </div>

          {/* Card Title */}
          <h3
            className="text-white mb-1.5 font-bold tracking-tight text-[0.95rem] transition-colors duration-300 group-hover:text-yellow-400"
            style={{ fontFamily: "var(--font-display)" }}
          >
            {point.title}
          </h3>

          {/* Card Description */}
          <p
            className="text-zinc-400 leading-relaxed font-normal text-[0.8rem] transition-colors duration-300 group-hover:text-zinc-300"
            style={{ fontFamily: "var(--font-body)" }}
          >
            {point.description}
          </p>
        </div>
      </div>
    </motion.div>
  );
}

export function Privacy() {
  return (
    <section
      id="privacy"
      className="py-12 px-6 relative overflow-hidden"
      style={{ background: "linear-gradient(to bottom, #050505, #0a0a0a)" }}
    >
      {/* Background decoration */}
      <div
        className="absolute right-0 top-1/2 -translate-y-1/2 w-[600px] h-[600px] rounded-full opacity-[0.02] pointer-events-none mix-blend-screen"
        style={{
          background: "radial-gradient(circle, #fed104, transparent 60%)",
        }}
      />

      <div className="max-w-7xl mx-auto relative z-10">
        <div className="grid grid-cols-1 lg:grid-cols-12 gap-8 items-center">
          {/* Left */}
          <motion.div
            initial={{ opacity: 0, x: -30 }}
            whileInView={{ opacity: 1, x: 0 }}
            viewport={{ once: true, margin: "-100px" }}
            transition={{ duration: 0.6 }}
            className="lg:col-span-5 flex flex-col items-start"
          >
            <div className="mb-4">
              <SectionBadge>Privacy & Security</SectionBadge>
            </div>
            <h2
              className="text-white mb-4"
              style={{
                fontFamily: "var(--font-display)",
                fontWeight: 800,
                fontSize: "clamp(1.8rem, 3.5vw, 2.5rem)",
                lineHeight: 1.15,
              }}
            >
              Your data stays{" "}
              <span
                className="relative inline-block"
              >
                <span className="relative z-10" style={{
                  background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
                  WebkitBackgroundClip: "text",
                  WebkitTextFillColor: "transparent",
                  backgroundClip: "text",
                }}>
                  yours. Always.
                </span>
                <motion.span 
                  initial={{ width: 0 }}
                  whileInView={{ width: "100%" }}
                  transition={{ delay: 0.5, duration: 0.8 }}
                  className="absolute bottom-1 left-0 h-2 bg-yellow-500/20 -z-0 rounded-full"
                />
              </span>
            </h2>
            <p
              className="text-zinc-400 leading-relaxed mb-8 max-w-xl text-[0.95rem]"
              style={{ fontFamily: "var(--font-body)" }}
            >
              Designed with privacy as a first-class citizen. Professional conversations are sensitive, and we treat them that way.
            </p>

            {/* Horizontal Dashboard-style Spacing Filler */}
            <motion.div
              whileHover={{ scale: 1.02 }}
              className="group flex flex-col sm:flex-row items-center gap-5 w-full p-5 rounded-3xl bg-zinc-950/60 border border-white/5 backdrop-blur-xl relative overflow-hidden transition-all duration-300 hover:border-yellow-500/20 hover:shadow-[0_10px_40px_-10px_rgba(254,209,4,0.1)]"
            >
              {/* Dynamic light sweep effect */}
              <div className="absolute inset-0 bg-gradient-to-r from-transparent via-white/5 to-transparent -translate-x-[150%] group-hover:translate-x-[150%] transition-transform duration-1000 ease-in-out" />

              {/* Shield Graphic with Orbital Circles */}
              <div className="relative shrink-0 select-none">
                <div className="absolute inset-0 rounded-2xl bg-yellow-500/10 blur-xl pointer-events-none transition-opacity duration-500 group-hover:opacity-100 opacity-50" />
                <motion.div 
                  animate={{ rotate: 360 }}
                  transition={{ duration: 20, repeat: Infinity, ease: "linear" }}
                  className="absolute -inset-2 border border-dashed border-yellow-500/20 rounded-full" 
                />
                
                <div
                  className="w-16 h-16 rounded-2xl flex items-center justify-center relative overflow-hidden bg-zinc-900/50 border border-yellow-500/20"
                >
                  <ShieldCheck size={28} className="text-[#fed104] filter drop-shadow-[0_0_8px_rgba(254,209,4,0.4)]" />
                </div>
                
                {/* Embedded Lock Badging */}
                <div
                  className="absolute -top-1 -right-1 w-6 h-6 rounded-full flex items-center justify-center bg-zinc-900 border border-yellow-500/30 shadow-[0_0_10px_rgba(254,209,4,0.2)]"
                >
                  <Lock size={10} className="text-[#fed104]" />
                </div>
              </div>

              {/* Status Info Dashboard & Badges */}
              <div className="flex-1 w-full flex flex-col gap-2 relative z-10">
                <div>
                  <div className="flex items-center gap-1.5 mb-0.5">
                    <span className="relative flex h-2 w-2">
                      <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-75"></span>
                      <span className="relative inline-flex rounded-full h-2 w-2 bg-emerald-500"></span>
                    </span>
                    <span className="text-[10px] uppercase font-bold tracking-wider text-emerald-400">Zero-Trust Active</span>
                  </div>
                  <p className="text-[11px] text-zinc-400 leading-relaxed font-normal">
                    Audio is processed in memory and encrypted instantly.
                  </p>
                </div>

                {/* Compliance Tags */}
                <div className="flex flex-wrap gap-1.5 mt-1">
                  {["GDPR", "CCPA", "SOC 2", "AES-256"].map((badge) => (
                    <span
                      key={badge}
                      className="text-[9px] px-2 py-0.5 rounded-md border border-white/5 text-zinc-300 bg-white/5 font-medium transition-colors group-hover:border-yellow-500/20 group-hover:text-yellow-500/90"
                    >
                      {badge}
                    </span>
                  ))}
                </div>
              </div>
            </motion.div>
          </motion.div>

          {/* Right - 2-Column Grid */}
          <motion.div 
            initial="hidden"
            whileInView="visible"
            viewport={{ once: true, margin: "-100px" }}
            variants={{
              visible: { transition: { staggerChildren: 0.1 } }
            }}
            className="lg:col-span-7 grid grid-cols-1 sm:grid-cols-2 gap-4"
          >
            {privacyPoints.map((point) => (
              <PrivacyCard key={point.title} point={point} />
            ))}
          </motion.div>
        </div>
      </div>
    </section>
  );
}