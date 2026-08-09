"use client";

import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import {
  AudioLines,
  BarChart3,
  Briefcase,
  CreditCard,
  Cpu,
  Ear,
  EyeOff,
  FileText,
  Gauge,
  ShieldCheck,
  Target,
  UserRound,
} from "lucide-react";
import { SectionBadge } from "./SectionBadge";
import { useReducedMotion } from "@/hooks/useReducedMotion";

const BRAND = "#f6a50d";

gsap.registerPlugin(ScrollTrigger);

/** Mini settings row, mirroring the desktop app's Audio & Models pane. */
function SettingRow({
  icon: Icon,
  label,
  sub,
  value,
  accent,
}: {
  icon: typeof Cpu;
  label: string;
  sub?: string;
  value: string;
  accent?: boolean;
}) {
  return (
    <div className="flex items-center justify-between gap-3 rounded-xl border border-white/[0.05] bg-white/[0.03] px-3.5 py-3">
      <div className="flex min-w-0 items-center gap-2.5">
        <span
          className="flex h-7 w-7 shrink-0 items-center justify-center rounded-lg"
          style={{ background: accent ? `${BRAND}1a` : "rgba(255,255,255,0.06)" }}
        >
          <Icon size={13} style={{ color: accent ? BRAND : "#9ca3af" }} />
        </span>
        <div className="min-w-0">
          <p className="truncate text-xs font-semibold text-white">{label}</p>
          {sub && <p className="truncate text-[10px] text-[#6b7280]">{sub}</p>}
        </div>
      </div>
      <span className="shrink-0 rounded-lg border border-white/[0.08] bg-white/[0.05] px-2.5 py-1 text-[10px] font-semibold text-[#d1d5db]">
        {value}
      </span>
    </div>
  );
}

function ContextChip({ icon: Icon, label }: { icon: typeof FileText; label: string }) {
  return (
    <span className="flex items-center gap-1.5 rounded-full border border-white/10 bg-white/[0.04] px-3 py-1.5 text-[11px] font-semibold text-[#cbd5e1]">
      <Icon size={11} style={{ color: BRAND }} />
      {label}
    </span>
  );
}

export function FeatureShowcase() {
  const sectionRef = useRef<HTMLElement>(null);
  const reducedMotion = useReducedMotion();

  // GSAP ScrollTrigger reveals + parallax glow
  useEffect(() => {
    if (typeof window === "undefined" || reducedMotion || !sectionRef.current) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(
        ".showcase-card",
        { opacity: 0, y: 48 },
        {
          opacity: 1,
          y: 0,
          duration: 0.7,
          stagger: 0.12,
          ease: "power3.out",
          scrollTrigger: {
            trigger: ".showcase-grid",
            start: "top 80%",
          },
        }
      );

      gsap.to(".showcase-glow", {
        y: -80,
        ease: "none",
        scrollTrigger: {
          trigger: sectionRef.current,
          start: "top bottom",
          end: "bottom top",
          scrub: 0.6,
        },
      });
    }, sectionRef);

    return () => ctx.revert();
  }, [reducedMotion]);

  return (
    <section
      ref={sectionRef}
      id="software"
      aria-label="MeetingFlow product features"
      className="relative scroll-mt-28 overflow-hidden bg-[#0a0a0a] px-4 py-16 sm:px-6 md:py-20"
    >
      {/* Parallax background glow */}
      <div
        className="showcase-glow pointer-events-none absolute left-1/2 top-1/3 h-[480px] w-[720px] max-w-full -translate-x-1/2 rounded-full opacity-[0.07]"
        style={{ background: `radial-gradient(ellipse, ${BRAND}, transparent 65%)`, filter: "blur(80px)" }}
      />

      <div className="relative z-10 mx-auto max-w-7xl">
        <div className="mb-12 text-center md:mb-16">
          <div className="mb-4 flex justify-center">
            <SectionBadge>Beyond The Transcript</SectionBadge>
          </div>
          <h2
            className="text-white"
            style={{
              fontFamily: "var(--font-display)",
              fontWeight: 800,
              fontSize: "clamp(1.9rem, 4vw, 3rem)",
              lineHeight: 1.15,
              letterSpacing: "-0.02em",
            }}
          >
            A complete AI meeting copilot,
            <br className="hidden sm:block" />{" "}
            <span
              style={{
                background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              tuned to how you work
            </span>
          </h2>
          <p
            className="mx-auto mt-4 max-w-xl text-[#6b7280]"
            style={{ fontSize: "1rem", lineHeight: 1.7 }}
          >
            On-device speech recognition, personalized context, stealth privacy, and a web dashboard
            for billing and usage — everything around the transcript, engineered with the same care.
          </p>
        </div>

        <div className="showcase-grid grid grid-cols-1 gap-4 md:grid-cols-2 lg:grid-cols-3">
          {/* Card 1 — Engine settings (wide) */}
          <div className="showcase-card rounded-[1.75rem] border border-white/[0.06] bg-gradient-to-b from-[#121316] to-[#0a0b0d] p-6 sm:p-7 lg:col-span-2">
            <div className="flex flex-col gap-6 md:flex-row md:items-center">
              <div className="flex-1">
                <div
                  className="mb-4 flex h-11 w-11 items-center justify-center rounded-2xl border"
                  style={{ background: `${BRAND}14`, borderColor: `${BRAND}35` }}
                >
                  <Cpu size={20} style={{ color: BRAND }} />
                </div>
                <h3 className="mb-2 text-xl font-bold text-white" style={{ fontFamily: "var(--font-display)" }}>
                  Choose your speech &amp; AI engines
                </h3>
                <p className="text-sm leading-relaxed text-[#9ca3af]">
                  Run Whisper transcription on-device for privacy, or deliberately switch to a cloud
                  speech provider. DeepSeek Flash handles low-latency coaching, with Gemini as fallback.
                </p>
              </div>
              {/* Settings replica — mirrors the real app's Audio & Models pane */}
              <div className="w-full space-y-2 md:w-[46%]">
                <SettingRow icon={Ear} label="Speech Engine" sub="Runs entirely on your device" value="Local Whisper" accent />
                <SettingRow icon={Gauge} label="Whisper Model" sub="Local speech recognition" value="base.en" />
                <SettingRow icon={Cpu} label="Inference Model" sub="Streaming · compatibility fallback" value="DeepSeek V4 Flash" accent />
                <SettingRow icon={AudioLines} label="System Audio" sub="Zoom / Meet / Teams" value="On" />
              </div>
            </div>
          </div>

          {/* Card 2 — Personalized context */}
          <div className="showcase-card rounded-[1.75rem] border border-white/[0.06] bg-gradient-to-b from-[#121316] to-[#0a0b0d] p-6 sm:p-7">
            <div
              className="mb-4 flex h-11 w-11 items-center justify-center rounded-2xl border"
              style={{ background: "rgba(139,92,246,0.1)", borderColor: "rgba(139,92,246,0.3)" }}
            >
              <UserRound size={20} className="text-[#a78bfa]" />
            </div>
            <h3 className="mb-2 text-xl font-bold text-white" style={{ fontFamily: "var(--font-display)" }}>
              Answers grounded in your story
            </h3>
            <p className="mb-5 text-sm leading-relaxed text-[#9ca3af]">
              Load your resume, target role, and job description into a profile. Every AI suggestion
              cites your real experience — never a generic template.
            </p>
            <div className="flex flex-wrap gap-2">
              <ContextChip icon={FileText} label="Resume.pdf" />
              <ContextChip icon={Briefcase} label="Senior PM @ Acme" />
              <ContextChip icon={Target} label="Job description" />
              <ContextChip icon={UserRound} label="Default Profile" />
            </div>
          </div>

          {/* Card 3 — Stealth privacy */}
          <div className="showcase-card rounded-[1.75rem] border border-white/[0.06] bg-gradient-to-b from-[#121316] to-[#0a0b0d] p-6 sm:p-7">
            <div
              className="mb-4 flex h-11 w-11 items-center justify-center rounded-2xl border"
              style={{ background: "rgba(16,185,129,0.1)", borderColor: "rgba(16,185,129,0.3)" }}
            >
              <EyeOff size={20} className="text-[#34d399]" />
            </div>
            <h3 className="mb-2 text-xl font-bold text-white" style={{ fontFamily: "var(--font-display)" }}>
              Invisible in screen shares
            </h3>
            <p className="mb-5 text-sm leading-relaxed text-[#9ca3af]">
              Stealth mode keeps the overlay out of supported screen captures. Local transcription keeps
              audio on-device; cloud modes clearly disclose provider processing before you enable them.
            </p>
            <div className="flex items-center gap-3 rounded-xl border border-emerald-500/20 bg-emerald-500/[0.05] px-4 py-3">
              <ShieldCheck size={16} className="shrink-0 text-emerald-400" />
              <p className="text-xs leading-relaxed text-[#9ca3af]">
                <span className="font-semibold text-emerald-300">Screen-capture shield active</span> — hidden
                from recordings and shares
              </p>
            </div>
          </div>

          {/* Card 4 — Web dashboard */}
          <div className="showcase-card rounded-[1.75rem] border border-white/[0.06] bg-gradient-to-b from-[#121316] to-[#0a0b0d] p-6 sm:p-7 md:col-span-2 lg:col-span-1">
            <div
              className="mb-4 flex h-11 w-11 items-center justify-center rounded-2xl border"
              style={{ background: "rgba(14,165,233,0.1)", borderColor: "rgba(14,165,233,0.3)" }}
            >
              <CreditCard size={20} className="text-[#38bdf8]" />
            </div>
            <h3 className="mb-2 text-xl font-bold text-white" style={{ fontFamily: "var(--font-display)" }}>
              Usage &amp; billing, always visible
            </h3>
            <p className="mb-5 text-sm leading-relaxed text-[#9ca3af]">
              The web dashboard tracks credits and runtime in real time, with Stripe-managed plans and
              desktop downloads in one place.
            </p>
            {/* Credits meter replica */}
            <div className="rounded-xl border border-white/[0.05] bg-white/[0.03] p-4">
              <div className="mb-2 flex items-center justify-between text-[11px] font-semibold">
                <span className="flex items-center gap-1.5 text-[#9ca3af]">
                  <BarChart3 size={11} style={{ color: BRAND }} />
                  AI credits this cycle
                </span>
                <span className="text-white">1,860 / 3,000</span>
              </div>
              <div className="h-2 overflow-hidden rounded-full bg-white/[0.06]">
                <div
                  className="h-full rounded-full"
                  style={{ width: "62%", background: `linear-gradient(90deg, ${BRAND}, #ffb52e)` }}
                />
              </div>
              <p className="mt-2 text-[10px] text-[#6b7280]">Pro plan · renews May 3</p>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
