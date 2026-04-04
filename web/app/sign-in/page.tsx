"use client";

import { redirect } from "next/navigation";
import { ArrowRight, Laptop, Mic, Sparkles, Shield } from "lucide-react";
import { motion } from "framer-motion";
import { AuthForm } from "@/components/auth/auth-form";
import { Footer } from "@/components/landing-primary/Footer";
import { createClient } from "@/lib/supabase/client";

const BRAND = "#f6a50d";

const containerVariants = {
  hidden: { opacity: 0 },
  show: {
    opacity: 1,
    transition: {
      staggerChildren: 0.08,
      delayChildren: 0.1,
    },
  },
};

const itemVariants = {
  hidden: { opacity: 0, y: 16 },
  show: {
    opacity: 1,
    y: 0,
    transition: {
      duration: 0.5,
      ease: [0.22, 1, 0.36, 1] as const,
    },
  },
};

const cardVariants = {
  hidden: { opacity: 0, y: 20 },
  show: {
    opacity: 1,
    y: 0,
    transition: {
      duration: 0.5,
      ease: [0.22, 1, 0.36, 1] as const,
    },
  },
};

export default function SignInPage() {
  const highlights = [
    {
      icon: Mic,
      title: "Live Transcription",
      description: "Real-time speech-to-text, invisibly overlaid on any meeting.",
    },
    {
      icon: Sparkles,
      title: "AI-Powered Answers",
      description: "Context-aware responses generated for your profile in seconds.",
    },
    {
      icon: Shield,
      title: "100% Private",
      description: "Nothing is stored on our servers. Your audio never leaves your device.",
    },
    {
      icon: Laptop,
      title: "Native on macOS",
      description: "Runs natively. Screen capture shield keeps you invisible.",
    },
  ];

  return (
    <div className="min-h-screen bg-[#080808]">
      <main className="relative isolate min-h-screen overflow-hidden">
        {/* ── Background atmosphere ────────────────────────────── */}
        <div className="pointer-events-none absolute inset-0 -z-10">
          <div
            className="absolute left-1/2 -translate-x-1/2"
            style={{
              top: "-100px",
              width: "800px",
              height: "500px",
              background: `radial-gradient(ellipse at center, ${BRAND}20 0%, transparent 68%)`,
              filter: "blur(4px)",
            }}
          />
          <div
            className="absolute"
            style={{
              top: "20%",
              left: "-10%",
              width: "500px",
              height: "500px",
              background: "radial-gradient(ellipse, rgba(99,102,241,0.06) 0%, transparent 65%)",
              filter: "blur(60px)",
            }}
          />
          <div
            className="absolute inset-0 opacity-20"
            style={{
              backgroundImage: `radial-gradient(circle at 1px 1px, ${BRAND}18 1px, transparent 0)`,
              backgroundSize: "36px 36px",
            }}
          />
        </div>

        <div className="mx-auto grid max-w-6xl gap-16 px-6 pb-24 pt-32 md:px-10 md:pt-36 lg:grid-cols-[1fr_28rem] lg:items-center">
          {/* ── Left copy column ─────────────────────────────────── */}
          <motion.section
            variants={containerVariants}
            initial="hidden"
            animate="show"
            className="max-w-xl space-y-10"
          >
            {/* Eyebrow */}
            <motion.div variants={itemVariants}>
              <span
                className="inline-flex items-center gap-2 rounded-full border px-4 py-1.5 text-xs font-bold uppercase tracking-[0.22em]"
                style={{
                  color: BRAND,
                  borderColor: `${BRAND}30`,
                  background: `${BRAND}0c`,
                }}
              >
                <span className="w-1.5 h-1.5 rounded-full animate-pulse" style={{ background: BRAND }} />
                Meeting Flow
              </span>
            </motion.div>

            {/* Heading */}
            <motion.div variants={itemVariants} className="space-y-4">
              <h1
                className="text-white"
                style={{
                  fontFamily: "var(--font-display)",
                  fontWeight: 900,
                  fontSize: "clamp(2.4rem, 5vw, 3.6rem)",
                  lineHeight: 1.04,
                  letterSpacing: "-0.035em",
                }}
              >
                Your AI edge,
                <br />
                <span
                  style={{
                    background: `linear-gradient(135deg, ${BRAND} 0%, #fbbf24 50%, #d97706 100%)`,
                    WebkitBackgroundClip: "text",
                    WebkitTextFillColor: "transparent",
                    backgroundClip: "text",
                  }}
                >
                  every meeting.
                </span>
              </h1>
              <p
                className="text-[#9ca3af] leading-relaxed"
                style={{ fontSize: "clamp(0.9rem, 1.8vw, 1.05rem)", lineHeight: 1.65 }}
              >
                Sign in to sync your automated notes, manage integrations, and keep your
                meeting insights everywhere you work.
              </p>
            </motion.div>

            {/* Jump-back CTA pill */}
            <motion.div variants={itemVariants}>
              <a
                href="/dashboard"
                className="group inline-flex items-center gap-2.5 rounded-full border px-4 py-2.5 text-sm text-slate-300 transition-all hover:text-white"
                style={{
                  borderColor: `${BRAND}25`,
                  background: `${BRAND}07`,
                }}
              >
                <span
                  className="flex h-7 w-7 items-center justify-center rounded-full transition-all duration-300 group-hover:scale-110"
                  style={{ background: `${BRAND}15`, color: BRAND }}
                >
                  <ArrowRight className="h-3.5 w-3.5 transition-transform duration-300 group-hover:translate-x-0.5" />
                </span>
                Jump right back into your workspace
              </a>
            </motion.div>

            {/* Feature cards */}
            <motion.div variants={containerVariants} className="grid grid-cols-2 gap-3">
              {highlights.map(({ icon: Icon, title, description }) => (
                <motion.div
                  key={title}
                  variants={cardVariants}
                  className="group relative overflow-hidden rounded-2xl border border-white/[0.07] bg-white/[0.03] p-4 transition-all duration-500 hover:-translate-y-1 hover:border-white/[0.14] hover:bg-white/[0.06]"
                >
                  <div
                    className="absolute inset-x-0 top-0 h-px opacity-0 transition-opacity duration-300 group-hover:opacity-100"
                    style={{ background: `linear-gradient(90deg, transparent, ${BRAND}60, transparent)` }}
                  />
                  <div
                    className="mb-3 inline-flex h-9 w-9 items-center justify-center rounded-xl border transition-all duration-300 group-hover:scale-110"
                    style={{
                      borderColor: `${BRAND}28`,
                      background: `${BRAND}10`,
                      color: BRAND,
                    }}
                  >
                    <Icon className="h-4 w-4" />
                  </div>
                  <p className="text-sm font-semibold text-white/90 mb-1 transition-colors duration-300 group-hover:text-white">
                    {title}
                  </p>
                  <p className="text-xs leading-relaxed text-[#6b7280] group-hover:text-[#8b8f9a] transition-colors duration-300">
                    {description}
                  </p>
                </motion.div>
              ))}
            </motion.div>
          </motion.section>

          {/* ── Auth form column ──────────────────────────────────── */}
          <motion.div
            initial={{ opacity: 0, y: 20 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.5, delay: 0.2, ease: "easeOut" }}
          >
            <AuthForm />
          </motion.div>
        </div>
      </main>

      <Footer />
    </div>
  );
}
