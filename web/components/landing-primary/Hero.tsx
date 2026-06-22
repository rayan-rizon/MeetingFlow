"use client";

import Link from "next/link";
import Image from "next/image";
import { motion, useScroll, useTransform } from "framer-motion";
import { ArrowRight, Mic, Sparkles, Star, Zap } from "lucide-react";
import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { appConfig } from "@/lib/config";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

const BRAND = "#fed104";

function AppleIcon({ size = 18, className = "" }: { size?: number; className?: string }) {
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

export function Hero() {
  const ref = useRef<HTMLDivElement>(null);
  const glowRef = useRef<HTMLDivElement>(null);
  const mockupRef = useRef<HTMLDivElement>(null);
  const reducedMotion = useReducedMotion();
  
  const { scrollYProgress } = useScroll({ target: ref, offset: ["start start", "end start"] });
  const mockupY = useTransform(scrollYProgress, [0, 1], [0, 80]);

  // GSAP parallax for background glows
  useEffect(() => {
    if (typeof window === "undefined" || reducedMotion || !glowRef.current) return;

    const glows = glowRef.current.querySelectorAll(".parallax-glow");
    
    const tweens = Array.from(glows).map((glow, index) => {
      const speed = 0.3 + index * 0.15;
      return gsap.to(glow, {
        y: `${speed * 100}px`,
        ease: "none",
        scrollTrigger: {
          trigger: ref.current,
          start: "top top",
          end: "bottom top",
          scrub: speed,
        },
      });
    });

    return () => {
      tweens.forEach((tween) => tween.kill());
    };
  }, [reducedMotion]);

  // GSAP mockup entrance
  useEffect(() => {
    if (typeof window === "undefined" || reducedMotion || !mockupRef.current) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(
        mockupRef.current,
        { opacity: 0, y: 60, scale: 0.95 },
        {
          opacity: 1,
          y: 0,
          scale: 1,
          duration: 1,
          delay: 0.8,
          ease: "power3.out",
        }
      );
    }, ref);

    return () => ctx.revert();
  }, [reducedMotion]);

  const primaryDownloadHref =
    appConfig.downloads.mac !== "#"
      ? appConfig.downloads.mac
      : appConfig.downloads.windows !== "#"
        ? appConfig.downloads.windows
        : "/dashboard";
  const isExternalDownload = primaryDownloadHref.startsWith("http");

  return (
    <section
      ref={ref}
      className="relative min-h-screen flex flex-col items-center justify-center overflow-hidden bg-[#080808] will-change-transform"
      style={{ paddingTop: "48px", paddingBottom: "80px" }}
    >
      {/* ── Layered background glows with GSAP parallax ───────────────── */}
      <div ref={glowRef} className="pointer-events-none absolute inset-0 overflow-hidden">
        {/* Primary amber radial */}
        <div
          className="parallax-glow absolute left-1/2 -translate-x-1/2 rounded-full will-change-transform"
          style={{
            top: "-180px",
            width: "900px",
            height: "560px",
            background: `radial-gradient(ellipse at center, ${BRAND}28 0%, transparent 68%)`,
            filter: "blur(2px)",
          }}
        />
        {/* Secondary warm right */}
        <div
          className="parallax-glow absolute will-change-transform"
          style={{
            top: "10%",
            right: "-10%",
            width: "600px",
            height: "500px",
            background: "radial-gradient(ellipse, rgba(255,140,0,0.07) 0%, transparent 65%)",
            filter: "blur(60px)",
          }}
        />
        {/* Subtle dot grid */}
        <div
          className="absolute inset-0 opacity-30"
          style={{
            backgroundImage: `radial-gradient(circle at 1px 1px, ${BRAND}18 1px, transparent 0)`,
            backgroundSize: "36px 36px",
          }}
        />
        {/* Bottom gradient fade */}
        <div
          className="absolute bottom-0 left-0 right-0 h-48"
          style={{ background: "linear-gradient(to top, #080808, transparent)" }}
        />
      </div>

      <div 
        className="relative z-10 max-w-7xl mx-auto px-6 w-full"
      >
        <div className="flex flex-col items-center text-center">
          {/* Badge */}
          <motion.div
            initial={{ opacity: 0, y: 16 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.15, duration: 0.6, ease: [0.22, 1, 0.36, 1] }}
            className="mb-7"
          >
            <SectionBadge>AI-Powered Real-Time Meeting Assistant</SectionBadge>
          </motion.div>

          {/* Headline */}
          <motion.h1
            initial={{ opacity: 0, y: 28 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.28, duration: 0.75, ease: [0.22, 1, 0.36, 1] }}
            className="text-white mb-6"
            style={{
              fontWeight: 700,
              fontSize: "clamp(2.8rem, 7vw, 5rem)",
              lineHeight: 1.1,
              letterSpacing: "-0.02em",
              fontFamily: "var(--font-display)",
            }}
          >
            Never Miss a Beat
            <br />
            <span
              style={{
                background: "linear-gradient(135deg, #fff5b8 0%, #fed104 50%, #c69400 100%)",
                WebkitBackgroundClip: "text",
                WebkitTextFillColor: "transparent",
                backgroundClip: "text",
              }}
            >
              In Any Meeting
            </span>
          </motion.h1>

          {/* Subheadline */}
          <motion.p
            initial={{ opacity: 0, y: 24 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.42, duration: 0.7, ease: [0.22, 1, 0.36, 1] }}
            className="text-[#9ca3af] max-w-2xl mx-auto mb-10"
            style={{ fontSize: "clamp(0.95rem, 2vw, 1.1rem)", lineHeight: 1.65, letterSpacing: "0.005em" }}
          >
            MeetingFlow listens, transcribes, and crafts AI-powered responses in real time —
            tailored to your professional profile. Win your next interview, pitch, or board presentation.
          </motion.p>

          {/* CTA group */}
          <motion.div
            initial={{ opacity: 0, y: 24 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.56, duration: 0.7, ease: [0.22, 1, 0.36, 1] }}
            className="flex flex-col sm:flex-row items-center justify-center gap-4 mb-6"
          >
            {/* Primary download button */}
            <a
              href={primaryDownloadHref}
              target={isExternalDownload ? "_blank" : undefined}
              rel={isExternalDownload ? "noreferrer" : undefined}
              className="group relative flex items-center gap-3 rounded-full text-[#1a0f00] overflow-hidden transition-all duration-300 hover:scale-[1.03] hover:shadow-[0_16px_48px_rgba(254,209,4,0.45)] active:scale-[0.97]"
              style={{
                background: `linear-gradient(135deg, ${BRAND} 0%, #c69400 100%)`,
                fontWeight: 700,
                fontSize: "0.925rem",
                padding: "14px 20px",
                letterSpacing: "-0.01em",
                boxShadow: `0 8px 32px rgba(254,209,4,0.32)`,
              }}
            >
              {/* Sheen on hover */}
              <div className="absolute inset-0 bg-gradient-to-r from-white/0 via-white/20 to-white/0 -translate-x-full group-hover:translate-x-full transition-transform duration-700" />
              <AppleIcon size={18} className="relative z-10 shrink-0" />
              <span className="relative z-10">Download for macOS</span>
              <ArrowRight size={15} className="relative z-10 transition-transform duration-300 group-hover:translate-x-1" />
              <span className="relative z-10 ml-1 rounded-full bg-black/15 px-2 py-0.5 text-xs font-semibold">Free</span>
            </a>

            {/* Secondary "Watch Demo" */}
            <Link
              href="#live-demo"
              className="group flex items-center gap-3 rounded-full border border-white/10 bg-white/[0.04] px-6 py-[14px] text-sm font-semibold text-white/90 transition-all duration-300 hover:border-white/20 hover:bg-white/[0.08] hover:shadow-[0_4px_20px_rgba(255,255,255,0.04)]"
            >
              <span
                className="flex h-7 w-7 items-center justify-center rounded-full transition-colors duration-300 group-hover:bg-white/10"
                style={{ background: "rgba(255,255,255,0.06)" }}
              >
                <span className="w-0 h-0 border-t-[5px] border-t-transparent border-b-[5px] border-b-transparent border-l-[9px] ml-0.5" style={{ borderLeftColor: BRAND }} />
              </span>
              Watch Demo
            </Link>
          </motion.div>

          {/* Social proof strip */}
          <motion.div
            initial={{ opacity: 0, y: 10 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ delay: 0.72, duration: 0.6 }}
            className="inline-flex items-center gap-3.5 px-4 py-2 rounded-full bg-[#111111]/60 border border-white/[0.06] backdrop-blur-md shadow-[0_8px_32px_rgba(0,0,0,0.4)] mb-6 select-none"
          >
            {/* Avatars */}
            <div className="flex -space-x-2">
              {[
                { src: "https://images.unsplash.com/photo-1494790108377-be9c29b29330?w=64&h=64&fit=crop", alt: "User 1" },
                { src: "https://images.unsplash.com/photo-1507003211169-0a1dd7228f2d?w=64&h=64&fit=crop", alt: "User 2" },
                { src: "https://images.unsplash.com/photo-1573496359142-b8d87734a5a2?w=64&h=64&fit=crop", alt: "User 3" },
                { src: "https://images.unsplash.com/photo-1500648767791-00dcc994a43e?w=64&h=64&fit=crop", alt: "User 4" },
              ].map((user, i) => (
                <div key={i} className="relative w-8 h-8 rounded-full border border-black/80 shadow-md hover:scale-110 hover:z-10 transition-transform duration-300 overflow-hidden">
                  <Image
                    src={user.src}
                    alt={user.alt}
                    fill
                    sizes="32px"
                    className="object-cover"
                    priority={i < 2}
                  />
                </div>
              ))}
            </div>

            {/* Divider */}
            <div className="h-4 w-px bg-white/10" />

            {/* Rating details */}
            <div className="flex flex-col items-start leading-tight">
              <div className="flex items-center gap-1">
                <span className="text-xs font-bold text-white">4.9</span>
                <div className="flex items-center">
                  {Array.from({ length: 5 }).map((_, i) => (
                    <Star key={i} size={10} className="fill-[#fed104] text-[#fed104]" />
                  ))}
                </div>
              </div>
              <span className="text-[10px] text-zinc-500 font-medium">
                Trusted by <span className="text-zinc-300 font-semibold">2,400+</span> professionals
              </span>
            </div>

            {/* Divider */}
            <div className="hidden sm:block h-4 w-px bg-white/10" />

            {/* Active sessions */}
            <div className="hidden sm:flex items-center gap-2">
              <span className="relative flex h-1.5 w-1.5">
                <span className="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-75"></span>
                <span className="relative inline-flex rounded-full h-1.5 w-1.5 bg-emerald-500"></span>
              </span>
              <span className="text-xs font-medium text-zinc-400">
                <span className="text-white font-semibold">1,240</span> active sessions today
              </span>
            </div>
          </motion.div>
        </div>

        {/* ── App mockup with GSAP + Framer ───────────────────────── */}
        <div
          ref={mockupRef}
          style={{ maxWidth: "1020px" }}
          className="relative mx-auto mt-4 will-change-transform"
        >
          <motion.div
            style={{ y: mockupY }}
            className="relative"
          >
          {/* Bottom glow */}
          <div
            className="absolute -bottom-12 left-1/2 -translate-x-1/2 w-3/4 h-36 opacity-40"
            style={{ background: `linear-gradient(90deg, ${BRAND}, #c69400)`, filter: "blur(72px)" }}
          />
          {/* Center radial glow */}
          <div
            className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-full h-full opacity-15"
            style={{ background: `radial-gradient(circle, ${BRAND}60 0%, transparent 60%)`, filter: "blur(100px)" }}
          />

          {/* macOS window chrome */}
          <div
            className="relative rounded-[18px] overflow-hidden border border-white/[0.07]"
            style={{
              background: "rgba(12,12,12,0.9)",
              backdropFilter: "blur(24px)",
              boxShadow: `0 48px 140px rgba(0,0,0,0.85), 0 0 0 1px ${BRAND}22`,
            }}
          >
            {/* Title bar */}
            <div className="bg-[#141414] px-5 py-3.5 flex items-center gap-3 border-b border-white/[0.06]">
              <div className="flex gap-2">
                <div className="w-3 h-3 rounded-full bg-[#ff5f57]" />
                <div className="w-3 h-3 rounded-full bg-[#febc2e]" />
                <div className="w-3 h-3 rounded-full bg-[#28c840]" />
              </div>
              <div className="flex-1 flex justify-center">
                <div
                  className="flex items-center gap-2 rounded-lg px-4 py-1.5 border border-white/[0.08]"
                  style={{ background: "rgba(255,255,255,0.04)" }}
                >
                  <div
                    className="w-2 h-2 rounded-full animate-pulse"
                    style={{ background: BRAND, boxShadow: `0 0 8px ${BRAND}` }}
                  />
                  <span className="text-[#9ca3af] text-xs font-medium tracking-wide">
                    MeetingFlow • Listening...
                  </span>
                </div>
              </div>
              <div className="flex items-center gap-1.5 rounded-full px-3 py-1 border" style={{ borderColor: `${BRAND}30`, background: `${BRAND}0f` }}>
                <Zap size={10} style={{ color: BRAND }} />
                <span className="text-xs font-semibold" style={{ color: BRAND }}>Live</span>
              </div>
            </div>

            {/* App interior */}
            <div className="p-5 flex gap-5" style={{ minHeight: "360px" }}>
              {/* Left — transcript */}
              <div
                className="flex-1 rounded-2xl p-5 border border-white/[0.06]"
                style={{ background: "linear-gradient(160deg, #0f1010, #080808)" }}
              >
                <div className="flex items-center justify-between mb-5">
                  <div className="flex items-center gap-2">
                    <Mic size={14} style={{ color: BRAND }} />
                    <span
                      className="text-xs uppercase tracking-[0.16em] font-bold"
                      style={{ color: BRAND }}
                    >
                      Live Transcript
                    </span>
                  </div>
                  <span className="text-[#4b5563] text-xs font-mono">04:12</span>
                </div>
                <div className="space-y-4">
                  {[
                    { speaker: "Interviewer", text: "Can you walk me through your experience with system design?", time: "02:14", isUser: false },
                    { speaker: "You", text: "Absolutely. In my last role at Acme Corp...", time: "02:18", isUser: true },
                    { speaker: "Interviewer", text: "How did you handle scalability challenges specifically?", time: "02:45", isUser: false },
                  ].map((msg, i) => (
                    <motion.div
                      key={i}
                      initial={{ opacity: 0, x: msg.isUser ? 10 : -10 }}
                      animate={{ opacity: 1, x: 0 }}
                      transition={{ delay: 1 + i * 0.22 }}
                      className={`flex flex-col gap-1 ${msg.isUser ? "items-end" : "items-start"}`}
                    >
                      <span className="text-[#4b5563] text-[10px] font-semibold tracking-widest uppercase">
                        {msg.speaker} · {msg.time}
                      </span>
                      <div
                        className="rounded-xl px-4 py-3 max-w-[88%] text-sm text-[#d1d5db]"
                        style={{
                          background: msg.isUser
                            ? `linear-gradient(135deg, ${BRAND}18, ${BRAND}08)`
                            : "rgba(255,255,255,0.04)",
                          border: msg.isUser ? `1px solid ${BRAND}28` : "1px solid rgba(255,255,255,0.06)",
                          lineHeight: 1.6,
                        }}
                      >
                        {msg.text}
                      </div>
                    </motion.div>
                  ))}
                  {/* Typing dots */}
                  <div className="flex items-center gap-2 mt-3">
                    <div className="flex gap-1">
                      {[0, 1, 2].map((i) => (
                        <div
                          key={i}
                          className="w-1.5 h-1.5 rounded-full"
                          style={{ background: BRAND, animation: `bounce 1.1s ease-in-out infinite ${i * 0.18}s` }}
                        />
                      ))}
                    </div>
                    <span className="text-[#4b5563] text-xs">Transcribing…</span>
                  </div>
                </div>
              </div>

              {/* Right — AI panel */}
              <div
                className="w-[300px] rounded-2xl p-5 flex flex-col relative overflow-hidden border"
                style={{
                  background: "linear-gradient(160deg, #111213, #0a0a0a)",
                  borderColor: `${BRAND}35`,
                  boxShadow: `0 0 40px ${BRAND}0a`,
                }}
              >
                {/* Top accent bar */}
                <div
                  className="absolute top-0 left-0 right-0 h-[2px]"
                  style={{ background: `linear-gradient(90deg, ${BRAND}, #c69400)` }}
                />
                <div className="flex items-center justify-between mb-5 mt-1">
                  <div className="flex items-center gap-2">
                    <div
                      className="w-6 h-6 rounded-lg flex items-center justify-center"
                      style={{ background: `linear-gradient(135deg, ${BRAND}, #c69400)`, boxShadow: `0 4px 12px ${BRAND}40` }}
                    >
                      <Sparkles size={12} className="text-[#1a0f00]" />
                    </div>
                    <span className="text-white text-sm font-bold">AI Suggestion</span>
                  </div>
                  <div className="flex items-center gap-1.5 rounded-full px-2.5 py-1 border border-white/[0.08] bg-white/[0.03]">
                    <Zap size={9} style={{ color: BRAND }} />
                    <span className="text-[#9ca3af] text-[10px] font-semibold">2.1s</span>
                  </div>
                </div>

                <motion.p
                  initial={{ opacity: 0 }}
                  animate={{ opacity: 1 }}
                  transition={{ delay: 2, duration: 1 }}
                  className="text-[#e5e7eb] text-sm leading-relaxed flex-1"
                >
                  &ldquo;At Acme Corp, I designed a microservices architecture serving 50M+ requests/day. We
                  implemented horizontal pod autoscaling and Redis caching to handle 10× traffic spikes —
                  achieving 99.97% uptime.&rdquo;
                </motion.p>

                <motion.div
                  initial={{ opacity: 0, y: 8 }}
                  animate={{ opacity: 1, y: 0 }}
                  transition={{ delay: 2.6, duration: 0.5 }}
                  className="mt-4 rounded-xl p-3 flex gap-3 border"
                  style={{ background: `${BRAND}08`, borderColor: `${BRAND}18` }}
                >
                  <span className="text-base">💡</span>
                  <p className="text-[#9ca3af] text-xs leading-relaxed">
                    Mention the monolith migration — reduced AWS bill by 30%.
                  </p>
                </motion.div>

                <div className="flex gap-2.5 mt-4">
                  <button
                    className="flex-1 py-2 rounded-xl text-xs font-semibold border border-white/[0.08] text-[#9ca3af] hover:text-white hover:border-white/20 transition-colors"
                  >
                    Regenerate
                  </button>
                  <button
                    className="flex-1 py-2 rounded-xl text-xs font-bold text-[#1a0f00] transition-all hover:shadow-lg"
                    style={{
                      background: `linear-gradient(135deg, ${BRAND}, #c69400)`,
                      boxShadow: `0 4px 16px ${BRAND}30`,
                    }}
                  >
                    Copy Script
                  </button>
                </div>
              </div>
            </div>

            {/* Status bar */}
            <div className="px-5 py-2.5 flex items-center justify-between border-t border-white/[0.05]" style={{ background: "rgba(8,8,8,0.9)" }}>
              <div className="flex items-center gap-4">
                <div className="flex items-center gap-1.5">
                  <div className="w-2 h-2 rounded-full bg-green-400 shadow-[0_0_6px_rgba(74,222,128,0.7)]" />
                  <span className="text-[#6b7280] text-xs font-medium">Gemini Pro 1.5</span>
                </div>
                <span className="text-[#6b7280] text-xs">🌐 EN</span>
              </div>
              <div className="flex items-center gap-2 rounded-full px-3 py-1 border" style={{ borderColor: `${BRAND}28`, background: `${BRAND}0d` }}>
                <span className="text-xs font-bold" style={{ color: BRAND }}>⚡ 1,240 sessions</span>
              </div>
            </div>
          </div>
        </motion.div>
      </div>
      </div>

      <style>{`
        @keyframes bounce {
          0%, 60%, 100% { transform: translateY(0); }
          30% { transform: translateY(-5px); }
        }
      `}</style>
    </section>
  );
}