import Link from "next/link";
import { ArrowRight, CheckCircle2, Sparkles } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";

interface CTASectionProps {
  badge?: string;
  title?: React.ReactNode;
  description?: string;
  showCompareLink?: boolean;
}

export function CTASection({
  badge = "Ready when you are",
  title,
  description = "Install in seconds, connect your audio, and let the real-time AI copilot assist you on your very next call. Free tier included.",
  showCompareLink = true,
}: CTASectionProps = {}) {
  const releases = getReleases();
  const mac = releases.find((r) => r.id === "mac");
  const windows = releases.find((r) => r.id === "windows");

  return (
    <section className="relative isolate px-4 py-8 md:px-8 md:py-10">
      <div className="mx-auto max-w-4xl">
        {/* ── Compact Glassmorphic Hero Card ────────────────────────────── */}
        <div className="relative overflow-hidden rounded-3xl border border-white/[0.1] bg-gradient-to-b from-[#131722]/90 via-[#0a0d14]/95 to-[#05070a]/98 px-6 py-7 text-center shadow-[0_24px_60px_-12px_rgba(0,0,0,0.85),0_0_0_1px_rgba(255,255,255,0.04)] backdrop-blur-2xl sm:px-10 sm:py-8 md:py-9">
          {/* Top specular glow & ambient radial lighting */}
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-8 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/60 to-transparent"
          />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute -top-24 left-1/2 h-44 w-[460px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,194,0,0.18),transparent_65%)]"
          />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 bg-lattice-brand opacity-25"
          />

          <div className="relative z-10 flex flex-col items-center">
            {/* Eyebrow badge */}
            <span className="inline-flex items-center gap-1.5 rounded-full border border-brand-400/35 bg-brand-400/10 px-3 py-0.5 font-mono text-[10.5px] font-bold uppercase tracking-wider text-brand-300 shadow-[0_0_12px_rgba(255,194,0,0.15)] mb-3.5">
              <Sparkles className="size-3 text-brand-400" />
              <span>{badge}</span>
            </span>

            {/* Headline */}
            <h2 className="font-display text-[clamp(1.75rem,3.8vw,2.4rem)] leading-[1.14] font-extrabold tracking-tight text-white max-w-2xl">
              {title ?? (
                <>
                  Your next meeting is{" "}
                  <span className="text-gradient-brand">already on the calendar.</span>
                </>
              )}
            </h2>

            {/* Description */}
            <p className="mt-2.5 max-w-lg text-[13.5px] leading-relaxed text-ink-secondary sm:text-[14px]">
              {description}
            </p>

            {/* CTA buttons row */}
            <div className="mt-5 flex flex-col items-center justify-center gap-3 sm:flex-row">
              {mac?.status === "live" ? (
                <a
                  href={mac.href}
                  className="inline-flex h-11 items-center justify-center gap-2.5 rounded-full bg-brand-400 px-7 text-[14px] font-bold text-brand-fg shadow-[0_2px_16px_rgba(255,194,0,0.3)] transition-all duration-200 hover:bg-brand-300 hover:scale-[1.02] active:scale-[0.98] cursor-pointer"
                >
                  <AppleIcon size={17} className="-mt-0.5 shrink-0" />
                  <span>Download for macOS</span>
                </a>
              ) : null}

              {windows ? (
                <span className="inline-flex h-11 items-center justify-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-5 text-[13px] font-medium text-ink-tertiary">
                  <WindowsIcon size={14} className="shrink-0" />
                  <span>Windows coming soon</span>
                </span>
              ) : null}
            </div>

            {/* Trust highlights pill row */}
            <div className="mt-4.5 flex flex-wrap items-center justify-center gap-x-5 gap-y-1.5 text-[11.5px] text-ink-tertiary">
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3 text-brand-400" />
                <span>No credit card required</span>
              </span>
              <span className="hidden sm:inline text-ink-faint">·</span>
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3 text-brand-400" />
                <span>Hybrid on-device transcription</span>
              </span>
              <span className="hidden sm:inline text-ink-faint">·</span>
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3 text-brand-400" />
                <span>100% stealth & private</span>
              </span>
            </div>

            {/* Optional Compare plans link */}
            {showCompareLink ? (
              <Link
                href="/pricing"
                className="mt-3.5 inline-flex items-center gap-1.5 text-[12px] font-semibold text-ink-tertiary transition-colors duration-150 hover:text-brand-300"
              >
                <span>Compare all features & plans</span>
                <ArrowRight className="size-3" />
              </Link>
            ) : null}
          </div>
        </div>
      </div>
    </section>
  );
}

