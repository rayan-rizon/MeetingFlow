import Link from "next/link";
import { ArrowRight, CheckCircle2, EyeOff } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";
import { SectionBadge } from "./SectionBadge";
import { AnimatedHeroTitle } from "./AnimatedHeroTitle";
import { HeroAppReplicaClient } from "./HeroAppReplicaClient";

/**
 * The hero answers, in order, the three questions that decide the install:
 * what is this (real-time AI for any meeting, not an interview-only tool),
 * who can see it (nobody), and what does it cost (free to start, and
 * stealth is not paywalled the way the category leader paywalls it).
 */

function HeroHeader() {
  return (
    <>
      <div className="animate-rise" style={{ animationDelay: "60ms" }}>
        <SectionBadge>AI Meeting Assistant</SectionBadge>
      </div>

      <div className="relative mt-7">
        {/* Ambient heading glow */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute -inset-x-12 -inset-y-6 -z-10 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.14),transparent_65%)] blur-2xl"
        />

        <h1
          className="animate-rise font-display text-[clamp(2.8rem,6.5vw,4.8rem)] leading-[1.06] font-extrabold tracking-[-0.034em] text-balance"
          style={{ animationDelay: "140ms" }}
        >
          <span className="block sm:inline bg-gradient-to-b from-[#ffffff] via-[#f7f3ee] to-[#c7bfb1] bg-clip-text text-transparent">
            Invisible AI for{" "}
          </span>
          <AnimatedHeroTitle />
        </h1>
      </div>

      <p
        className="animate-rise mt-6 max-w-[52ch] text-base leading-[1.6] text-ink-secondary md:text-[17px] text-pretty"
        style={{ animationDelay: "220ms" }}
      >
        Get private, context-aware answers in Zoom, Meet, Teams, and
        more&mdash;with zero meeting bots and nothing visible on screen share.
      </p>
    </>
  );
}

function HeroCtaGroup() {
  const releases = getReleases();
  const mac = releases.find((release) => release.id === "mac");
  const windows = releases.find((release) => release.id === "windows");

  // Lead with a build that actually exists; never advertise a dead link.
  const primary =
    mac?.status === "live" ? mac : windows?.status === "live" ? windows : null;
  const PrimaryIcon = primary?.id === "windows" ? WindowsIcon : AppleIcon;

  return (
    <>
      <div
        className="animate-rise mt-8 flex w-full flex-col items-center gap-3 sm:w-auto sm:flex-row"
        style={{ animationDelay: "300ms" }}
      >
        {primary ? (
          <span data-magnetic className="inline-flex w-full sm:w-auto">
            <a
              href={primary.href}
              className="group relative inline-flex h-12 w-full items-center justify-center gap-2.5 overflow-hidden rounded-full bg-brand-400 px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover hover:scale-[1.02] active:scale-[0.98] active:shadow-btn-3d-active sm:w-auto"
            >
              <span
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/30 to-transparent transition-transform duration-700 group-hover:translate-x-full"
              />
              <PrimaryIcon size={17} className="relative z-10 -mt-0.5 shrink-0" />
              <span className="relative z-10">
                Download for {primary.name} — free
              </span>
            </a>
          </span>
        ) : (
          <Link
            href="/download"
            className="inline-flex h-12 w-full items-center justify-center gap-2.5 rounded-full bg-brand-400 px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover hover:scale-[1.02] active:scale-[0.98] active:shadow-btn-3d-active sm:w-auto"
          >
            See available builds
            <ArrowRight className="size-4" />
          </Link>
        )}

        <Link
          href="#compare"
          className="inline-flex h-12 w-full items-center justify-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-6 text-[14px] font-semibold text-ink transition-colors duration-300 hover:border-hairline-strong hover:bg-white/[0.08] sm:w-auto"
        >
          Compare alternatives
          <ArrowRight className="size-3.5" />
        </Link>
      </div>

      {/* Elevated trust & capability badge pills */}
      <div
        className="animate-rise mt-5 flex flex-wrap items-center justify-center gap-2 sm:gap-2.5"
        style={{ animationDelay: "340ms" }}
      >
        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.05] bg-white/[0.02] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-white/[0.08] hover:bg-white/[0.04] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
          <AppleIcon size={12.5} className="text-ink/80 opacity-90 transition-transform duration-200 group-hover/pill:scale-110" />
          <span>macOS 14+ · Apple Silicon</span>
        </div>

        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.05] bg-white/[0.02] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-white/[0.08] hover:bg-white/[0.04] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
          <EyeOff className="size-3 text-brand-400/90 transition-transform duration-200 group-hover/pill:scale-110" />
          <span>Invisible on screen share</span>
        </div>

        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.05] bg-white/[0.02] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-white/[0.08] hover:bg-white/[0.04] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
          <CheckCircle2 className="size-3 text-ok/90 transition-transform duration-200 group-hover/pill:scale-110" />
          <span>Free plan · No card needed</span>
        </div>
      </div>
    </>
  );
}



export function Hero() {
  return (
    <section
      data-hero
      className="relative isolate overflow-hidden bg-grain px-6 pt-32 pb-20 md:px-10"
    >
      {/* ── Atmosphere ───────────────────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div
          data-hero-glow
          className="absolute -top-44 left-1/2 h-[560px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.17),transparent_68%)]"
        />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <div className="mx-auto w-full max-w-content">
        <div data-hero-copy className="flex flex-col items-center text-center">
          <HeroHeader />
          <HeroCtaGroup />
        </div>

        {/* ── Interactive app replica; tilts flat as it scrolls into view ── */}
        <div className="[perspective:1600px]">
          <div data-hero-tilt className="will-change-transform">
            <HeroAppReplicaClient />
          </div>
        </div>
      </div>
    </section>
  );
}
