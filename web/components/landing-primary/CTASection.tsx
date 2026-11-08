"use client";

import { BrandMark } from "@/components/brand-mark";

import Link from "next/link";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import { ArrowRight, EyeOff, Video } from "lucide-react";
import { BorderBeam } from "@/components/ui/landing-effects";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getDownloadPageHref, getReleases } from "@/lib/downloads";
import { useTheme } from "@/components/theme-provider";

interface CTASectionProps {
  badge?: string;
  title?: React.ReactNode;
  description?: string;
  showCompareLink?: boolean;
}
const TRUST = [
  { icon: EyeOff, label: "Invisible on screen share" },
  { icon: Video, label: "Works with Zoom, Meet & Teams" },
];

export function CTASection({
  badge = "Ready for your next call",
  title,
  description = "Install in under a minute, add your meeting context or resume, and get private real-time answers on your very next call. Free plan included.",
  showCompareLink = true,
}: CTASectionProps = {}) {
  const { theme } = useTheme();
  const releases = getReleases();
  const mac = releases.find((r) => r.id === "mac");
  const windows = releases.find((r) => r.id === "windows");
  return (
    <section id="cta-section" aria-label={badge} className="relative isolate overflow-hidden px-4 py-16 sm:px-6 md:px-10 lg:py-24">
      <div className="mx-auto max-w-content">
        <BorderBeam
          size="line"
          colorVariant={theme === "light" ? "sunset" : "mono"}
          theme={theme === "light" ? "light" : "dark"}
          strength={theme === "light" ? 0.6 : 0.4}
        >
        <div className="relative isolate overflow-hidden rounded-3xl border border-white/10 bg-[#0b0b0d] p-6 sm:p-10 lg:p-12 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-gradient-to-br [html[data-theme=light]_&]:from-[#FFF7ED] [html[data-theme=light]_&]:via-white [html[data-theme=light]_&]:to-[#FFEDD5] [html[data-theme=light]_&]:shadow-[0_20px_60px_-15px_rgba(255,85,0,0.15),0_4px_16px_rgba(0,0,0,0.04)]">
          <div
            aria-hidden="true"
            className="mf-aurora pointer-events-none absolute -top-32 -left-20 -z-10 h-72 w-[520px] rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.16),transparent_65%)] blur-2xl [html[data-theme=light]_&]:bg-[radial-gradient(ellipse_at_center,rgba(255,140,66,0.22),rgba(255,180,100,0.14)_35%,rgba(255,85,0,0.06)_65%,transparent_80%)] [html[data-theme=light]_&]:blur-3xl [html[data-theme=light]_&]:opacity-90"
          />
        <div className="grid items-center gap-8 text-center lg:grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)] lg:items-stretch lg:gap-12 lg:text-left">
          <div className="min-w-0">
            <div className="mb-5 flex items-center justify-center gap-2.5 lg:mb-6 lg:justify-start">
              <BrandMark alt="" size={40} className="size-10" />
              <span className="font-display text-[19px] font-bold tracking-[-0.02em] text-white [html[data-theme=light]_&]:text-[#171717]">Meeting Flow</span>
            </div>
            <h2 className="mx-auto max-w-[18ch] font-display text-[clamp(2.25rem,7.5vw,3.5rem)] leading-[1.08] font-bold tracking-[-0.03em] text-balance text-white [html[data-theme=light]_&]:text-[#171717] lg:mx-0">{title ?? <>Walk into your next call ready.</>}</h2>
            <p className="mx-auto mt-4 max-w-[46ch] text-[15px] leading-relaxed text-pretty text-ink-secondary sm:text-base lg:mx-0 lg:mt-5">{description}</p>
            {/* One wrapped row of chips at every size */}
            <ul className="mt-6 flex flex-wrap justify-center gap-2 text-[13px] text-ink-secondary lg:justify-start">
              {TRUST.map(({ icon: Icon, label }) => (
                <li key={label} className="flex items-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white/90 [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-xs">
                  <Icon className="size-4 shrink-0 text-brand-300 [html[data-theme=light]_&]:text-brand-600" />
                  {label}
                </li>
              ))}
            </ul>
          </div>
          <div className="flex min-w-0 flex-col justify-center border-t border-white/10 pt-7 lg:border-t-0 lg:border-l lg:pt-0 lg:pl-12 [html[data-theme=light]_&]:border-black/[0.08]">
            <p className="mb-4 hidden text-[13px] font-semibold tracking-[0.02em] text-ink-secondary lg:block [html[data-theme=light]_&]:text-[#171717]">Get Meeting Flow</p>
            {mac?.status === "live" ? (
              <Link href={getDownloadPageHref("mac")} className={`${downloadButtonClassName} min-h-11 sm:min-h-13 w-full gap-2 px-5 sm:px-6 py-2.5 sm:py-3 text-[14px] sm:text-[15px]`}><span aria-hidden="true" className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full" /><AppleIcon size={16} className="relative -top-0.5 sm:size-[18px]" /><span className="relative">Download for macOS</span><ArrowRight className="relative size-4 shrink-0 transition-transform duration-200 group-hover:translate-x-0.5" /></Link>
            ) : <Link href="/download" className={`${downloadButtonClassName} min-h-11 sm:min-h-13 w-full px-5 sm:px-6 py-2.5 sm:py-3 text-[14px] sm:text-[15px]`}>See available builds</Link>}
            {mac?.status === "live" && <p className="mt-3 text-center text-xs leading-relaxed text-pretty text-ink-secondary lg:text-left">{mac.requirement}</p>}
            <div className="mt-4 flex flex-col divide-y divide-white/[0.06] border-t border-white/[0.06] text-[13px] sm:text-sm lg:mt-5 [html[data-theme=light]_&]:divide-black/[0.06] [html[data-theme=light]_&]:border-black/[0.06]">
              {windows && <Link href={windows.status === "live" ? getDownloadPageHref("windows") : "/download#windows"} className="flex min-h-11 items-center gap-2.5 text-ink-secondary transition-colors duration-150 hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]"><WindowsIcon size={15} />{windows.status === "live" ? "Download for Windows" : "Windows coming soon"}</Link>}
              {showCompareLink && <Link href="/pricing" className="group/plans flex min-h-11 items-center justify-between gap-1.5 font-medium text-brand-300 transition-colors duration-150 hover:text-brand-200 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:hover:text-brand-700">See paid plans<ArrowRight className="size-4 transition-transform duration-200 ease-out group-hover/plans:translate-x-0.5" /></Link>}
            </div>
          </div>
        </div>
        </div>
        </BorderBeam>
      </div>
    </section>
  );
}
