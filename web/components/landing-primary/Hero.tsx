"use client";

import Link from "next/link";
import Image from "next/image";
import { motion } from "framer-motion";
import {
  AlignLeft,
  ArrowRight,
  AudioLines,
  Camera,
  ChevronDown,
  ChevronRight,
  Copy,
  Eye,
  Lightbulb,
  Play,
  Plus,
  Search,
  Settings,
  Sparkles,
  Star,
  Trash2,
  User,
} from "lucide-react";
import { useEffect, useRef } from "react";
import gsap from "gsap";
import { ScrollTrigger } from "gsap/ScrollTrigger";
import { appConfig } from "@/lib/config";
import { useReducedMotion } from "@/hooks/useReducedMotion";
import { SectionBadge } from "./SectionBadge";

const BRAND = "#f6a50d";
gsap.registerPlugin(ScrollTrigger);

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

/** Small keyboard-key chip, matching the app's toolbar shortcut hints. */
function KeyChip({ children }: { children: string }) {
  return (
    <span className="flex h-5 min-w-5 items-center justify-center rounded-[5px] border border-white/10 bg-white/[0.08] px-1 text-[10px] font-semibold text-[#9ca3af]">
      {children}
    </span>
  );
}

/** Circular icon button, matching the app's overlay header controls. */
function OverlayIconButton({ icon: Icon, hideOnMobile = false }: { icon: typeof Eye; hideOnMobile?: boolean }) {
  return (
    <span
      className={`${hideOnMobile ? "hidden sm:flex" : "flex"} h-8 w-8 items-center justify-center rounded-full bg-white/[0.06] text-[#9ca3af] transition-colors hover:bg-white/10 hover:text-white`}
    >
      <Icon size={13} />
    </span>
  );
}

/** Quick-action chip from the app's AI response panel. */
function ActionChip({ icon: Icon, label }: { icon: typeof AlignLeft; label: string }) {
  return (
    <span className="flex items-center gap-1.5 rounded-full border border-white/10 bg-white/[0.04] px-3 py-1.5 text-[11px] font-semibold text-[#cbd5e1] transition-colors hover:border-white/20 hover:text-white">
      <Icon size={11} />
      {label}
    </span>
  );
}

export function Hero() {
  const ref = useRef<HTMLDivElement>(null);
  const glowRef = useRef<HTMLDivElement>(null);
  const mockupRef = useRef<HTMLDivElement>(null);
  const reducedMotion = useReducedMotion();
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
                background: "linear-gradient(135deg, #ffd9a0 0%, #f6a50d 50%, #c47f06 100%)",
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
            The real-time AI meeting assistant for macOS. MeetingFlow listens, transcribes live, and
            crafts answers tailored to your resume and role — so you win your next interview, sales
            call, pitch, or board presentation.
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
              className="group relative flex items-center gap-3 rounded-full text-[#1a0f00] overflow-hidden transition-all duration-300 hover:scale-[1.03] hover:shadow-[0_16px_48px_rgba(246,165,13,0.45)] active:scale-[0.97]"
              style={{
                background: `linear-gradient(135deg, ${BRAND} 0%, #c47f06 100%)`,
                fontWeight: 700,
                fontSize: "0.925rem",
                padding: "14px 20px",
                letterSpacing: "-0.01em",
                boxShadow: `0 8px 32px rgba(246,165,13,0.32)`,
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
                    <Star key={i} size={10} className="fill-[#f6a50d] text-[#f6a50d]" />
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

        {/* ── App replica: floating pill toolbar + live overlay ─────────── */}
        <div
          ref={mockupRef}
          style={{ maxWidth: "1020px" }}
          className="relative mx-auto mt-6 will-change-transform"
        >
          <motion.div className="relative">
            {/* Bottom glow */}
            <div
              className="absolute -bottom-12 left-1/2 -translate-x-1/2 w-3/4 h-36 opacity-40"
              style={{ background: `linear-gradient(90deg, ${BRAND}, #c47f06)`, filter: "blur(72px)" }}
            />
            {/* Center radial glow */}
            <div
              className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-full h-full opacity-15"
              style={{ background: `radial-gradient(circle, ${BRAND}60 0%, transparent 60%)`, filter: "blur(100px)" }}
            />

            {/* Floating pill toolbar — 1:1 with the desktop app */}
            <div
              className="relative z-10 mx-auto mb-4 flex w-fit max-w-full items-center gap-2 overflow-x-auto rounded-full border border-white/[0.08] px-2.5 py-2"
              style={{
                background: "rgba(26,24,22,0.92)",
                backdropFilter: "blur(24px)",
                boxShadow: "0 24px 80px rgba(0,0,0,0.6), inset 0 1px 0 rgba(255,255,255,0.06)",
              }}
            >
              {/* App logo dot */}
              <div
                className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
                style={{ background: BRAND, boxShadow: `0 0 18px ${BRAND}66` }}
              >
                <AudioLines size={16} className="text-black/80" strokeWidth={2.75} />
              </div>

              {/* Start Meeting */}
              <div
                className="flex shrink-0 items-center gap-2.5 rounded-full py-2 pl-3 pr-5"
                style={{
                  background: `linear-gradient(180deg, #ffb52e, ${BRAND})`,
                  boxShadow: `0 0 24px ${BRAND}55`,
                }}
              >
                <span className="flex h-5 w-5 items-center justify-center rounded-full bg-black/85">
                  <Play size={9} className="ml-px fill-white text-white" />
                </span>
                <span className="text-sm font-bold text-white" style={{ textShadow: "0 1px 2px rgba(0,0,0,0.25)" }}>
                  Start Meeting
                </span>
              </div>

              {/* New Session */}
              <div className="hidden shrink-0 items-center gap-2.5 rounded-full border border-white/[0.06] bg-white/[0.05] py-2 pl-3 pr-3 sm:flex">
                <span className="flex h-5 w-5 items-center justify-center rounded-full bg-white/90">
                  <Plus size={11} className="text-black" strokeWidth={3} />
                </span>
                <span className="text-sm font-bold text-white">New Session</span>
                <span className="flex items-center gap-1">
                  <KeyChip>⌘</KeyChip>
                  <KeyChip>N</KeyChip>
                </span>
              </div>

              {/* Show/Hide */}
              <div className="hidden shrink-0 items-center gap-2.5 rounded-full border border-white/[0.06] bg-white/[0.05] py-2 pl-3.5 pr-3 md:flex">
                <span className="text-sm font-bold text-white">Show/Hide</span>
                <span className="flex items-center gap-1">
                  <KeyChip>⌥</KeyChip>
                  <KeyChip>Space</KeyChip>
                </span>
              </div>

              {/* Default Profile */}
              <div className="hidden shrink-0 items-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.05] px-3.5 py-2 lg:flex">
                <span className="flex h-5 w-5 items-center justify-center rounded-full bg-white/15">
                  <User size={11} className="text-white" />
                </span>
                <span className="text-sm font-bold text-white">Default Profile</span>
                <ChevronDown size={13} className="text-[#9ca3af]" />
              </div>

              <Settings size={16} className="mx-1 hidden shrink-0 text-[#9ca3af] sm:block" />
              <ChevronRight size={15} className="mr-1 shrink-0 text-[#9ca3af]" />
            </div>

            {/* Live overlay panel — transcript + AI response, as in the app */}
            <div
              className="relative rounded-[20px] overflow-hidden border border-white/[0.07]"
              style={{
                background: "rgba(12,12,13,0.92)",
                backdropFilter: "blur(24px)",
                boxShadow: `0 48px 140px rgba(0,0,0,0.85), 0 0 0 1px ${BRAND}22`,
              }}
            >
              {/* Overlay header */}
              <div className="flex items-center justify-between border-b border-white/[0.05] px-5 py-3">
                <div className="flex items-center gap-2.5">
                  <span className="relative flex h-2.5 w-2.5">
                    <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-emerald-400 opacity-60" />
                    <span className="relative inline-flex h-2.5 w-2.5 rounded-full bg-emerald-400 shadow-[0_0_10px_rgba(52,211,153,0.9)]" />
                  </span>
                  <span className="text-sm font-semibold text-white">Listening to meeting</span>
                </div>
                <div className="flex items-center gap-1.5">
                  <OverlayIconButton icon={Eye} />
                  <OverlayIconButton icon={Search} />
                  <OverlayIconButton icon={Trash2} hideOnMobile />
                  <OverlayIconButton icon={Copy} hideOnMobile />
                  <OverlayIconButton icon={Camera} hideOnMobile />
                </div>
              </div>

              {/* Body: transcript left, AI response right */}
              <div className="flex flex-col gap-4 p-5 md:flex-row" style={{ minHeight: "340px" }}>
                {/* Left — transcript bubbles */}
                <div className="flex-1 space-y-4">
                  {[
                    { text: "Can you walk me through your experience with system design?", time: "1m ago" },
                    { text: "How did you handle scalability challenges specifically?", time: "13s ago" },
                  ].map((msg, i) => (
                    <motion.div
                      key={i}
                      initial={{ opacity: 0, x: -10 }}
                      animate={{ opacity: 1, x: 0 }}
                      transition={{ delay: 1 + i * 0.25 }}
                      className="flex flex-col items-start gap-1.5"
                    >
                      <span className="flex items-center gap-1.5 pl-1 text-[10px] font-bold uppercase tracking-[0.14em] text-[#60a5fa]">
                        <span className="flex h-4 w-4 items-center justify-center rounded-full bg-[#3b82f6]/25">
                          <User size={9} className="text-[#93c5fd]" />
                        </span>
                        Speaker
                        <span className="font-medium normal-case tracking-normal text-[#6b7280]">{msg.time}</span>
                      </span>
                      <div
                        className="max-w-[92%] rounded-2xl px-4 py-3 text-sm text-[#e2e8f0]"
                        style={{
                          background: "linear-gradient(160deg, #131a28, #0e1420)",
                          border: "1px solid rgba(96,132,199,0.28)",
                          lineHeight: 1.6,
                        }}
                      >
                        {msg.text}
                      </div>
                    </motion.div>
                  ))}
                  {/* Typing dots */}
                  <div className="mt-3 flex items-center gap-2 pl-1">
                    <div className="flex gap-1">
                      {[0, 1, 2].map((i) => (
                        <div
                          key={i}
                          className="h-1.5 w-1.5 rounded-full"
                          style={{ background: BRAND, animation: `bounce 1.1s ease-in-out infinite ${i * 0.18}s` }}
                        />
                      ))}
                    </div>
                    <span className="text-xs text-[#4b5563]">Transcribing…</span>
                  </div>
                </div>

                {/* Right — AI response panel */}
                <div
                  className="flex w-full flex-col rounded-2xl border border-white/[0.06] p-4 md:w-[46%]"
                  style={{ background: "linear-gradient(160deg, #101318, #0a0c10)" }}
                >
                  <div className="mb-3 flex items-center gap-2">
                    <Sparkles size={13} style={{ color: BRAND }} />
                    <span className="text-[11px] font-bold uppercase tracking-[0.18em] text-[#9ca3af]">
                      AI Response
                    </span>
                  </div>

                  {/* Quoted question */}
                  <div className="mb-3 rounded-xl border border-white/[0.05] bg-white/[0.03] px-3.5 py-2.5">
                    <p className="text-xs leading-relaxed text-[#8b93a1]">
                      <span className="font-bold text-[#a8b0be]">Q:</span> How did you handle scalability
                      challenges specifically?
                    </p>
                  </div>

                  {/* Answer bubble */}
                  <motion.div
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    transition={{ delay: 2, duration: 0.8 }}
                    className="flex-1 rounded-2xl px-4 py-3.5"
                    style={{
                      background: "linear-gradient(160deg, #141c2c, #0f1522)",
                      border: "1px solid rgba(96,132,199,0.3)",
                    }}
                  >
                    <p className="text-sm leading-relaxed text-[#e5e7eb]">
                      At Acme Corp, I designed a microservices architecture serving 50M+ requests a day.
                      Horizontal pod autoscaling and Redis caching let us absorb 10× traffic spikes at
                      99.97% uptime.
                    </p>
                  </motion.div>

                  {/* Quick actions — exactly the app's chips */}
                  <motion.div
                    initial={{ opacity: 0, y: 8 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ delay: 2.6, duration: 0.5 }}
                    className="mt-3.5 flex flex-wrap gap-2"
                  >
                    <ActionChip icon={AlignLeft} label="Elaborate" />
                    <ActionChip icon={Lightbulb} label="Give Example" />
                    <ActionChip icon={ArrowRight} label="Next Point" />
                  </motion.div>
                </div>
              </div>

              {/* Status bar */}
              <div className="flex items-center justify-between border-t border-white/[0.05] px-5 py-2.5" style={{ background: "rgba(8,8,8,0.9)" }}>
                <div className="flex items-center gap-4">
                  <div className="flex items-center gap-1.5">
                    <div className="h-2 w-2 rounded-full bg-green-400 shadow-[0_0_6px_rgba(74,222,128,0.7)]" />
                    <span className="text-xs font-medium text-[#6b7280]">Local Whisper · base.en</span>
                  </div>
                  <span className="hidden text-xs text-[#6b7280] sm:block">Gemini 2.5 Flash</span>
                </div>
                <div className="flex items-center gap-2 rounded-full border px-3 py-1" style={{ borderColor: `${BRAND}28`, background: `${BRAND}0d` }}>
                  <span className="text-xs font-bold" style={{ color: BRAND }}>⚡ ~110ms latency</span>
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
