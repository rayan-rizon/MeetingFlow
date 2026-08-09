"use client";

import { ArrowRight, Laptop, Mic, Sparkles, Shield } from "lucide-react";
import { AuthForm } from "@/components/auth/auth-form";
import { Footer } from "@/components/landing-primary/Footer";

const BRAND = "#f6a50d";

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
      title: "Privacy Controls",
      description: "Local transcription keeps audio on-device. Cloud transcription is used only when you select it.",
    },
    {
      icon: Laptop,
      title: "Native on macOS",
      description: "Runs natively. Screen capture shield keeps you invisible.",
    },
  ];

  return (
    <div className="min-h-screen bg-[#080808]">
      <main className="relative isolate min-h-[calc(100vh-72px)] flex flex-col justify-start overflow-hidden">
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

        <div className="w-full mx-auto grid max-w-6xl gap-16 px-6 pt-8 pb-20 md:px-10 md:pt-12 lg:grid-cols-[1fr_28rem] lg:items-stretch">
          {/* ── Left copy column ─────────────────────────────────── */}
          <section className="max-w-xl space-y-10">
            {/* Eyebrow */}
            <div>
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
            </div>

            {/* Heading */}
            <div className="space-y-4">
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
                    background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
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
            </div>

            {/* Jump-back CTA pill */}
            <div>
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
            </div>

            {/* Feature cards */}
            <div className="grid grid-cols-2 gap-3">
              {highlights.map(({ icon: Icon, title, description }) => (
                <div
                  key={title}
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
                </div>
              ))}
            </div>
          </section>

          {/* ── Auth form column ──────────────────────────────────── */}
          <div className="mt-4 lg:mt-0 h-full">
            <AuthForm />
          </div>
        </div>
      </main>

      <Footer />
    </div>
  );
}
