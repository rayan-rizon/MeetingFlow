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
        <div className="grid items-center gap-8 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)] lg:gap-16">
          <div className="min-w-0">
            <Image src="/logo.svg" alt="" width={40} height={40} unoptimized className="mb-6 size-10" />
            <h2 className="max-w-[18ch] font-display text-[clamp(2rem,4vw,3.5rem)] leading-[1.1] font-bold tracking-[-0.03em] text-white">{title ?? <>Your next meeting is already on the calendar.</>}</h2>
            <p className="mt-5 max-w-[48ch] text-base leading-relaxed text-ink-secondary">{description}</p>
            <ul className="mt-6 space-y-2.5 text-sm text-ink-secondary">
              {TRUST.map(({ icon: Icon, label }) => <li key={label} className="flex items-center gap-2"><Icon className="size-4 shrink-0 text-brand-300" />{label}</li>)}
            </ul>
          </div>
          <div className="min-w-0 border-t border-white/10 pt-6 lg:border-t-0 lg:border-l lg:pl-10 lg:pt-0">
            <p className="mb-4 text-sm font-semibold text-white">Get Meeting Flow</p>
            {mac?.status === "live" ? (
              <a href={mac.href} className="flex min-h-12 w-full items-center justify-center gap-2 rounded-xl bg-brand-400 px-4 py-3 text-sm font-bold text-brand-fg transition-colors hover:bg-brand-hover"><AppleIcon size={18} /><span>Download for macOS</span><ArrowRight className="size-4 shrink-0" /></a>
            ) : <Link href="/download" className="flex min-h-12 items-center justify-center rounded-xl bg-brand-400 px-4 font-semibold text-brand-fg">See available builds</Link>}
            {mac?.status === "live" && <p className="mt-3 text-xs leading-relaxed text-ink-secondary">{mac.requirement}</p>}
            {windows && <a href={windows.status === "live" ? windows.href : "/download#windows"} className="mt-4 flex min-h-11 items-center gap-2 text-sm text-ink-secondary hover:text-white"><WindowsIcon size={15} />{windows.status === "live" ? "Download for Windows" : "Windows — coming soon"}</a>}
            {showCompareLink && <Link href="/pricing" className="mt-4 inline-flex min-h-11 items-center gap-2 text-sm font-medium text-brand-300 hover:text-brand-200">See what paid plans add<ArrowRight className="size-4" /></Link>}
          </div>
        </div>
        </div>
        </BorderBeam>
      </div>
    </section>
  );
}
