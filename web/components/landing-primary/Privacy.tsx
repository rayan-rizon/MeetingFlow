import { motion, useInView } from "framer-motion";
import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { Lock, ShieldCheck, EyeOff, Server, Key, UserCheck } from "lucide-react";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

// Register ScrollTrigger
if (typeof window !== "undefined") {
  gsap.registerPlugin(ScrollTrigger);
}

const privacyPoints = [
  {
    icon: Lock,
    title: "End-to-End Encryption",
    description:
      "All transcripts and user context are encrypted at rest and in transit using AES-256. Your data is never stored in plaintext.",
  },
  {
    icon: Server,
    title: "Local-First Processing",
    description:
      "Audio is processed locally using on-device Voice Activity Detection before any data leaves your Mac. Minimal exposure by design.",
  },
  {
    icon: ShieldCheck,
    title: "Row-Level Security",
    description:
      "Database access is strictly isolated per user account. No cross-account data leakage is architecturally possible.",
  },
  {
    icon: EyeOff,
    title: "Zero Third-Party Sharing",
    description:
      "We do not sell, share, or broker your data with any third party. Your professional context stays between you and our servers.",
  },
  {
    icon: Key,
    title: "You Own Your Data",
    description:
      "Export or delete your account and all associated data at any time. Full GDPR and CCPA compliance out of the box.",
  },
  {
    icon: UserCheck,
    title: "Role-Based Access",
    description:
      "Team plans enforce strict permission controls. Admins decide who sees what — and audit logs track every action.",
  },
];

export function Privacy() {
  const titleRef = useRef(null);
  const gridRef = useRef<HTMLDivElement>(null);
  const titleInView = useInView(titleRef, { once: true });
  const reducedMotion = useReducedMotion();

  // GSAP stagger reveal for privacy cards
  useEffect(() => {
    if (!gridRef.current || reducedMotion) return;

    const cards = gridRef.current.querySelectorAll(".privacy-card");

    gsap.fromTo(
      cards,
      { opacity: 0, y: 40, scale: 0.95 },
      {
        opacity: 1,
        y: 0,
        scale: 1,
        duration: 0.6,
        stagger: 0.1,
        ease: "power3.out",
        scrollTrigger: {
          trigger: gridRef.current,
          start: "top 85%",
          toggleActions: "play none none none",
        },
      }
    );
  }, [reducedMotion]);

  return (
    <section
      id="privacy"
      className="pt-20 pb-12 px-6 relative overflow-hidden"
      style={{ background: "linear-gradient(to bottom, #0a0a0a, #0d0d0d)" }}
    >
      {/* Background decoration */}
      <div
        className="absolute right-0 top-1/2 -translate-y-1/2 w-[500px] h-[500px] rounded-full opacity-5 pointer-events-none"
        style={{
          background: "radial-gradient(circle, #f6a50d, transparent 70%)",
        }}
      />

      <div className="max-w-7xl mx-auto relative z-10">
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-16 items-center">
          {/* Left */}
          <motion.div
            ref={titleRef}
            initial={{ opacity: 0, x: -40 }}
            animate={titleInView ? { opacity: 1, x: 0 } : {}}
            transition={{ duration: 0.7 }}
          >
            <div className="mb-4">
              <SectionBadge>Privacy & Security</SectionBadge>
            </div>
            <h2
              className="text-white mb-6"
              style={{
                fontFamily: "'Syne', sans-serif",
                fontWeight: 800,
                fontSize: "clamp(2rem, 4vw, 2.8rem)",
                lineHeight: 1.15,
              }}
            >
              Your data stays{" "}
              <span
                style={{
                  background: "linear-gradient(135deg, #f6a50d, #fbbf24)",
                  WebkitBackgroundClip: "text",
                  WebkitTextFillColor: "transparent",
                  backgroundClip: "text",
                }}
              >
                yours. Always.
              </span>
            </h2>
            <p
              className="text-[#6b7280] leading-relaxed mb-8"
              style={{ fontFamily: "'Inter', sans-serif", fontSize: "1rem" }}
            >
              MeetingFlow was designed from the ground up with privacy as a first-class citizen — 
              not an afterthought. Professional conversations are sensitive. We treat them that way.
            </p>

            {/* Shield visual - Animated */}
            <div className="relative flex justify-center">
              <div className="relative inline-block">
                {/* Animated outer ring */}
                <motion.div
                  className="absolute inset-0 rounded-3xl"
                  style={{ border: "1px solid rgba(245,158,11,0.15)" }}
                  animate={{ scale: [1, 1.05, 1], opacity: [0.5, 1, 0.5] }}
                  transition={{ duration: 3, repeat: Infinity, ease: "easeInOut" }}
                />
                <motion.div
                  className="w-32 h-32 rounded-2xl flex items-center justify-center relative"
                  style={{
                    background: "linear-gradient(135deg, rgba(245,158,11,0.15), rgba(245,158,11,0.05))",
                    border: "1px solid rgba(245,158,11,0.25)",
                  }}
                  whileHover={{ scale: 1.05 }}
                  transition={{ type: "spring", stiffness: 300 }}
                >
                  <motion.div
                    animate={{ rotate: [0, 5, -5, 0] }}
                    transition={{ duration: 4, repeat: Infinity, ease: "easeInOut" }}
                  >
                    <ShieldCheck size={56} className="text-[#f6a50d]" />
                  </motion.div>
                </motion.div>
                
                {/* Floating lock icon */}
                <motion.div
                  className="absolute -top-3 -right-3 w-10 h-10 rounded-full flex items-center justify-center"
                  style={{ background: "rgba(245,158,11,0.2)", border: "1px solid rgba(245,158,11,0.4)" }}
                  animate={{ y: [0, -4, 0], scale: [1, 1.1, 1] }}
                  transition={{ duration: 2.5, repeat: Infinity, ease: "easeInOut" }}
                >
                  <Lock size={16} className="text-[#f6a50d]" />
                </motion.div>
                
                {/* Floating accent dots */}
                <motion.div
                  className="absolute -bottom-2 -left-2 w-8 h-8 rounded-full"
                  style={{ background: "rgba(245,158,11,0.35)" }}
                  animate={{ scale: [1, 1.2, 1], opacity: [0.5, 0.8, 0.5] }}
                  transition={{ duration: 2, repeat: Infinity, ease: "easeInOut" }}
                />
                <motion.div
                  className="absolute top-1/2 -right-4 w-3 h-3 rounded-full bg-[#f6a50d]"
                  animate={{ y: [0, -8, 0], opacity: [0.4, 1, 0.4] }}
                  transition={{ duration: 3, repeat: Infinity, ease: "easeInOut", delay: 0.5 }}
                />
                <motion.div
                  className="absolute -left-4 top-1/3 w-2 h-2 rounded-full bg-[#f6a50d]"
                  animate={{ y: [0, 6, 0], opacity: [0.3, 0.8, 0.3] }}
                  transition={{ duration: 2.8, repeat: Infinity, ease: "easeInOut", delay: 1 }}
                />
              </div>
            </div>

            <div className="mt-8 flex flex-wrap justify-center gap-2">
              {["GDPR", "CCPA", "SOC 2 Type II", "AES-256"].map((badge) => (
                <span
                  key={badge}
                  className="text-xs px-3 py-1.5 rounded-full border border-[#f6a50d]/20 text-[#f6a50d] bg-[#f6a50d]/5"
                  style={{ fontFamily: "'Inter', sans-serif", fontWeight: 500 }}
                >
                  {badge}
                </span>
              ))}
            </div>
          </motion.div>

          {/* Right - Grid */}
          <div ref={gridRef} className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-5">
            {privacyPoints.map((point, i) => {
              const Icon = point.icon;
              return (
                <motion.div
                  key={point.title}
                  initial={{ opacity: 0, y: 30 }}
                  whileInView={{ opacity: 1, y: 0 }}
                  viewport={{ once: true }}
                  transition={{ duration: 0.5, delay: i * 0.08 }}
                  whileHover={{ y: -4, transition: { duration: 0.2 } }}
                  className="privacy-card group relative bg-gradient-to-b from-[#111] to-[#0a0a0a] border border-[#1f1f1f] rounded-2xl p-6 hover:border-[#f6a50d]/30 transition-all duration-500 overflow-hidden"
                >
                  <motion.div
                    className="w-10 h-10 rounded-xl flex items-center justify-center mb-3"
                    style={{ background: "rgba(245,158,11,0.1)" }}
                    whileHover={{ scale: 1.1, rotate: 5 }}
                    transition={{ type: "spring", stiffness: 400 }}
                  >
                    <Icon size={18} className="text-[#f6a50d]" />
                  </motion.div>
                  <h4
                    className="text-white mb-1.5"
                    style={{
                      fontFamily: "'Syne', sans-serif",
                      fontWeight: 600,
                      fontSize: "0.95rem",
                    }}
                  >
                    {point.title}
                  </h4>
                  <p
                    className="text-[#4b5563] leading-relaxed"
                    style={{ fontFamily: "'Inter', sans-serif", fontSize: "0.85rem" }}
                  >
                    {point.description}
                  </p>
                </motion.div>
              );
            })}
          </div>
        </div>
      </div>
    </section>
  );
}