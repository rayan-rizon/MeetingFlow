import Image from "next/image";
import Link from "next/link";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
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
    <section id="cta-section" aria-label={badge} className="relative isolate overflow-hidden px-4 py-16 sm:px-6 md:px-10 lg:py-24">
      <div className="mx-auto max-w-content">
        <BorderBeam size="line" colorVariant="mono" theme="dark" strength={0.4}>
        <div className="relative isolate overflow-hidden rounded-3xl border border-white/10 bg-[#0b0b0d] p-6 sm:p-10 lg:p-12">
          <div aria-hidden="true" className="mf-aurora pointer-events-none absolute -top-32 -left-20 -z-10 h-72 w-[520px] rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.16),transparent_65%)]" />
        <div className="grid items-center gap-8 text-center lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)] lg:gap-16 lg:text-left">
          <div className="min-w-0">
            <Image src="/logo.svg" alt="" width={40} height={40} unoptimized className="mx-auto mb-5 size-11 lg:mx-0 lg:mb-6 lg:size-10" />
            <h2 className="mx-auto max-w-[18ch] font-display text-[clamp(1.9rem,7.4vw,3.5rem)] leading-[1.08] font-bold tracking-[-0.03em] text-balance text-white lg:mx-0">{title ?? <>Your next meeting is already on the calendar.</>}</h2>
            <p className="mx-auto mt-4 max-w-[46ch] text-[15px] leading-relaxed text-pretty text-ink-secondary sm:text-base lg:mx-0 lg:mt-5">{description}</p>
            {/* Chips on phones, a quiet list beside the download on desktop */}
            <ul className="mt-6 flex flex-wrap justify-center gap-2 text-[13px] text-ink-secondary lg:flex-col lg:items-start lg:gap-2.5 lg:text-sm">
              {TRUST.map(({ icon: Icon, label }) => (
                <li key={label} className="flex items-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 lg:rounded-none lg:border-0 lg:bg-transparent lg:p-0">
                  <Icon className="size-4 shrink-0 text-brand-300" />
                  {label}
                </li>
              ))}
            </ul>
          </div>
          <div className="min-w-0 border-t border-white/10 pt-7 lg:border-t-0 lg:border-l lg:pt-0 lg:pl-10">
            <p className="mb-4 hidden text-sm font-semibold text-white lg:block">Get Meeting Flow</p>
            {mac?.status === "live" ? (
              <a href={mac.href} className={`${downloadButtonClassName} min-h-13 w-full gap-2 px-4 py-3 text-[15px]`}><span aria-hidden="true" className="pointer-events-none absolute inset-0 -translate-x-full rounded-full bg-gradient-to-r from-transparent via-white/25 to-transparent transition-transform duration-500 group-hover:translate-x-full" /><AppleIcon size={18} className="relative -top-0.5" /><span className="relative">Download for macOS</span><ArrowRight className="relative size-4 shrink-0 transition-transform duration-200 group-hover:translate-x-0.5" /></a>
            ) : <Link href="/download" className={`${downloadButtonClassName} min-h-13 w-full px-4 text-[15px]`}>See available builds</Link>}
            {mac?.status === "live" && <p className="mt-3 text-xs leading-relaxed text-ink-secondary">{mac.requirement}</p>}
            <div className="mt-5 flex flex-wrap items-center justify-center gap-x-6 gap-y-1 lg:mt-4 lg:flex-col lg:items-start lg:gap-0">
              {windows && <a href={windows.status === "live" ? windows.href : "/download#windows"} className="flex min-h-11 items-center gap-2 text-sm text-ink-secondary hover:text-white"><WindowsIcon size={15} />{windows.status === "live" ? "Download for Windows" : "Windows coming soon"}</a>}
              {showCompareLink && <Link href="/pricing" className="inline-flex min-h-11 items-center gap-1.5 text-sm font-medium text-brand-300 hover:text-brand-200">See paid plans<ArrowRight className="size-4" /></Link>}
            </div>
          </div>
        </div>
        </div>
        </BorderBeam>
      </div>
    </section>
  );
}
