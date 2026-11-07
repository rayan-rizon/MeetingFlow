import Link from "next/link";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import { ArrowRight, CheckCircle2, EyeOff } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getDownloadPageHref, getReleases } from "@/lib/downloads";
import { SectionBadge } from "./SectionBadge";
import { AnimatedHeroTitle } from "./AnimatedHeroTitle";
import { HeroProductVideo } from "./HeroProductVideo";
import { FlutedGlassBackground } from "./FlutedGlassBackground";

/**
 * The hero answers, in order, the three questions that decide the install:
 * what is this (real-time AI for any meeting, not an interview-only tool),
 * how it helps (answers grounded in documents and screen context),
 * and how to get started (the free plan).
 */

function HeroHeader() {
  return (
    <>
      <div className="animate-hero-rise" style={{ animationDelay: "60ms" }}>
        <SectionBadge>AI Meeting Assistant</SectionBadge>
      </div>

      <div className="relative mt-5 sm:mt-7">
        <h1 className="sr-only">Live AI answers for your calls</h1>
        <div
          aria-hidden="true"
          className="w-full font-display text-[clamp(2.55rem,8.2vw,4.85rem)] leading-[1.06] sm:leading-[1.08] font-extrabold tracking-[-0.035em] text-balance"
        >
          <span className="block bg-gradient-to-b from-[#ffffff] via-[#f7f3ee] to-[#c7bfb1] [html[data-theme=light]_&]:from-[#000000] [html[data-theme=light]_&]:via-[#171717] [html[data-theme=light]_&]:to-[#27272a] bg-clip-text text-transparent">
            Live AI answers for
          </span>
          <AnimatedHeroTitle />
        </div>
      </div>

      <p
        className="mt-4 sm:mt-6 max-w-[46ch] sm:max-w-[52ch] text-[15px] sm:text-base md:text-[17px] leading-relaxed text-ink-secondary text-pretty"
      >
        Get suggestions as questions come up in{" "}
        <Link href="/ai-interview-assistant" className="underline underline-offset-4">job interviews</Link>
        {" "}and{" "}
        <Link href="/freelance-client-calls" className="underline underline-offset-4">client calls</Link>.
        Meeting Flow uses the conversation, your documents, and the screen you
        choose to share with the app.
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
        className="animate-hero-rise mt-6.5 flex flex-row flex-wrap items-center justify-center gap-2.5 sm:mt-8 sm:gap-3.5"
        style={{ animationDelay: "300ms" }}
      >
        {primary ? (
          <a
            href={getDownloadPageHref(primary.id)}
            className={`${downloadButtonClassName} h-10.5 sm:h-12 w-auto gap-2 px-4.5 sm:px-6 text-[13.5px] sm:text-[14.5px]`}
          >
            <span
              aria-hidden="true"
              className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full"
            />
            <PrimaryIcon size={15} className="relative z-10 -mt-0.5 shrink-0 sm:size-[17px]" />
            <span className="relative z-10 font-semibold">
              Download for {primary.name === "macOS" ? "Mac" : primary.name}
            </span>
          </a>
        ) : (
          <Link
            href="/download"
            className={`${downloadButtonClassName} h-10.5 sm:h-12 w-auto gap-2 px-4.5 sm:px-6 text-[13.5px] sm:text-[14.5px]`}
          >
            <span className="relative z-10 font-semibold">See available builds</span>
            <ArrowRight className="relative z-10 size-3.5 sm:size-4" />
          </Link>
        )}

        <Link
          href="#how-it-works"
          className="inline-flex h-10.5 sm:h-12 w-auto items-center justify-center gap-1.5 sm:gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-4 sm:px-6 text-[13.5px] sm:text-[14px] font-semibold text-ink shadow-btn-3d-dark transition-[transform,background-color,border-color,box-shadow] duration-150 ease-out [@media(hover:hover)]:hover:border-white/15 [@media(hover:hover)]:hover:from-white/[0.12] [@media(hover:hover)]:hover:to-white/[0.04] [@media(hover:hover)]:hover:shadow-btn-3d-dark-hover [@media(hover:hover)]:hover:-translate-y-0.5 active:translate-y-0.5 active:scale-[0.96] active:shadow-btn-3d-dark-active [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:from-white [html[data-theme=light]_&]:to-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.04)] [html[data-theme=light]_&]:hover:bg-[#FAF7F2] [html[data-theme=light]_&]:hover:border-black/[0.14]"
        >
          <span>See it in action</span>
          <ArrowRight className="size-3 sm:size-3.5" />
        </Link>
      </div>

      {/* Elevated trust & capability badge pills */}
      <div
        className="animate-hero-rise mt-4.5 flex flex-wrap items-center justify-center gap-2 sm:mt-5 sm:gap-2.5"
        style={{ animationDelay: "340ms" }}
      >
        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.1] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-3 py-1 text-[11.5px] font-medium tracking-[-0.01em] text-ink-secondary backdrop-blur-xl shadow-[inset_0_1px_0_0_rgba(255,255,255,0.14),0_2px_8px_rgba(0,0,0,0.35)] transition-all duration-200 ease-out hover:border-white/[0.18] hover:bg-white/[0.08] hover:text-ink hover:-translate-y-0.5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white/90 [html[data-theme=light]_&]:from-white [html[data-theme=light]_&]:to-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.03)] [html[data-theme=light]_&]:hover:border-brand-400/30 [html[data-theme=light]_&]:hover:text-[#171717]">
          <AppleIcon size={12} className="text-ink/80 opacity-90 transition-transform duration-200 group-hover/pill:scale-110 [html[data-theme=light]_&]:text-[#171717]" />
          <span>macOS 14+ · Apple Silicon</span>
        </div>

        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.1] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-3 py-1 text-[11.5px] font-medium tracking-[-0.01em] text-ink-secondary backdrop-blur-xl shadow-[inset_0_1px_0_0_rgba(255,255,255,0.14),0_2px_8px_rgba(0,0,0,0.35)] transition-all duration-200 ease-out hover:border-white/[0.18] hover:bg-white/[0.08] hover:text-ink hover:-translate-y-0.5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white/90 [html[data-theme=light]_&]:from-white [html[data-theme=light]_&]:to-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.03)] [html[data-theme=light]_&]:hover:border-brand-400/30 [html[data-theme=light]_&]:hover:text-[#171717]">
          <EyeOff className="size-3 text-brand-400/90 transition-transform duration-200 group-hover/pill:scale-110" />
          <span>Invisible on screen share</span>
        </div>

        <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.1] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-3 py-1 text-[11.5px] font-medium tracking-[-0.01em] text-ink-secondary backdrop-blur-xl shadow-[inset_0_1px_0_0_rgba(255,255,255,0.14),0_2px_8px_rgba(0,0,0,0.35)] transition-all duration-200 ease-out hover:border-white/[0.18] hover:bg-white/[0.08] hover:text-ink hover:-translate-y-0.5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white/90 [html[data-theme=light]_&]:from-white [html[data-theme=light]_&]:to-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-[0_2px_8px_rgba(0,0,0,0.03)] [html[data-theme=light]_&]:hover:border-brand-400/30 [html[data-theme=light]_&]:hover:text-[#171717]">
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
      className="relative isolate overflow-hidden bg-grain px-4 pt-28 pb-16 sm:px-6 sm:pt-32 sm:pb-20 md:px-10"
    >
      {/* ── Atmosphere ───────────────────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <FlutedGlassBackground />
        <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
        <div className="hidden [html[data-theme=light]_&]:block absolute top-0 left-1/2 -translate-x-1/2 h-[520px] w-[960px] rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.07),transparent_70%)] blur-3xl pointer-events-none" />
      </div>

      <div className="mx-auto w-full max-w-content">
        <div data-hero-copy className="flex flex-col items-center text-center">
          <HeroHeader />
          <HeroCtaGroup />
        </div>

        {/* Native app demonstration, with a dedicated phone composition. */}
        <div className="[perspective:1600px]">
          <div data-hero-tilt className="mf-hero-tilt will-change-transform">
            <HeroProductVideo />
          </div>
        </div>
      </div>
    </section>
  );
}
