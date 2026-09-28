"use client";

import Link from "next/link";
import { ArrowRight, CheckCircle2, EyeOff, Zap } from "lucide-react";
import { BorderBeam } from "border-beam";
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
  description = "Install in under a minute, add your meeting context or resume, and get private real-time answers on your very next call. Free plan included.",
  showCompareLink = true,
}: CTASectionProps = {}) {
  const releases = getReleases();
  const mac = releases.find((r) => r.id === "mac");
  const windows = releases.find((r) => r.id === "windows");

  return (
    <section id="cta-section" className="relative isolate overflow-hidden px-4 py-10 md:px-8 md:py-14">
      {/* ── Atmospheric background lighting ──────────────────────────── */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute left-1/2 top-1/2 h-[420px] w-[800px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.14),transparent_65%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-25" />
      </div>

      <div className="mx-auto max-w-4xl">
        {/* ── Compact Luxury Glass Master Card with BorderBeam ─────────── */}
        <BorderBeam size="line" colorVariant="mono" theme="dark" strength={0.4}>
          <div id="cta-master-card" className="relative overflow-hidden rounded-[28px] border border-white/[0.05] bg-gradient-to-b from-[#0c0c0e] to-[#040406] px-6 py-8 text-center shadow-[0_8px_32px_-4px_rgba(0,0,0,0.4),inset_0_1px_0_0_rgba(255,255,255,0.025)] backdrop-blur-3xl sm:px-10 sm:py-9 md:py-10">
            {/* Top specular glow */}
            <div
              aria-hidden="true"
              className="pointer-events-none absolute inset-x-10 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.08] to-transparent"
            />
            <div
              aria-hidden="true"
              className="pointer-events-none absolute -top-24 left-1/2 h-44 w-[480px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.15),transparent_65%)]"
            />

          <div className="relative z-10 flex flex-col items-center">
            {/* Eyebrow badge */}
            <span className="mb-3.5 inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-zinc-900/80 px-3.5 py-1 font-mono text-[10.5px] font-bold uppercase tracking-wider text-white shadow-[0_2px_8px_rgba(0,0,0,0.3)]">
              <span className="relative flex size-1.5">
                <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-75" />
                <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
              </span>
              <span>{badge}</span>
            </span>

            {/* Headline */}
            <h2 className="font-display text-[clamp(2.2rem,4.5vw,3.4rem)] font-extrabold leading-[1.08] tracking-[-0.03em] text-white text-balance">
              {title ?? (
                <>
                  <span className="block text-white">
                    Your next meeting is
                  </span>
                  <span className="block mt-0.5 text-gradient-brand">
                    already on the calendar.
                  </span>
                </>
              )}
            </h2>

            {/* Description */}
            <p className="mt-3.5 max-w-[54ch] text-[15px] leading-[1.6] text-ink-secondary sm:text-base text-pretty">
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
                <span className="inline-flex h-11 items-center justify-center gap-2 rounded-full border border-white/[0.05] bg-white/[0.02] px-5 text-[13px] font-medium text-ink-secondary">
                  <WindowsIcon size={14} className="shrink-0 text-ink-tertiary" />
                  <span>Windows build coming soon</span>
                </span>
              ) : null}
            </div>

            {/* Trust highlights pill row */}
            <div className="mt-5 flex flex-wrap items-center justify-center gap-x-5 gap-y-1.5 text-[11.5px] text-ink font-medium">
              <span className="inline-flex items-center gap-1.5">
                <CheckCircle2 className="size-3 text-brand-400" />
                <span>Free tier included · No card required</span>
              </span>
              <span className="hidden sm:inline text-white/20">·</span>
              <span className="inline-flex items-center gap-1.5">
                <EyeOff className="size-3 text-brand-400" />
                <span>100% Invisible to screen sharing</span>
              </span>
              <span className="hidden sm:inline text-white/20">·</span>
              <span className="inline-flex items-center gap-1.5">
                <Zap className="size-3 text-brand-400" />
                <span>Sub-second live streaming</span>
              </span>
            </div>

            {/* Secondary pricing link */}
            {showCompareLink ? (
              <Link
                href="/pricing"
                className="group mt-4 inline-flex items-center gap-1.5 text-[12px] font-semibold text-ink-secondary transition-colors duration-200 hover:text-brand-300"
              >
                <span>See what the paid plans add</span>
                <ArrowRight className="size-3 transition-transform duration-200 group-hover:translate-x-0.5" />
              </Link>
            ) : null}
          </div>
        </div>
      </BorderBeam>
    </div>
  </section>
  );
}


