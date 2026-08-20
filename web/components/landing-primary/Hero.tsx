import Link from "next/link";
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
  Trash2,
  User,
  type LucideIcon,
} from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";
import { SectionBadge } from "./SectionBadge";

/**
 * Server component — the entrance is a staggered CSS animation driven by
 * `--i` on each child, so the hero costs zero client JavaScript.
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

const proofPoints = [
  "Hybrid on-device + cloud STT",
  "Hidden from screen share",
  "Streams as it listens",
  "macOS today, Windows next",
];

export function Hero() {
  const releases = getReleases();
  const mac = releases.find((release) => release.id === "mac");
  const windows = releases.find((release) => release.id === "windows");

  // Lead with a build that actually exists; never advertise a dead link.
  const primary =
    mac?.status === "live" ? mac : windows?.status === "live" ? windows : null;
  const PrimaryIcon = primary?.id === "windows" ? WindowsIcon : AppleIcon;

  return (
    <section className="relative isolate overflow-hidden bg-grain px-6 pt-36 pb-24 md:px-10">
      {/* ── Atmosphere ───────────────────────────────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-44 left-1/2 h-[560px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_194_0/0.17),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
      </div>

      <div className="mx-auto w-full max-w-content">
        <div className="flex flex-col items-center text-center">
          <div className="animate-rise" style={{ animationDelay: "60ms" }}>
            <SectionBadge>Real-time meeting copilot</SectionBadge>
          </div>

          <h1
            className="animate-rise mt-7 max-w-4xl font-display text-[clamp(2.5rem,6.5vw,4.5rem)] leading-[1.05] font-extrabold tracking-[-0.035em] text-ink"
            style={{ animationDelay: "140ms" }}
          >
            The answer arrives before the pause does
          </h1>

          <p
            className="animate-rise mt-6 max-w-2xl text-[15px] leading-[1.7] text-ink-secondary md:text-[17px]"
            style={{ animationDelay: "220ms" }}
          >
            Meeting Flow turns your call into live text and drafts a reply
            grounded in your résumé and the role you are after — in an overlay
            nobody else can see.
          </p>

          <div
            className="animate-rise mt-10 flex flex-col items-center gap-3 sm:flex-row"
            style={{ animationDelay: "300ms" }}
          >
            {primary ? (
              <a
                href={primary.href}
                className="group relative inline-flex h-12 items-center gap-2.5 overflow-hidden rounded-full bg-brand-400 px-6 text-[14px] font-bold text-brand-fg shadow-[0_12px_40px_-14px_rgb(255_194_0/0.7)] transition-transform duration-300 hover:scale-[1.02] active:scale-[0.98]"
              >
                <span
                  aria-hidden="true"
                  className="absolute inset-0 -translate-x-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-700 group-hover:translate-x-full"
                />
                <PrimaryIcon size={17} className="relative z-10 -mt-0.5 shrink-0" />
                <span className="relative z-10">
                  Download for {primary.name}
                </span>
              </a>
            ) : (
              <Link
                href="/download"
                className="inline-flex h-12 items-center gap-2.5 rounded-full bg-brand-400 px-6 text-[14px] font-bold text-brand-fg transition-transform hover:scale-[1.02]"
              >
                See available builds
                <ArrowRight className="size-4" />
              </Link>
            )}

            <Link
              href="/pricing"
              className="inline-flex h-12 items-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-6 text-[14px] font-semibold text-ink transition-colors duration-300 hover:border-hairline-strong hover:bg-white/[0.08]"
            >
              See pricing
              <ArrowRight className="size-3.5" />
            </Link>
          </div>

          {/* Factual capability strip — no stock-photo avatars standing in for
              customers we cannot name. */}
          <ul
            className="animate-rise mt-9 flex flex-wrap items-center justify-center gap-x-6 gap-y-2.5 text-[13px] text-ink-tertiary"
            style={{ animationDelay: "380ms" }}
          >
            {proofPoints.map((point) => (
              <li key={point} className="flex items-center gap-2">
                <span aria-hidden="true" className="size-1 rounded-full bg-brand-400/70" />
                {point}
              </li>
            ))}
          </ul>
        </div>

        {/* ── App replica ─────────────────────────────────────────────────
            A rebuild of the desktop chrome rather than a screenshot: crisp at
            any pixel density, and it inherits the site's own tokens. */}
        <div
          className="animate-rise relative mx-auto mt-16 max-w-[1020px]"
          style={{ animationDelay: "460ms" }}
        >
          <div
            aria-hidden="true"
            className="absolute -bottom-10 left-1/2 h-32 w-3/4 -translate-x-1/2 rounded-full bg-brand-400/35 blur-[70px]"
          />

          {/* Floating pill toolbar */}
          <div className="relative z-10 mx-auto mb-4 flex w-fit max-w-full items-center gap-2 overflow-x-auto rounded-full border border-hairline bg-[rgb(26_24_22/0.92)] px-2.5 py-2 shadow-pop backdrop-blur-2xl">
            <span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-brand-400">
              <AudioLines className="size-4 text-brand-fg" strokeWidth={2.75} />
            </span>

            <span className="flex shrink-0 items-center gap-2.5 rounded-full bg-gradient-to-b from-brand-300 to-brand-400 py-2 pl-3 pr-5">
              <span className="flex size-5 items-center justify-center rounded-full bg-black/85">
                <Play className="ml-px size-2 fill-white text-white" />
              </span>
              <span className="text-sm font-bold text-brand-fg">
                Start Meeting
              </span>
            </span>

            <span className="hidden shrink-0 items-center gap-2.5 rounded-full border border-hairline-subtle bg-white/[0.05] px-3 py-2 sm:flex">
              <span className="flex size-5 items-center justify-center rounded-full bg-white/90">
                <Plus className="size-[11px] text-surface-base" strokeWidth={3} />
              </span>
              <span className="text-sm font-bold text-ink">New Session</span>
              <span className="flex items-center gap-1">
                <KeyChip>⌘</KeyChip>
                <KeyChip>N</KeyChip>
              </span>
            </span>

            <span className="hidden shrink-0 items-center gap-2.5 rounded-full border border-hairline-subtle bg-white/[0.05] py-2 pl-3.5 pr-3 md:flex">
              <span className="text-sm font-bold text-ink">Show/Hide</span>
              <span className="flex items-center gap-1">
                <KeyChip>⌥</KeyChip>
                <KeyChip>Space</KeyChip>
              </span>
            </span>

            <span className="hidden shrink-0 items-center gap-2 rounded-full border border-hairline-subtle bg-white/[0.05] px-3.5 py-2 lg:flex">
              <span className="flex size-5 items-center justify-center rounded-full bg-white/15">
                <User className="size-[11px] text-ink" />
              </span>
              <span className="text-sm font-bold text-ink">Default Profile</span>
              <ChevronDown className="size-3.5 text-ink-tertiary" />
            </span>

            <Settings className="mx-1 hidden size-4 shrink-0 text-ink-tertiary sm:block" />
            <ChevronRight className="mr-1 size-[15px] shrink-0 text-ink-tertiary" />
          </div>

          {/* Live overlay panel */}
          <div className="relative overflow-hidden rounded-[20px] border border-hairline bg-[rgb(12_12_13/0.94)] shadow-pop backdrop-blur-2xl">
            <div className="flex items-center justify-between border-b border-hairline-subtle px-5 py-3">
              <div className="flex items-center gap-2.5">
                <span className="relative flex size-2.5">
                  <span className="absolute inline-flex size-full animate-ping rounded-full bg-ok opacity-60" />
                  <span className="relative inline-flex size-2.5 rounded-full bg-ok" />
                </span>
                <span className="text-sm font-semibold text-ink">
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

            <div className="flex min-h-[330px] flex-col gap-4 p-5 md:flex-row">
              {/* Transcript */}
              <div className="flex-1 space-y-4">
                {[
                  {
                    text: "Can you walk me through your experience with system design?",
                    time: "1m ago",
                  },
                  {
                    text: "How did you handle scalability challenges specifically?",
                    time: "13s ago",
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
                    <p className="max-w-[92%] rounded-2xl border border-info/20 bg-info/[0.06] px-4 py-3 text-sm leading-relaxed text-ink-secondary">
                      {message.text}
                    </p>
                  </div>
                ))}

                <div className="mt-3 flex items-center gap-2 pl-1">
                  <span aria-hidden="true" className="flex gap-1">
                    {[0, 1, 2].map((i) => (
                      <span
                        key={i}
                        className="size-1.5 rounded-full bg-brand-400"
                        style={{
                          animation: `mf-hero-bounce 1.1s ease-in-out infinite ${i * 0.18}s`,
                        }}
                      />
                    ))}
                  </span>
                  <span className="text-xs text-ink-faint">Transcribing…</span>
                </div>
              </div>

              {/* AI response */}
              <div className="flex w-full flex-col rounded-2xl border border-hairline-subtle bg-surface-raised p-4 md:w-[46%]">
                <div className="mb-3 flex items-center gap-2">
                  <Sparkles className="size-3.5 text-brand-400" />
                  <span className="font-mono text-[11px] font-bold uppercase tracking-[0.18em] text-ink-tertiary">
                    AI Response
                  </span>
                </div>

                <div className="mb-3 rounded-xl border border-hairline-subtle bg-white/[0.03] px-3.5 py-2.5">
                  <p className="text-xs leading-relaxed text-ink-tertiary">
                    <span className="font-bold text-ink-secondary">Q:</span> How
                    did you handle scalability challenges specifically?
                  </p>
                </div>

                <div className="flex-1 rounded-2xl border border-info/20 bg-info/[0.05] px-4 py-3.5">
                  <p className="text-sm leading-relaxed text-ink-secondary">
                    At Acme Corp I designed a microservices architecture serving
                    50M+ requests a day. Horizontal pod autoscaling and Redis
                    caching absorbed 10× traffic spikes at 99.97% uptime.
                  </p>
                </div>

                <div className="mt-3.5 flex flex-wrap gap-2">
                  <ActionChip icon={AlignLeft} label="Elaborate" />
                  <ActionChip icon={Lightbulb} label="Give Example" />
                  <ActionChip icon={ArrowRight} label="Next Point" />
                </div>
              </div>
            </div>

            {/* Status bar */}
            <div className="flex items-center justify-between gap-3 border-t border-hairline-subtle bg-surface-sunken/90 px-5 py-2.5">
              <div className="flex min-w-0 items-center gap-4">
                <span className="flex shrink-0 items-center gap-1.5">
                  <span aria-hidden="true" className="size-2 rounded-full bg-ok" />
                  <span className="font-mono text-[11px] text-ink-tertiary">
                    Hybrid STT · on-device live text + cloud finals
                  </span>
                </span>
                <span className="hidden truncate font-mono text-[11px] text-ink-faint sm:block">
                  Primary answer model · automatic fallback
                </span>
              </div>
              <span className="shrink-0 rounded-full border border-brand-400/25 bg-brand-400/[0.06] px-3 py-1 font-mono text-[11px] font-bold text-brand-300">
                Streaming
              </span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
