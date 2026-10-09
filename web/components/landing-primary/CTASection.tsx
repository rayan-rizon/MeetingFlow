import Image from "next/image";
import Link from "next/link";
import { ArrowRight, EyeOff, RefreshCw, Video } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";

interface CTASectionProps {
  badge?: string;
  title?: React.ReactNode;
  description?: string;
  showCompareLink?: boolean;
}

const TRUST = [
  { icon: EyeOff, label: "Invisible on screen share" },
  { icon: Video, label: "Works with Zoom, Meet & Teams" },
  { icon: RefreshCw, label: "Automatic updates" },
];

/**
 * The closing ask, shaped like the end of every desktop-app page: the app
 * icon, one download button for the build that exists, an honest line for the
 * one that does not, and the requirements right under the button so nobody
 * downloads a DMG their Mac cannot open.
 *
 * The `data-cta-*` hooks are picked up by LandingScrollReveal on the home
 * page; elsewhere (pricing) the block simply renders in place.
 */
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
    <section
      id="cta-section"
      className="relative isolate overflow-hidden px-4 py-14 md:px-8 md:py-20"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="mf-aurora absolute top-1/2 left-1/2 h-[520px] w-[900px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.16),transparent_65%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-25" />
      </div>

      <div className="mx-auto max-w-5xl">
        <div data-cta-card className="will-change-transform">
          <BorderBeam size="line" colorVariant="mono" theme="dark" strength={0.4}>
            <div
              id="cta-master-card"
              className="relative overflow-hidden rounded-[28px] border border-white/[0.06] bg-gradient-to-b from-[#0d0d10] to-[#040406] px-6 py-8 shadow-[0_30px_80px_-30px_rgba(0,0,0,0.9),inset_0_1px_0_0_rgba(255,255,255,0.04)] sm:px-9 md:py-9"
            >
              {/* Card lighting */}
              <div
                aria-hidden="true"
                className="pointer-events-none absolute inset-x-10 top-0 h-px bg-gradient-to-r from-transparent via-white/[0.12] to-transparent"
              />
              <div
                aria-hidden="true"
                className="pointer-events-none absolute -top-32 -left-20 h-72 w-[520px] rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.16),transparent_65%)]"
              />
              <div
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 bg-lattice opacity-[0.12] [mask-image:radial-gradient(ellipse_at_top_left,black,transparent_65%)]"
              />

              <div className="relative z-10 grid items-center gap-7 text-center md:grid-cols-[minmax(0,1fr)_auto] md:gap-10 md:text-left">
                {/* ── Pitch: icon + headline ─────────────────────────────── */}
                <div className="flex flex-col items-center gap-5 md:flex-row md:items-start">
                  {/* The brand mark itself, lit from behind — no app-icon tile. */}
                  <div data-cta-icon className="relative flex size-16 shrink-0 items-center justify-center">
                    <div
                      aria-hidden="true"
                      className="mf-aurora absolute -inset-3 rounded-full bg-[radial-gradient(closest-side,rgba(255,85,0,0.35),transparent)] blur-md"
                    />
                    <Image
                      src="/logo.svg"
                      alt=""
                      width={56}
                      height={56}
                      unoptimized
                      className="relative size-14 drop-shadow-[0_6px_18px_rgba(255,85,0,0.45)]"
                    />
                  </div>

                  <div className="min-w-0">
                    <span
                      data-cta-item
                      className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-zinc-900/80 px-3 py-0.5 font-mono text-[10px] font-bold tracking-wider text-white uppercase"
                    >
                      <span className="relative flex size-1.5">
                        <span className="absolute inline-flex size-full animate-ping rounded-full bg-brand-400 opacity-75" />
                        <span className="relative inline-flex size-1.5 rounded-full bg-brand-400" />
                      </span>
                      <span>{badge}</span>
                    </span>

                    <h2
                      data-cta-item
                      className="mt-3 font-display text-[clamp(1.75rem,3.3vw,2.5rem)] leading-[1.08] font-extrabold tracking-[-0.03em] text-balance text-white"
                    >
                      {title ?? (
                        <>
                          <span className="block text-white">Your next meeting is</span>
                          <span className="block text-gradient-brand">already on the calendar.</span>
                        </>
                      )}
                    </h2>

                    <p
                      data-cta-item
                      className="mx-auto mt-3 max-w-[48ch] text-[14.5px] leading-[1.6] text-pretty text-ink-secondary md:mx-0"
                    >
                      {description}
                    </p>
                  </div>
                </div>

                {/* ── Download actions ──────────────────────────────────── */}
                <div data-cta-item className="flex flex-col items-center gap-2.5 md:items-end">
                  {mac?.status === "live" ? (
                    <span data-magnetic className="inline-flex w-full sm:w-auto">
                      <a
                        href={mac.href}
                        className="group relative inline-flex h-12 w-full items-center justify-center gap-2.5 overflow-hidden rounded-full bg-brand-400 px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-[background-color,box-shadow,scale] duration-200 hover:scale-[1.02] hover:bg-brand-hover hover:shadow-btn-3d-hover active:scale-[0.97] active:shadow-btn-3d-active sm:w-auto"
                      >
                        <span
                          aria-hidden="true"
                          className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/35 to-transparent transition-transform duration-700 group-hover:translate-x-full"
                        />
                        <AppleIcon size={17} className="relative -mt-0.5" />
                        <span className="relative whitespace-nowrap">Download for macOS</span>
                        <ArrowRight className="relative size-4 transition-transform duration-200 group-hover:translate-x-0.5" />
                      </a>
                    </span>
                  ) : (
                    <Link
                      href="/download"
                      className="inline-flex h-12 items-center justify-center gap-2 rounded-full bg-brand-400 px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d"
                    >
                      See available builds
                      <ArrowRight className="size-4" />
                    </Link>
                  )}

                  {windows && windows.status === "live" ? (
                    <a
                      href={windows.href}
                      className="inline-flex h-10 items-center justify-center gap-2 rounded-full border border-white/[0.1] bg-white/[0.04] px-5 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
                    >
                      <WindowsIcon size={14} />
                      Download for Windows
                    </a>
                  ) : windows ? (
                    <Link
                      href="/download#windows"
                      className="inline-flex items-center gap-1.5 text-[12.5px] font-medium text-ink-secondary transition-colors hover:text-ink"
                    >
                      <WindowsIcon size={12} className="text-ink-tertiary" />
                      Windows — coming soon
                    </Link>
                  ) : null}

                  {mac?.status === "live" ? (
                    <p className="max-w-[30ch] text-[11.5px] leading-snug text-ink-tertiary md:text-right">
                      {mac.requirement}
                    </p>
                  ) : null}
                </div>
              </div>

              {/* ── Trust row + pricing link ─────────────────────────────── */}
              <div
                data-cta-item
                className="relative z-10 mt-7 flex flex-col items-center gap-3 border-t border-white/[0.06] pt-5 md:flex-row md:justify-between"
              >
                <ul className="flex flex-wrap items-center justify-center gap-x-5 gap-y-2 text-[12px] font-medium text-ink-secondary md:justify-start">
                  {TRUST.map(({ icon: Icon, label }) => (
                    <li key={label} className="flex items-center gap-1.5 whitespace-nowrap">
                      <Icon className="size-3.5 shrink-0 text-brand-400" />
                      {label}
                    </li>
                  ))}
                </ul>

                {showCompareLink ? (
                  <Link
                    href="/pricing"
                    className="group inline-flex shrink-0 items-center gap-1.5 text-[12px] font-semibold text-ink-secondary transition-colors duration-200 hover:text-brand-300"
                  >
                    <span>See what paid plans add</span>
                    <ArrowRight className="size-3 transition-transform duration-200 group-hover:translate-x-0.5" />
                  </Link>
                ) : null}
              </div>
            </div>
          </BorderBeam>
        </div>
      </div>
    </section>
  );
}
