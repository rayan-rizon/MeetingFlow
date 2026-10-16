import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { headers } from "next/headers";
import {
  ArrowRight,
  Clock,
  Plus,
  RefreshCw,
} from "lucide-react";
import { keywordsFor, pageMetadata } from "@/lib/seo";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { DownloadButton } from "@/components/site/download-button";
import { HeroAppReplicaClient } from "@/components/landing-primary/HeroAppReplicaClient";
import { LandingScrollReveal } from "@/components/landing-primary/LandingScrollReveal";
import { SectionHeading } from "@/components/landing-primary/SectionHeading";
import { detectPlatform, getReleases, type PlatformId } from "@/lib/downloads";

export const metadata: Metadata = pageMetadata({
  title: "Download Meeting Flow for Desktop",
  description:
    "Download Meeting Flow for your desktop. Check macOS and Windows availability, system requirements and installation instructions.",
  path: "/download",
  keywords: keywordsFor("download"),
});

const platformIcon: Record<PlatformId, typeof AppleIcon> = {
  mac: AppleIcon,
  windows: WindowsIcon,
};

/** The real floor for each build, shown on its card. */
const platformRequirements: Record<PlatformId, { label: string; value: string }[]> = {
  mac: [
    { label: "System", value: "macOS 14 Sonoma or later" },
    { label: "Chip", value: "Apple silicon (M1 or later)" },
    { label: "Memory", value: "8 GB, 16 GB recommended" },
    { label: "Disk space", value: "About 1.5 GB" },
    { label: "Permissions", value: "Microphone and system audio" },
  ],
  windows: [
    { label: "System", value: "Windows 10 (2004) or later; Windows 11 recommended" },
    { label: "Processor", value: "x64" },
    { label: "Memory", value: "8 GB, 16 GB recommended" },
    { label: "Disk space", value: "About 1.5 GB" },
    { label: "Permissions", value: "Microphone and system audio" },
  ],
};

const faqs = (windowsAvailable: boolean) => [
  {
    q: "Is Meeting Flow free to download?",
    a: "Yes. The app is free to install, and a free account includes enough credits to run a couple of real meetings. Paid plans only add more monthly AI credits and saved profiles — screen-share stealth is on every plan.",
  },
  {
    q: "Is it safe to install?",
    a: "Download Meeting Flow from this page. On Windows, open the installer; on macOS, move the app into Applications. Allow the audio permissions needed for the capture features you use.",
  },
  {
    q: "Does it run on Intel Macs?",
    a: "Not yet. The macOS app requires Apple silicon (M1 or later) running macOS 14 Sonoma or newer.",
  },
  {
    q: "How do updates work?",
    a: "Installed apps check for updates automatically. On Windows, updates download in the background and apply when you quit, so they do not interrupt a meeting. You can see release changes on the changelog.",
  },
  {
    q: "What leaves my computer?",
    a: "Cloud transcription sends audio to a speech provider; on-device transcription keeps audio local. Relevant transcript text, your selected profile and any window image you choose to capture are sent to AI providers. Read our privacy policy for details.",
  },
  {
    q: "How do I download the Windows app?",
    a: windowsAvailable
      ? "Choose Download for Windows on this page, then open the installer. Sign in with your Meeting Flow account; the same account and plan work on both platforms."
      : "The Windows download is being prepared. It will appear on this page when it is available, and the same account and plan will work on both platforms.",
  },
  {
    q: "How do I uninstall it?",
    a: "Quit Meeting Flow. On Windows, uninstall it from Settings → Apps. On macOS, drag it from Applications to the Trash. Your account and plan stay intact if you reinstall later.",
  },
];

/* ────────────────────────────────────────────────────────────────────────────
   Install step illustrations
   ──────────────────────────────────────────────────────────────────────────── */

const installSteps = [
  {
    title: "Open the download",
    body: "Open MeetingFlow.dmg from Downloads.",
    image: "/images/download/open-dmg-v1.webp",
  },
  {
    title: "Drag to Applications",
    body: "Move the app into Applications, then open it.",
    image: "/images/download/drag-app-v1.webp",
  },
  {
    title: "Allow audio access",
    body: "Enable microphone and system audio to hear both sides.",
    image: "/images/download/audio-access-v1.webp",
  },
  {
    title: "Sign in and start",
    body: "Start a meeting. Press ⌥ Space for the overlay.",
    image: "/images/download/start-meeting-v1.webp",
  },
];

const windowsInstallSteps = [
  { title: "Open the installer", body: "Open MeetingFlow-win-x64-Setup.exe from Downloads.", image: null },
  { title: "Install Meeting Flow", body: "The installer sets up the app and opens it for you.", image: null },
  { title: "Sign in", body: "Use your Meeting Flow account to access your plan and credits.", image: null },
  { title: "Choose your audio", body: "Select microphone or system audio, then start your session.", image: null },
];

/* ────────────────────────────────────────────────────────────────────────────
   Page
   ──────────────────────────────────────────────────────────────────────────── */

export default async function DownloadPage() {
  const headerList = await headers();
  const userAgent = headerList.get("user-agent") ?? "";
  const detected = detectPlatform(userAgent);
  const releases = getReleases();

  // Offer the visitor's own platform when it has a build; otherwise the
  // first build that exists. A Windows visitor still sees the Mac button,
  // but is told plainly where Windows stands right beneath it.
  const yours = releases.find((release) => release.id === detected) ?? null;
  const primary =
    yours?.status === "live"
      ? yours
      : (releases.find((release) => release.status === "live") ?? null);
  const unavailable = releases.filter((release) => release.status !== "live");
  const windowsAvailable = releases.some((release) => release.id === "windows" && release.status === "live");
  const steps = primary?.id === "windows" ? windowsInstallSteps : installSteps;

  return (
    <LandingScrollReveal>
      {/* ── Hero ────────────────────────────────────────────────────────── */}
      <section
        data-hero
        className="relative isolate overflow-hidden bg-grain px-6 pt-32 pb-16 md:px-10 md:pb-24"
      >
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          {/* Clean neutral specular sheen at the top */}
          <div className="absolute -top-40 left-1/2 h-[500px] w-[900px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_top,rgba(255,255,255,0.035),transparent_65%)]" />
          {/* Brand glow shifted down behind the interactive app preview & CTA */}
          <div
            data-hero-glow
            className="absolute top-96 left-1/2 h-[650px] w-[1100px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.15),transparent_65%)]"
          />
          <div className="absolute inset-0 bg-lattice opacity-30 [mask-image:radial-gradient(ellipse_at_center,black_50%,transparent_90%)]" />
          <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
        </div>

        <div data-hero-copy className="mx-auto flex max-w-content flex-col items-center text-center">
          {/* The brand mark, crisp against clean dark obsidian foundation */}
          <div
            className="animate-rise relative flex size-24 items-center justify-center"
            style={{ animationDelay: "40ms" }}
          >
            <Image
              src="/logo.svg"
              alt="Meeting Flow"
              width={88}
              height={88}
              unoptimized
              priority
              className="relative size-[88px] drop-shadow-[0_12px_28px_rgba(0,0,0,0.7)]"
            />
          </div>

          <h1
            className="animate-rise mt-9 font-display text-[clamp(2.6rem,6vw,4.2rem)] leading-[1.04] font-extrabold tracking-[-0.035em] text-balance text-ink"
            style={{ animationDelay: "120ms" }}
          >
            Download <span className="text-gradient-brand">Meeting Flow</span>
          </h1>
          <p
            className="animate-rise mx-auto mt-5 max-w-[52ch] text-[16px] leading-[1.65] text-pretty text-ink-secondary md:text-[17px]"
            style={{ animationDelay: "200ms" }}
          >
            Real-time answers, live transcription and guidance grounded in your
            documents and screen. Choose your platform below to download Meeting Flow.
          </p>

          <div className="animate-rise mt-9" style={{ animationDelay: "280ms" }}>
            {primary ? (
              <DownloadButton href={primary.href} platform={primary.id} name={primary.name} beta={primary.beta} />
            ) : (
              <span className="inline-flex h-14 items-center gap-2 rounded-full border border-hairline bg-white/[0.03] px-8 text-[15px] font-semibold text-ink-tertiary">
                <Clock className="size-4" />
                The first build is on its way
              </span>
            )}
          </div>

          {/* Build facts, the way every download page lists them */}
          <div
            className="animate-rise flex flex-wrap items-center justify-center gap-x-5 gap-y-2 text-[12.5px] text-ink-tertiary"
            style={{ animationDelay: "340ms" }}
          >
            {primary?.beta ? <span>{primary.version} · Beta release</span> : null}
            {primary ? <span>{primary.requirement}</span> : null}
            <span className="hidden text-white/15 sm:inline">|</span>
            <span className="inline-flex items-center gap-1.5">
              <RefreshCw className="size-3.5 text-brand-400" />
              Automatic updates
            </span>
            <span className="hidden text-white/15 sm:inline">|</span>
            <Link href="/changelog" className="font-semibold text-ink-secondary transition-colors hover:text-brand-300">
              Release notes
            </Link>
          </div>

          {unavailable.map((release) => {
            const Icon = platformIcon[release.id];
            return (
              <Link
                key={release.id}
                href={`#${release.id}`}
                className="animate-rise mt-5 inline-flex items-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.02] px-4 py-1.5 text-[12.5px] font-medium text-ink-secondary transition-colors hover:border-white/[0.12] hover:text-ink"
                style={{ animationDelay: "400ms" }}
              >
                <Icon size={13} className="text-ink-tertiary" />
                {release.id === detected
                  ? `On ${release.name}? Your build is coming soon`
                  : `${release.name} — coming soon`}
                <ArrowRight className="size-3" />
              </Link>
            );
          })}
        </div>

        {/* Product shot, tilting flat as it scrolls in */}
        <div className="mx-auto max-w-content [perspective:1600px]">
          <div data-hero-tilt className="will-change-transform">
            <HeroAppReplicaClient />
          </div>
        </div>
      </section>

      {/* ── Install steps ───────────────────────────────────────────────── */}
      <section id="install" className="mf-seam scroll-mt-24 px-6 py-24 md:px-10">
        <div className="mx-auto max-w-content">
          <SectionHeading
            badge="Install"
            title="Up and running"
            accent="in under a minute"
            description="Nothing to configure in a dashboard first — the app walks you through the rest on first launch."
          />

          <ol data-cascade className="mt-14 grid gap-5 sm:grid-cols-2 lg:grid-cols-4">
            {steps.map((step, i) => (
              <li key={step.title} className="flex">
                <article className="flex w-full flex-col overflow-hidden rounded-[24px] border border-white/[0.07] bg-[#101010]">
                  {step.image ? <div aria-hidden="true" className="relative aspect-[3/2] overflow-hidden border-b border-white/[0.04] bg-[#202020]">
                    <Image
                      src={step.image}
                      alt=""
                      fill
                      sizes="(max-width: 639px) calc(100vw - 48px), (max-width: 767px) calc((100vw - 68px) / 2), (max-width: 1023px) calc((100vw - 100px) / 2), (max-width: 1279px) calc((100vw - 140px) / 4), 285px"
                      loading="lazy"
                      className="object-cover"
                    />
                    {i === 1 ? (
                      <Image
                        src="/images/download/meeting-flow-app-icon-v1.webp"
                        alt=""
                        width={384}
                        height={384}
                        sizes="(max-width: 639px) 30vw, (max-width: 1023px) 15vw, 100px"
                        loading="lazy"
                        className="absolute top-[24%] left-[12%] w-[30%] -rotate-[8deg] drop-shadow-[0_12px_10px_rgba(0,0,0,0.25)]"
                      />
                    ) : null}
                  </div> : null}
                  <div className="flex flex-1 flex-col px-5 py-6 xl:px-6">
                    <p className="text-[11px] font-semibold tracking-[0.08em] text-brand-300 uppercase">
                      Step {i + 1}
                    </p>
                    <h3 className="mt-2 font-display text-[19px] leading-snug font-bold tracking-[-0.025em] text-ink">
                      {step.title}
                    </h3>
                    <p className="mt-2.5 text-[14.5px] leading-[1.65] text-pretty text-ink-secondary">
                      {step.body}
                    </p>
                  </div>
                </article>
              </li>
            ))}
          </ol>
        </div>
      </section>

      {/* ── System requirements, one card per platform ─────────────────── */}
      <section id="requirements" className="mf-seam scroll-mt-24 px-6 py-24 md:px-10">
        <div className="mx-auto max-w-content">
          <SectionHeading
            badge="System requirements"
            title="Runs on the computer"
            accent="you already have"
            description="Modest hardware and two audio permissions. Transcription works offline; answers need an internet connection."
          />

          <div data-cascade className="mx-auto mt-14 grid max-w-4xl gap-4 md:grid-cols-2">
            {releases.map((release) => {
              const Icon = platformIcon[release.id];
              const live = release.status === "live";
              const isYours = release.id === detected;

              return (
                <article
                  key={release.id}
                  id={release.id}
                  className={`relative flex scroll-mt-28 flex-col overflow-hidden rounded-[26px] border p-7 ${
                    live
                      ? "border-brand-400/30 bg-gradient-to-b from-brand-400/[0.07] to-[#0a0a0c]"
                      : "border-white/[0.06] bg-[#0a0a0c]"
                  }`}
                >
                  <div className="flex items-center gap-3.5">
                    <span
                      className={`flex size-11 items-center justify-center rounded-2xl border ${
                        live
                          ? "border-white/[0.12] bg-white/[0.05] text-white"
                          : "border-white/[0.06] bg-white/[0.02] text-ink-tertiary"
                      }`}
                    >
                      <Icon size={20} />
                    </span>
                    <div className="flex-1">
                      <h3 className="font-display text-[19px] font-bold tracking-[-0.02em] text-ink">
                        {release.name}
                      </h3>
                      {isYours ? (
                        <p className="text-[12px] text-brand-300">Your platform</p>
                      ) : null}
                    </div>
                    <span
                      className={`inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-[11.5px] font-semibold ${
                        live
                          ? "border-ok/30 bg-ok/10 text-ok"
                          : "border-white/[0.08] bg-white/[0.03] text-ink-tertiary"
                      }`}
                    >
                      <span className={`size-1.5 rounded-full ${live ? "bg-ok" : "bg-ink-faint"}`} />
                      {live ? (release.beta ? "Beta" : "Available") : "Coming soon"}
                    </span>
                  </div>

                  <dl className="mt-6 divide-y divide-white/[0.06] border-y border-white/[0.06]">
                    {platformRequirements[release.id].map((row) => (
                      <div key={row.label} className="flex items-center justify-between gap-4 py-3">
                        <dt className="text-[13px] text-ink-tertiary">{row.label}</dt>
                        <dd className="text-right text-[13.5px] text-ink">{row.value}</dd>
                      </div>
                    ))}
                  </dl>

                  <div className="mt-auto pt-6">
                    {live ? (
                      <a
                        href={release.href}
                        className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-[14px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
                      >
                        <Icon size={15} />
                        Download{release.beta ? " beta" : ""} for {release.name}
                      </a>
                    ) : (
                      <span className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.02] text-[13.5px] font-semibold text-ink-tertiary">
                        <Clock className="size-3.5" />
                        Coming soon
                      </span>
                    )}
                  </div>
                </article>
              );
            })}
          </div>
        </div>
      </section>

      {/* ── Download FAQ ────────────────────────────────────────────────── */}
      <section id="download-faq" className="mf-seam scroll-mt-24 px-6 py-24 md:px-10">
        <div className="mx-auto grid max-w-content gap-10 lg:grid-cols-[minmax(0,22rem)_minmax(0,1fr)] lg:gap-14">
          <div className="lg:sticky lg:top-24 lg:self-start">
            <SectionHeading
              align="left"
              badge="Before you install"
              title="Download"
              accent="questions"
              description="The things people ask most before installing. Anything else, the help center covers."
            >
              <Link
                href="/help"
                className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
              >
                Visit the help center
                <ArrowRight className="size-3.5" />
              </Link>
            </SectionHeading>
          </div>

          <div data-cascade className="space-y-3">
            {faqs(windowsAvailable).map((item) => (
              <details
                key={item.q}
                name="download-faq"
                className="group rounded-2xl border border-white/[0.05] bg-[#09080e]/80 p-5 transition-[border-color,background-color] duration-200 hover:border-white/[0.08] open:border-white/[0.09] open:bg-[#111017]"
              >
                <summary className="flex cursor-pointer list-none items-center justify-between gap-4 text-left [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-base font-bold tracking-[-0.015em] text-[#e6e6ec] group-open:text-white">
                    {item.q}
                  </span>
                  <Plus className="size-4 shrink-0 text-ink-tertiary transition-transform duration-300 group-open:rotate-45 group-open:text-brand-300" />
                </summary>
                <p className="mt-3 text-[14px] leading-[1.65] text-ink-secondary">{item.a}</p>
              </details>
            ))}
          </div>
        </div>
      </section>

      {/* ── Final download bar ──────────────────────────────────────────── */}
      {primary ? (
        <section className="px-6 pb-24 md:px-10">
          <div data-cascade className="mx-auto max-w-content">
            <div className="flex flex-col items-center gap-6 rounded-[28px] border border-white/[0.07] bg-gradient-to-r from-brand-400/[0.1] via-[#0a0a0c] to-[#0a0a0c] p-6 text-center sm:p-8 md:flex-row md:text-left">
              <Image
                src="/logo.svg"
                alt=""
                width={52}
                height={52}
                unoptimized
                className="size-[52px] shrink-0 drop-shadow-[0_4px_16px_rgba(0,0,0,0.7)]"
              />
              <div className="flex-1">
                <p className="font-display text-[22px] font-bold tracking-[-0.02em] text-ink">
                  Meeting Flow{primary.beta ? " Beta" : ""} for {primary.name}
                </p>
                <p className="mt-1 text-[13.5px] text-ink-tertiary">
                  {primary.requirement}
                </p>
              </div>
              <a
                href={primary.href}
                className="inline-flex h-12 items-center justify-center gap-2.5 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
              >
                {primary.id === "windows" ? <WindowsIcon size={16} /> : <AppleIcon size={16} />}
                Download{primary.beta ? " beta" : ""} for {primary.name}
              </a>
            </div>
          </div>
        </section>
      ) : null}
    </LandingScrollReveal>
  );
}
