import Link from "next/link";
import { ArrowRight, CheckCircle2, Sparkles } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";
import { SectionBadge } from "./SectionBadge";

export function CTASection() {
  const releases = getReleases();
  const mac = releases.find((r) => r.id === "mac");
  const windows = releases.find((r) => r.id === "windows");

  return (
    <section className="relative isolate px-4 py-12 md:px-8 md:py-16">
      <div className="mx-auto max-w-4xl">
        {/* ── Glassmorphic Hero Card ────────────────────────────────────── */}
        <div className="relative overflow-hidden rounded-3xl border border-white/[0.1] bg-gradient-to-b from-white/[0.04] via-[#090D14]/90 to-[#06080D]/95 px-6 py-10 text-center shadow-[0_24px_60px_-12px_rgba(0,0,0,0.8),0_0_0_1px_rgba(255,255,255,0.04)] backdrop-blur-2xl sm:px-12 sm:py-12 md:py-14">
          {/* Top specular glow & ambient radial lighting */}
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-12 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/50 to-transparent"
          />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute -top-24 left-1/2 h-56 w-[500px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_194_0/0.18),transparent_70%)]"
          />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-0 bg-lattice-brand opacity-25"
          />

          <div className="relative z-10 flex flex-col items-center">
            {/* Eyebrow badge */}
            <SectionBadge className="mb-5">Ready when you are</SectionBadge>

            {/* Headline */}
            <h2 className="font-display text-[clamp(1.9rem,4.5vw,2.85rem)] leading-[1.1] font-extrabold tracking-tight text-ink">
              Your next meeting is{" "}
              <span className="text-gradient-brand">already on the calendar.</span>
            </h2>

            {/* Description */}
            <p className="mt-3.5 max-w-lg text-[14px] leading-relaxed text-ink-secondary sm:text-[15px]">
              Install in seconds, paste your résumé, and let the real-time AI
              copilot assist you on your very next call. Free tier included.
            </p>

            {/* CTA buttons row */}
            <div className="mt-7 flex flex-col items-center justify-center gap-3 sm:flex-row">
              {mac?.status === "live" ? (
                <a
                  href={mac.href}
                  className="group relative inline-flex h-11 items-center justify-center gap-2 overflow-hidden rounded-full bg-brand-400 px-6 text-[13.5px] font-bold text-brand-fg shadow-[0_2px_16px_rgba(255,194,0,0.32)] transition-all duration-200 hover:bg-brand-300 hover:shadow-glow-brand hover:scale-[1.02] active:scale-[0.98]"
                >
                  <span
                    aria-hidden="true"
                    className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/30 to-transparent transition-transform duration-500 group-hover:translate-x-full"
                  />
                  <AppleIcon size={16} />
                  <span>Download for macOS</span>
                  <ArrowRight className="size-3.5 transition-transform duration-200 group-hover:translate-x-0.5" />
                </a>
              ) : null}

              {windows ? (
                <span className="inline-flex h-11 items-center justify-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-5 text-[13px] font-semibold text-ink-faint">
                  <WindowsIcon size={14} />
                  <span>Windows coming soon</span>
                </span>
              ) : null}
            </div>

            {/* Trust highlights pill row */}
            <div className="mt-6 flex flex-wrap items-center justify-center gap-x-5 gap-y-2 text-[12px] text-ink-tertiary">
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3.5 text-brand-400" />
                <span>No credit card required</span>
              </span>
              <span className="hidden sm:inline text-ink-faint">·</span>
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3.5 text-brand-400" />
                <span>Hybrid on-device transcription</span>
              </span>
              <span className="hidden sm:inline text-ink-faint">·</span>
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3.5 text-brand-400" />
                <span>Invisible to screen shares</span>
              </span>
            </div>

            {/* Compare plans link */}
            <Link
              href="/pricing"
              className="mt-6 inline-flex items-center gap-1.5 text-[12.5px] font-semibold text-ink-tertiary transition-colors duration-150 hover:text-brand-300"
            >
              <span>Compare all features & plans</span>
              <ArrowRight className="size-3" />
            </Link>
          </div>
        </div>
      </div>
    </section>
  );
}

