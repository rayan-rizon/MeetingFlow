import Link from "next/link";
import { ArrowRight, CheckCircle2, EyeOff, Zap } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";

interface CTASectionProps {
  badge?: string;
  title?: React.ReactNode;
  description?: string;
  showCompareLink?: boolean;
}

export function CTASection({
  badge = "Ready for your next call",
  title,
  description = "Install in under 60 seconds, connect your resume, and let the real-time AI copilot assist you on your very next call. Free tier included.",
  showCompareLink = true,
}: CTASectionProps = {}) {
  const releases = getReleases();
  const mac = releases.find((r) => r.id === "mac");
  const windows = releases.find((r) => r.id === "windows");

  return (
    <section className="relative isolate overflow-hidden px-4 py-10 md:px-8 md:py-14">
      {/* ── Atmospheric background lighting ──────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute left-1/2 top-1/2 h-[420px] w-[800px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.14),transparent_65%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-25" />
      </div>

      <div className="mx-auto max-w-4xl">
        {/* ── Compact Luxury Glass Master Card ─────────────────────────── */}
        <div className="relative overflow-hidden rounded-[28px] border border-white/[0.1] bg-gradient-to-b from-[#141216]/95 via-[#0d0c0f]/98 to-[#060608] px-6 py-8 text-center shadow-[0_24px_60px_-14px_rgba(0,0,0,0.95),0_0_0_1px_rgba(255,85,0,0.06)] backdrop-blur-3xl sm:px-10 sm:py-9 md:py-10">
          {/* Top specular glow & ambient beam sweep */}
          <div
            aria-hidden="true"
            className="pointer-events-none absolute inset-x-10 top-0 h-px bg-gradient-to-r from-transparent via-[#ff9858]/50 to-transparent"
          />
          <div
            aria-hidden="true"
            className="mf-animate-beam pointer-events-none absolute inset-x-0 top-0 h-px bg-gradient-to-r from-transparent via-brand-400/80 to-transparent"
          />
          <div
            aria-hidden="true"
            className="pointer-events-none absolute -top-24 left-1/2 h-44 w-[480px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.18),transparent_65%)]"
          />

          <div className="relative z-10 flex flex-col items-center">
            {/* Eyebrow badge */}
            <span className="mb-3.5 inline-flex items-center gap-1.5 rounded-full border border-brand-400/30 bg-brand-400/10 px-3.5 py-1 font-mono text-[10.5px] font-bold uppercase tracking-wider text-brand-300 shadow-[0_0_14px_rgba(255,85,0,0.15)]">
              <span className="relative flex size-1.5">
                <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-75" />
                <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
              </span>
              <span>{badge}</span>
            </span>

            {/* Headline */}
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.04] tracking-[-0.035em] text-ink text-balance">
              {title ?? (
                <>
                  <span className="block text-ink">
                    Your next meeting is
                  </span>
                  <span className="block mt-0.5 bg-gradient-to-r from-[#ffb37a] via-[#ff5500] to-[#e63900] bg-clip-text text-transparent">
                    already on the calendar.
                  </span>
                </>
              )}
            </h2>

            {/* Description */}
            <p className="mt-3 max-w-lg text-[13.5px] leading-relaxed text-ink-secondary sm:text-[14.5px] text-pretty">
              {description}
            </p>

            {/* CTA action buttons */}
            <div className="mt-6 flex flex-col items-center justify-center gap-3 sm:flex-row">
              {mac?.status === "live" ? (
                <a
                  href={mac.href}
                  className="group relative inline-flex h-11 items-center justify-center gap-2.5 overflow-hidden rounded-full bg-brand-400 px-7 text-[14px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:bg-brand-hover hover:shadow-btn-3d-hover hover:scale-[1.01] active:scale-[0.96] active:shadow-btn-3d-active cursor-pointer"
                >
                  <span
                    aria-hidden="true"
                    className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/35 to-transparent transition-transform duration-700 group-hover:translate-x-full"
                  />
                  <span className="flex size-5 shrink-0 items-center justify-center">
                    <AppleIcon size={18} />
                  </span>
                  <span className="whitespace-nowrap leading-none">Download for macOS</span>
                  <span className="flex size-5 shrink-0 items-center justify-center">
                    <ArrowRight className="size-4 transition-transform duration-200 group-hover:translate-x-0.5" />
                  </span>
                </a>
              ) : null}

              {windows ? (
                <span className="inline-flex h-11 items-center justify-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-5 text-[13px] font-medium text-ink-tertiary">
                  <WindowsIcon size={14} className="shrink-0 text-ink-faint" />
                  <span>Windows build coming soon</span>
                </span>
              ) : null}
            </div>

            {/* Trust highlights pill row */}
            <div className="mt-5 flex flex-wrap items-center justify-center gap-x-5 gap-y-1.5 text-[11.5px] text-ink-secondary">
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3 text-brand-400" />
                <span>Free tier included · No card required</span>
              </span>
              <span className="hidden sm:inline text-white/10">·</span>
              <span className="inline-flex items-center gap-1.5">
                <EyeOff className="size-3 text-brand-400" />
                <span>100% Invisible to screen sharing</span>
              </span>
              <span className="hidden sm:inline text-white/10">·</span>
              <span className="inline-flex items-center gap-1.5">
                <Zap className="size-3 text-brand-400" />
                <span>Sub-second live streaming</span>
              </span>
            </div>

            {/* Secondary pricing link */}
            {showCompareLink ? (
              <Link
                href="/pricing"
                className="group mt-4 inline-flex items-center gap-1.5 text-[12px] font-semibold text-ink-tertiary transition-colors duration-200 hover:text-brand-300"
              >
                <span>See what the paid plans add</span>
                <ArrowRight className="size-3 transition-transform duration-200 group-hover:translate-x-0.5" />
              </Link>
            ) : null}
          </div>
        </div>
      </div>
    </section>
  );
}


