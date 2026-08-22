import Link from "next/link";
import {
  AlignLeft,
  ArrowRight,
  AudioLines,
  Camera,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  Copy,
  Eye,
  EyeOff,
  Lightbulb,
  Play,
  Plus,
  Search,
  Settings,
  Sparkles,
  Trash2,
  User,
  type LucideIcon,
} from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";
import { SectionBadge } from "./SectionBadge";

/**
 * Server component — the entrance is a staggered CSS animation driven by
 * `animation-delay` on each child, so the hero costs zero client JavaScript.
 *
 * The copy hierarchy answers, in order, the three questions that decide the
 * install: what is this (real-time AI for *any* meeting, not an interview-only
 * tool), who can see it (nobody), and what does it cost (free to start, and
 * stealth is not paywalled the way the category leader paywalls it).
 */

function KeyChip({ children }: { children: string }) {
  return <span className="mf-kbd">{children}</span>;
}

function OverlayIconButton({
  icon: Icon,
  hideOnMobile = false,
}: {
  icon: LucideIcon;
  hideOnMobile?: boolean;
}) {
  return (
    <span
      className={`${
        hideOnMobile ? "hidden sm:flex" : "flex"
      } size-8 items-center justify-center rounded-full bg-white/[0.06] text-ink-tertiary`}
    >
      <Icon className="size-[13px]" />
    </span>
  );
}

function ActionChip({ icon: Icon, label }: { icon: LucideIcon; label: string }) {
  return (
    <span className="flex items-center gap-1.5 rounded-full border border-hairline bg-white/[0.04] px-3 py-1.5 text-[11px] font-semibold text-ink-secondary">
      <Icon className="size-3" />
      {label}
    </span>
  );
}

export function Hero() {
  const releases = getReleases();
  const mac = releases.find((release) => release.id === "mac");
  const windows = releases.find((release) => release.id === "windows");

  // Lead with a build that actually exists; never advertise a dead link.
  const primary =
    mac?.status === "live" ? mac : windows?.status === "live" ? windows : null;
  const PrimaryIcon = primary?.id === "windows" ? WindowsIcon : AppleIcon;

  return (
    <section className="relative isolate overflow-hidden bg-grain px-6 pt-32 pb-20 md:px-10">
      {/* ── Atmosphere ───────────────────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-44 left-1/2 h-[560px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.17),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <div className="mx-auto w-full max-w-content">
        <div className="flex flex-col items-center text-center">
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
              className="animate-rise font-display text-[clamp(2.8rem,6.5vw,4.8rem)] leading-[1.02] font-extrabold tracking-[-0.038em]"
              style={{ animationDelay: "140ms" }}
            >
              <span className="block bg-gradient-to-b from-[#ffffff] via-[#f7f3ee] to-[#c7bfb1] bg-clip-text text-transparent">
                Real-time AI for every call
              </span>
              <span className="block mt-1 bg-gradient-to-r from-[#ff8a65] via-[#ff7043] to-[#f4511e] bg-clip-text text-transparent drop-shadow-[0_4px_30px_rgba(255,85,0,0.22)]">
                Invisible on screen share
              </span>
            </h1>
          </div>

          <p
            className="animate-rise mt-6 max-w-2xl text-[15px] leading-[1.7] text-ink-secondary md:text-[17px]"
            style={{ animationDelay: "220ms" }}
          >
            Meeting Flow listens to your live calls and streams instant, private
            answers directly to your HUD — completely hidden from screen shares and recordings.
          </p>

          <div
            className="animate-rise mt-8 flex w-full flex-col items-center gap-3 sm:w-auto sm:flex-row"
            style={{ animationDelay: "300ms" }}
          >
            {primary ? (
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
            <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-brand-400/35 hover:bg-white/[0.06] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
              <AppleIcon size={12.5} className="text-ink/80 opacity-90 transition-transform duration-200 group-hover/pill:scale-110" />
              <span>macOS 13+ · Apple Silicon</span>
            </div>

            <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-brand-400/35 hover:bg-white/[0.06] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
              <EyeOff className="size-3 text-brand-400/90 transition-transform duration-200 group-hover/pill:scale-110" />
              <span>Invisible on screen share</span>
            </div>

            <div className="group/pill inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1 font-badge text-[11.5px] font-medium text-ink-secondary backdrop-blur-md transition-all duration-200 hover:border-brand-400/35 hover:bg-white/[0.06] hover:text-ink shadow-[0_2px_8px_rgba(0,0,0,0.35)]">
              <CheckCircle2 className="size-3 text-ok/90 transition-transform duration-200 group-hover/pill:scale-110" />
              <span>Free plan · No card needed</span>
            </div>
          </div>
        </div>

        {/* ── App replica ─────────────────────────────────────────────────
            A rebuild of the desktop chrome, drawn with the same tokens as the
            rest of the site so it cannot drift out of date the way a captured
            screenshot would. */}
        <div
          className="animate-rise relative mx-auto mt-16 max-w-[1020px]"
          style={{ animationDelay: "460ms" }}
        >
          {/* Ambient floor bloom */}
          <div
            aria-hidden="true"
            className="mf-animate-subtle-pulse absolute -bottom-10 left-1/2 h-36 w-3/4 -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.3),transparent_70%)] blur-[80px]"
          />

          {/* Floating pill toolbar */}
          <div className="relative z-10 mx-auto mb-4 flex w-fit max-w-full items-center gap-2 overflow-x-auto rounded-full border border-white/[0.1] bg-[#121116]/95 px-2.5 py-2 shadow-[0_16px_40px_-8px_rgba(0,0,0,0.9),0_0_0_1px_rgba(255,255,255,0.04)] backdrop-blur-2xl">
            <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-brand-400 shadow-[0_0_14px_rgba(255,85,0,0.6)]">
              <AudioLines className="size-4 text-brand-fg" strokeWidth={2.75} />
            </span>

            <span className="group/btn flex shrink-0 cursor-pointer items-center gap-2.5 rounded-full bg-gradient-to-b from-brand-300 to-brand-400 py-2 pl-3 pr-5 shadow-[0_0_14px_rgba(255,85,0,0.3)] transition-all duration-200 hover:scale-[1.02] hover:brightness-105 active:scale-[0.98]">
              <span className="flex size-5 items-center justify-center rounded-full bg-black/85">
                <Play className="ml-px size-2 fill-white text-white" />
              </span>
              <span className="text-sm font-bold text-brand-fg">
                Start Meeting
              </span>
            </span>

            <span className="hidden shrink-0 cursor-pointer items-center gap-2.5 rounded-full border border-white/[0.06] bg-white/[0.04] px-3 py-2 transition-colors hover:border-white/[0.14] hover:bg-white/[0.08] sm:flex">
              <span className="flex size-5 items-center justify-center rounded-full bg-white/90">
                <Plus className="size-[11px] text-surface-base" strokeWidth={3} />
              </span>
              <span className="text-sm font-bold text-ink">New Session</span>
              <span className="flex items-center gap-1">
                <KeyChip>⌘</KeyChip>
                <KeyChip>N</KeyChip>
              </span>
            </span>

            <span className="hidden shrink-0 cursor-pointer items-center gap-2.5 rounded-full border border-white/[0.06] bg-white/[0.04] py-2 pl-3.5 pr-3 transition-colors hover:border-white/[0.14] hover:bg-white/[0.08] md:flex">
              <span className="text-sm font-bold text-ink">Show/Hide</span>
              <span className="flex items-center gap-1">
                <KeyChip>⌥</KeyChip>
                <KeyChip>Space</KeyChip>
              </span>
            </span>

            <span className="hidden shrink-0 cursor-pointer items-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.04] px-3.5 py-2 transition-colors hover:border-white/[0.14] hover:bg-white/[0.08] lg:flex">
              <span className="flex size-5 items-center justify-center rounded-full bg-white/15">
                <User className="size-[11px] text-ink" />
              </span>
              <span className="text-sm font-bold text-ink">Default Profile</span>
              <ChevronDown className="size-3.5 text-ink-tertiary" />
            </span>

            <Settings className="mx-1 hidden size-4 shrink-0 text-ink-tertiary transition-transform duration-300 hover:rotate-90 sm:block" />
            <ChevronRight className="mr-1 size-[15px] shrink-0 text-ink-tertiary" />
          </div>

          {/* Live overlay panel */}
          <div className="relative overflow-hidden rounded-[24px] border border-white/[0.1] bg-[#0b0b0f]/95 shadow-[0_28px_80px_-15px_rgba(0,0,0,0.95),0_0_0_1px_rgba(255,255,255,0.03)] backdrop-blur-2xl">
            {/* Top Chrome */}
            <div className="flex items-center justify-between border-b border-white/[0.06] bg-white/[0.015] px-5 py-3.5">
              <div className="flex items-center gap-2.5">
                <span className="relative flex size-2.5">
                  <span className="absolute inline-flex size-full animate-ping rounded-full bg-ok opacity-75" />
                  <span className="relative inline-flex size-2.5 rounded-full bg-ok shadow-[0_0_8px_rgba(52,211,153,0.9)]" />
                </span>
                <span className="text-[13.5px] font-semibold text-ink">
                  Listening to meeting
                </span>
              </div>
              <div className="flex items-center gap-1.5">
                <OverlayIconButton icon={Eye} />
                <OverlayIconButton icon={Search} />
                <OverlayIconButton icon={Trash2} hideOnMobile />
                <OverlayIconButton icon={Copy} hideOnMobile />
                <OverlayIconButton icon={Camera} hideOnMobile />
              </div>
            </div>

            <div className="flex min-h-[330px] flex-col gap-5 p-5 md:flex-row md:p-6">
              {/* Transcript Column. A client question, not an interview
                  question — the replica is the positioning too. */}
              <div className="flex-1 space-y-4">
                {[
                  {
                    text: "Before we renew — how does this compare to what we already run?",
                    time: "1m ago",
                    isRecent: false,
                  },
                  {
                    text: "And what did last quarter's migration actually cost us?",
                    time: "13s ago",
                    isRecent: true,
                  },
                ].map((message) => (
                  <div
                    key={message.text}
                    className="flex flex-col items-start gap-1.5"
                  >
                    <span className="flex items-center gap-1.5 pl-1 font-mono text-[10px] font-bold uppercase tracking-[0.14em] text-info">
                      <span className="flex size-4 items-center justify-center rounded-full bg-info/20">
                        <User className="size-2.5 text-info" />
                      </span>
                      Speaker
                      <span className="font-sans font-medium normal-case tracking-normal text-ink-faint">
                        {message.time}
                      </span>
                    </span>
                    <p
                      className={`max-w-[92%] rounded-2xl border px-4 py-3 text-sm leading-relaxed transition-all duration-300 ${
                        message.isRecent
                          ? "border-info/35 bg-info/[0.08] text-ink shadow-[0_0_15px_rgba(56,189,248,0.06)]"
                          : "border-white/[0.06] bg-white/[0.02] text-ink-secondary"
                      }`}
                    >
                      {message.text}
                    </p>
                  </div>
                ))}

                {/* Transcribing pulse */}
                <div className="mt-3 flex items-center gap-2 pl-1">
                  <span aria-hidden="true" className="flex gap-1.5">
                    {[0, 1, 2].map((i) => (
                      <span
                        key={i}
                        className="size-1.5 rounded-full bg-brand-400 shadow-[0_0_6px_rgba(255,85,0,0.8)]"
                        style={{
                          animation: `mf-hero-bounce 1.1s ease-in-out infinite ${i * 0.18}s`,
                        }}
                      />
                    ))}
                  </span>
                  <span className="font-mono text-xs text-brand-300">Transcribing…</span>
                </div>
              </div>

              {/* AI Response Stream Column */}
              <div className="relative flex w-full flex-col overflow-hidden rounded-2xl border border-white/[0.1] bg-[#111116]/95 p-4.5 shadow-[0_16px_40px_-10px_rgba(0,0,0,0.9),0_0_0_1px_rgba(255,255,255,0.04)] backdrop-blur-xl md:w-[48%]">
                {/* Light passing shimmer */}
                <div
                  aria-hidden="true"
                  className="mf-animate-beam pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/40 to-transparent"
                />

                <div className="mb-3 flex items-center justify-between">
                  <div className="flex items-center gap-2">
                    <Sparkles className="size-3.5 text-brand-400" />
                    <span className="font-badge text-[12px] font-bold text-brand-300">
                      AI Response
                    </span>
                  </div>
                  <span className="inline-flex items-center gap-1 rounded-full border border-brand-400/25 bg-brand-400/[0.08] px-2 py-0.5 font-badge text-[10px] font-semibold text-brand-300">
                    <span className="size-1 rounded-full bg-brand-400 animate-pulse" />
                    Streaming Live
                  </span>
                </div>

                {/* Context Question Box */}
                <div className="mb-3 rounded-xl border border-white/[0.07] bg-white/[0.03] px-3.5 py-2.5">
                  <p className="text-xs leading-relaxed text-ink-secondary">
                    <span className="font-bold text-brand-400">Q:</span>{" "}
                    What did last quarter&rsquo;s migration actually cost us?
                  </p>
                </div>

                {/* Generated Answer with Blinking Caret */}
                <div className="flex-1 rounded-xl border border-white/[0.08] bg-white/[0.025] p-3.5 shadow-inner">
                  <p className="text-[13.5px] leading-[1.65] text-ink/90">
                    Migration ran{" "}
                    <strong className="text-white font-semibold">
                      three weeks over
                    </strong>{" "}
                    on a fixed-fee contract, so billing was unchanged. It cut
                    reconciliation from{" "}
                    <strong className="text-brand-300 font-semibold">
                      four days to six hours
                    </strong>{" "}
                    and has held at{" "}
                    <strong className="text-ok font-semibold">99.97%</strong>{" "}
                    since.
                    <span className="mf-caret ml-1 inline-block h-3.5 w-0.5 bg-brand-400 align-middle shadow-[0_0_8px_rgba(255,85,0,1)]" />
                  </p>
                </div>

                {/* Prompt Modifiers */}
                <div className="mt-3.5 flex flex-wrap gap-2">
                  <ActionChip icon={AlignLeft} label="Elaborate" />
                  <ActionChip icon={Lightbulb} label="Give Example" />
                  <ActionChip icon={ArrowRight} label="Next Point" />
                </div>
              </div>
            </div>

            {/* Status bar */}
            <div className="flex items-center justify-between gap-3 border-t border-white/[0.06] bg-[#070709] px-5 py-2.5">
              <div className="flex min-w-0 items-center gap-4">
                <span className="flex shrink-0 items-center gap-1.5">
                  <span aria-hidden="true" className="size-2 rounded-full bg-ok shadow-[0_0_6px_rgba(52,211,153,0.8)]" />
                  <span className="font-mono text-[11px] text-[#c5c0b8]">
                    Streaming STT · on-device mode available
                  </span>
                </span>
                <span className="hidden truncate font-mono text-[11px] text-[#7a7771] sm:block">
                  Hidden from screen share &amp; recording
                </span>
              </div>
              <span className="mf-animate-subtle-pulse shrink-0 rounded-full border border-brand-400/40 bg-brand-400/[0.1] px-3 py-1 font-mono text-[10.5px] font-bold text-brand-300 shadow-[0_0_12px_rgba(255,85,0,0.18)]">
                Streaming
              </span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
