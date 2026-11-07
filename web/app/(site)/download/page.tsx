import type { Metadata } from "next";
import Image from "next/image";
import Link from "next/link";
import { headers } from "next/headers";
import {
  ArrowRight,
  Clock,
  Plus,
} from "lucide-react";
import { keywordsFor, pageMetadata } from "@/lib/seo";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { DownloadButton } from "@/components/site/download-button";
import { LandingScrollReveal } from "@/components/landing-primary/LandingScrollReveal";
import { SectionBadge } from "@/components/landing-primary/SectionBadge";
import { SectionHeading } from "@/components/landing-primary/SectionHeading";
import { getInstallerDownloadHref, detectPlatform, getReleases, type PlatformId } from "@/lib/downloads";

export const metadata: Metadata = pageMetadata({
  title: "Download for Desktop",
  ogTitle: "Download Meeting Flow for Desktop",
  description:
    "Get Meeting Flow for live AI answers and transcription. Check macOS and Windows availability, system requirements, and installation instructions.",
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
    q: "What does the free plan include?",
    a: "Installing is free, and a free account includes enough credits to run a couple of real meetings. Paid plans add more monthly AI credits and saved profiles. Screen-share stealth is on every plan.",
  },
  {
    q: "Will other people see it when I share my screen?",
    a: "The overlay is excluded from screen shares, recordings and screenshots using the operating system's own window-capture flag. Some conferencing tools handle this differently, so run one test share in your tool before an important call.",
  },
  {
    q: "Does it work with Zoom, Google Meet and Teams?",
    a: "Yes. Meeting Flow listens to your computer's audio rather than joining the call, so it works with any app that plays sound, and nothing shows up in the participant list.",
  },
  {
    q: "What permissions does it ask for, and why?",
    a: "Microphone access to hear you, and system audio access to hear the other side. It does not need camera access. Screen capture is only used when you choose to send a window to the AI.",
  },
  {
    q: "What leaves my computer?",
    a: "Cloud transcription sends audio to a speech provider; on-device transcription keeps audio local. Relevant transcript text, your selected profile and any window image you choose to capture are sent to AI providers to write answers. See the privacy policy for the full list.",
  },
  {
    q: "Is the installer safe?",
    a: "Only download from this page. The macOS app is signed with our Apple Developer ID and notarized by Apple, so Gatekeeper opens it without warnings. It checks for updates itself, so you never need to download it from anywhere else.",
  },
  {
    q: "Which computers are supported?",
    a: windowsAvailable
      ? "Apple silicon Macs (M1 or later) on macOS 14 Sonoma or newer, and 64-bit Windows 10 (2004) or later. Intel Macs are not supported. The same account and plan work on both platforms."
      : "Apple silicon Macs (M1 or later) on macOS 14 Sonoma or newer. Intel Macs are not supported. The Windows app is being prepared, and the same account and plan will work on both.",
  },
  {
    q: "How do updates and uninstalling work?",
    a: "Updates download automatically and never interrupt a meeting; the changelog lists what changed. To uninstall, quit the app, then remove it from Settings → Apps on Windows or drag it to the Trash on macOS. Your account and plan stay intact if you reinstall.",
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

export default async function DownloadPage({
  searchParams,
}: {
  searchParams?: Promise<{ os?: string }>;
}) {
  const headerList = await headers();
  const userAgent = headerList.get("user-agent") ?? "";
  const params = searchParams ? await searchParams : {};
  const requested = params.os?.startsWith("mac")
    ? "mac"
    : params.os?.startsWith("win")
      ? "windows"
      : null;
  const detected = requested ?? detectPlatform(userAgent);
  const releases = getReleases();

  const yours = releases.find((release) => release.id === detected) ?? null;
  const primary =
    detected ? (yours?.status === "live" ? yours : null) : (releases.find((release) => release.status === "live") ?? null);
  const unavailable = releases.filter((release) => release.status !== "live");
  const windowsAvailable = releases.some((release) => release.id === "windows" && release.status === "live");
  const steps = primary?.id === "windows" ? windowsInstallSteps : installSteps;
  const autoStart = Boolean(requested && primary);

  return (
    <LandingScrollReveal>
      {/* ── Hero ────────────────────────────────────────────────────────── */}
      <section
        data-hero
        className="relative isolate overflow-hidden bg-[#030305] bg-grain px-6 pt-32 pb-20 md:px-10 md:pb-28 [html[data-theme=light]_&]:bg-[#FFF7ED]"
      >
        {/* ── Section Atmosphere & Depth ────────────────────────────────── */}
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
          {/* Top ambient brand aura */}
          <div className="absolute -top-28 left-1/2 h-[520px] w-[960px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_top,rgba(255,85,0,0.11),transparent_70%)] blur-2xl" />
          {/* Central pedestal stage lighting */}
          <div className="absolute top-1/2 left-1/2 h-[600px] w-[850px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(circle,rgba(33,34,53,0.38),transparent_70%)] blur-3xl [html[data-theme=light]_&]:opacity-0" />
          {/* Architectural dot lattice with smooth radial vignette */}
          <div className="absolute inset-0 bg-lattice opacity-25 [mask-image:radial-gradient(ellipse_at_center,black_45%,transparent_80%)]" />
          {/* Bottom fade into next section */}
          <div className="absolute inset-x-0 bottom-0 h-44 bg-gradient-to-t from-[#030305] to-transparent [html[data-theme=light]_&]:from-[#FFF7ED]" />
        </div>

        <div data-hero-copy className="mx-auto flex max-w-content flex-col items-center text-center">
          {/* Eyebrow badge (Single badge, adaptive state) */}
          <div className="animate-rise" style={{ animationDelay: "40ms" }}>
            <SectionBadge>{autoStart ? "Download started" : "Official desktop client"}</SectionBadge>
          </div>

          {autoStart ? (
            <h1
              className="animate-rise mt-6 font-display text-[clamp(2.4rem,6vw,4.2rem)] leading-[1.06] font-extrabold tracking-[-0.035em] text-balance text-ink"
              style={{ animationDelay: "80ms" }}
            >
              Thanks for downloading.
              <span className="mt-2 block"><span className="text-gradient-brand">A few steps left.</span></span>
            </h1>
          ) : (
            <h1
              className="animate-rise mt-6 font-display text-[clamp(2.4rem,6vw,4.2rem)] leading-[1.06] font-extrabold tracking-[-0.035em] text-balance text-ink"
              style={{ animationDelay: "80ms" }}
            >
              Download <span className="text-gradient-brand">Meeting Flow</span>
            </h1>
          )}

          <p
            className="animate-rise mx-auto mt-4 max-w-[48ch] text-[16px] leading-[1.65] text-pretty text-ink-secondary md:text-[17.5px]"
            style={{ animationDelay: "180ms" }}
          >
            {autoStart
              ? "Your download starts by itself. If it did not, start it yourself below."
              : "Real-time AI answers, live transcription, and guidance grounded in your documents and screen. Free plan included."}
          </p>

          {/* Primary CTA button with hero scaling */}
          <div className="animate-rise mt-8 flex flex-col items-center" style={{ animationDelay: "240ms" }}>
            {primary ? (
              <div className="flex flex-col items-center gap-3">
                <DownloadButton href={getInstallerDownloadHref(primary.id)} platform={primary.id} name={primary.name} autoStart={autoStart} size="hero" />

                <p className="text-xs text-ink-tertiary">
                  {primary.requirement}
                </p>
              </div>
            ) : (
              <span className="inline-flex h-14 items-center gap-2 rounded-full border border-hairline bg-white/[0.03] px-8 text-[15px] font-semibold text-ink-tertiary">
                <Clock className="size-4" />
                {yours ? `${yours.name} download is coming soon` : "Desktop downloads are coming soon"}
              </span>
            )}
          </div>

          {/* Secondary platforms & alternatives */}
          <div className="animate-rise mt-6 flex flex-wrap items-center justify-center gap-2.5" style={{ animationDelay: "300ms" }}>
            {unavailable.map((release) => {
              const Icon = platformIcon[release.id];
              return (
                <Link
                  key={release.id}
                  href={`#${release.id}`}
                  className="inline-flex items-center gap-2 rounded-full border border-white/[0.08] bg-white/[0.03] px-4 py-2 text-[12.5px] font-medium text-ink-secondary transition-all duration-200 hover:border-white/20 hover:bg-white/[0.06] hover:text-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:text-[#171717]"
                >
                  <Icon size={14} className="text-ink-tertiary" />
                  <span>{release.name} (x64) · Coming soon</span>
                  <ArrowRight className="size-3 text-ink-faint" />
                </Link>
              );
            })}
            <Link
              href="/pricing"
              className="inline-flex items-center gap-1.5 rounded-full border border-white/[0.08] bg-white/[0.03] px-4 py-2 text-[12.5px] font-medium text-ink-secondary transition-all duration-200 hover:border-white/20 hover:bg-white/[0.06] hover:text-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:text-[#52525B] [html[data-theme=light]_&]:shadow-xs [html[data-theme=light]_&]:hover:text-[#171717]"
            >
              <span>View plans & pricing</span>
              <ArrowRight className="size-3 text-ink-faint" />
            </Link>
          </div>

        </div>
      </section>

      {/* ── Install steps ───────────────────────────────────────────────── */}
      <section
        id="install"
        className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4.5 py-14 sm:px-6 sm:py-20 md:px-10 md:py-24 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white"
      >
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
          <div className="absolute top-1/2 left-1/2 h-[500px] w-[900px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.05),transparent_70%)] blur-2xl" />
          <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_40%,transparent_75%)]" />
        </div>

        <div className="mx-auto max-w-content">
          <SectionHeading
            badge="Install"
            title="Up and running"
            accent="in under a minute"
            description="Nothing to configure in a dashboard first — the app walks you through the rest on first launch."
          />

          <ol data-cascade className="mt-8 grid gap-4 sm:mt-12 sm:grid-cols-2 lg:grid-cols-4 sm:gap-5">
            {steps.map((step, i) => (
              <li key={step.title} className="flex">
                <article className="group flex w-full flex-col overflow-hidden rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0c0c10] to-[#070709] shadow-card transition-[transform,box-shadow,border-color] duration-200 ease-out hover:border-white/[0.16] hover:shadow-panel hover:-translate-y-1 active:scale-[0.98] sm:rounded-[24px] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_4px_24px_rgba(0,0,0,0.04)] [html[data-theme=light]_&]:hover:border-brand-400/30">
                  {step.image ? (
                    <div aria-hidden="true" className="relative aspect-[16/10] overflow-hidden border-b border-white/[0.06] bg-[#111116] sm:aspect-[3/2] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED]">
                      <Image
                        src={step.image}
                        alt=""
                        fill
                        sizes="(max-width: 639px) calc(100vw - 48px), (max-width: 767px) calc((100vw - 68px) / 2), (max-width: 1023px) calc((100vw - 100px) / 2), (max-width: 1279px) calc((100vw - 140px) / 4), 285px"
                        loading="lazy"
                        className="object-cover transition-transform duration-500 ease-out group-hover:scale-[1.03]"
                      />
                      {i === 1 ? (
                        <Image
                          src="/images/download/meeting-flow-app-icon-v1.webp"
                          alt=""
                          width={384}
                          height={384}
                          sizes="(max-width: 639px) 30vw, (max-width: 1023px) 15vw, 100px"
                          loading="lazy"
                          className="absolute top-[24%] left-[12%] w-[30%] -rotate-[8deg] drop-shadow-[0_12px_10px_rgba(0,0,0,0.35)]"
                        />
                      ) : null}
                    </div>
                  ) : null}
                  <div className="flex flex-1 flex-col px-5 py-5 sm:px-5 sm:py-6 xl:px-6">
                    <p className="text-[10.5px] font-semibold tracking-[0.08em] text-brand-300 uppercase sm:text-[11px] [html[data-theme=light]_&]:text-brand-600">
                      Step {i + 1}
                    </p>
                    <h3 className="mt-1 font-display text-[17px] leading-snug font-bold tracking-[-0.02em] text-ink sm:mt-2 sm:text-[19px] sm:tracking-[-0.025em]">
                      {step.title}
                    </h3>
                    <p className="mt-1.5 text-[13.5px] leading-[1.6] text-pretty text-ink-secondary sm:mt-2.5 sm:text-[14.5px] sm:leading-[1.65]">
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
      <section
        id="requirements"
        className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#020204] bg-grain px-4.5 py-14 sm:px-6 sm:py-20 md:px-10 md:py-24 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFF7ED]"
      >
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
          <div className="absolute top-1/3 right-1/4 h-[550px] w-[550px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.05),transparent_70%)] blur-3xl" />
          <div className="absolute top-2/3 left-1/4 h-[550px] w-[550px] rounded-full bg-[radial-gradient(circle,rgba(33,34,53,0.35),transparent_70%)] blur-3xl [html[data-theme=light]_&]:opacity-0" />
          <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_40%,transparent_75%)]" />
        </div>

        <div className="mx-auto max-w-content">
          <SectionHeading
            badge="System requirements"
            title="Runs on the computer"
            accent="you already have"
            description="Modest hardware and two audio permissions. Transcription works offline; answers need an internet connection."
          />

          <div data-cascade className="mx-auto mt-8 grid max-w-4xl gap-4 sm:mt-14 sm:gap-5 md:grid-cols-2">
            {releases.map((release) => {
              const Icon = platformIcon[release.id];
              const live = release.status === "live";
              const isYours = release.id === detected;

              return (
                <article
                  key={release.id}
                  id={release.id}
                  className={`group relative flex scroll-mt-28 flex-col overflow-hidden rounded-[22px] border p-5 shadow-card transition-all duration-300 hover:shadow-panel hover:-translate-y-0.5 sm:rounded-[26px] sm:p-7 ${
                    live
                      ? "border-brand-400/35 bg-gradient-to-b from-brand-400/[0.08] via-[#0c0c0f] to-[#070709] [html[data-theme=light]_&]:border-brand-500/40 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel"
                      : "border-white/[0.08] bg-gradient-to-b from-[#0c0c10] to-[#070709] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-card"
                  }`}
                >
                  <div className="flex items-center gap-3.5">
                    <span
                      className={`flex size-11 items-center justify-center rounded-2xl border ${
                        live
                          ? "border-white/[0.12] bg-white/[0.05] text-white [html[data-theme=light]_&]:border-brand-500/30 [html[data-theme=light]_&]:bg-brand-50 [html[data-theme=light]_&]:text-brand-600"
                          : "border-white/[0.06] bg-white/[0.02] text-ink-tertiary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B]"
                      }`}
                    >
                      <Icon size={20} />
                    </span>
                    <div className="flex-1">
                      <h3 className="font-display text-[19px] font-bold tracking-[-0.02em] text-ink">
                        {release.name}
                      </h3>
                      {isYours ? (
                        <p className="text-[12px] font-medium text-brand-300 [html[data-theme=light]_&]:text-brand-600">Your platform</p>
                      ) : null}
                    </div>
                    <span
                      className={`inline-flex h-6 items-center gap-1.5 rounded-full border px-2.5 text-[11px] font-semibold uppercase tracking-[0.06em] shadow-[inset_0_1px_0_0_rgba(255,255,255,0.06)] ${
                        live
                          ? "border-ok/30 bg-ok/10 text-ok"
                          : "border-white/[0.08] bg-white/[0.03] text-ink-tertiary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03]"
                      }`}
                    >
                      <span className={`size-1.5 rounded-full ${live ? "bg-ok shadow-[0_0_6px_rgba(52,211,153,0.5)]" : "bg-ink-faint"}`} />
                      <span className="leading-none">{live ? (release.beta ? "Beta" : "Available") : "Coming soon"}</span>
                    </span>
                  </div>

                  <dl className="mt-6 divide-y divide-white/[0.06] border-y border-white/[0.06] [html[data-theme=light]_&]:divide-black/[0.06] [html[data-theme=light]_&]:border-black/[0.06]">
                    {platformRequirements[release.id].map((row) => (
                      <div key={row.label} className="flex items-center justify-between gap-4 py-3">
                        <dt className="text-[13px] text-ink-tertiary">{row.label}</dt>
                        <dd className="text-right text-[13.5px] font-medium text-ink">{row.value}</dd>
                      </div>
                    ))}
                  </dl>

                  <div className="mt-auto pt-6">
                    {live ? (
                      <a
                        href={getInstallerDownloadHref(release.id)}
                        className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] text-[14px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
                      >
                        <Icon size={15} />
                        Download for {release.name}
                      </a>
                    ) : (
                      <span className="inline-flex h-11 w-full items-center justify-center gap-2 rounded-full border border-white/[0.06] bg-white/[0.02] text-[13.5px] font-semibold text-ink-tertiary [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-[#52525B]">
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
      <section
        id="download-faq"
        className="mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4.5 py-14 sm:px-6 sm:py-20 md:px-10 md:py-24 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white"
      >
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
          <div className="absolute top-0 left-1/3 h-[450px] w-[700px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgba(255,85,0,0.05),transparent_70%)] blur-2xl" />
          <div className="absolute inset-0 bg-lattice opacity-15" />
        </div>

        <div className="mx-auto grid max-w-content gap-8 lg:grid-cols-[minmax(0,22rem)_minmax(0,1fr)] lg:gap-14">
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
                className="inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200 [html[data-theme=light]_&]:text-brand-600 [html[data-theme=light]_&]:hover:text-brand-700"
              >
                Visit the help center
                <ArrowRight className="size-3.5" />
              </Link>
            </SectionHeading>
          </div>

          <div data-cascade className="space-y-2.5 sm:space-y-3">
            {faqs(windowsAvailable).map((item) => (
              <details
                key={item.q}
                name="download-faq"
                className="group rounded-2xl border border-white/[0.07] bg-[#09080e]/90 p-4 shadow-card transition-all duration-200 hover:border-white/[0.14] open:border-brand-400/30 open:bg-[#101016] sm:p-5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-[#FFFDF9] [html[data-theme=light]_&]:shadow-[0_2px_12px_rgba(0,0,0,0.03)] [html[data-theme=light]_&]:open:border-brand-500/40 [html[data-theme=light]_&]:open:bg-white"
              >
                <summary className="flex cursor-pointer list-none items-center justify-between gap-4 text-left [&::-webkit-details-marker]:hidden">
                  <span className="font-display text-base font-bold tracking-[-0.015em] text-[#e6e6ec] group-open:text-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:group-open:text-[#171717]">
                    {item.q}
                  </span>
                  <Plus className="size-4 shrink-0 text-ink-tertiary transition-transform duration-300 group-open:rotate-45 group-open:text-brand-300 [html[data-theme=light]_&]:group-open:text-brand-600" />
                </summary>
                <p className="mt-3 text-[14px] leading-[1.65] text-ink-secondary">{item.a}</p>
              </details>
            ))}
          </div>
        </div>
      </section>

      {/* ── Final download bar ──────────────────────────────────────────── */}
      {primary ? (
        <section className="relative isolate overflow-hidden bg-[#020204] bg-grain px-6 py-20 md:px-10 [html[data-theme=light]_&]:bg-[#FFF7ED]">
          <div data-cascade className="mx-auto max-w-content">
            <div className="flex flex-col items-center gap-6 rounded-[28px] border border-white/[0.1] bg-gradient-to-r from-brand-400/[0.12] via-[#0c0c0f] to-[#070709] p-6 text-center shadow-panel sm:p-8 md:flex-row md:text-left [html[data-theme=light]_&]:border-brand-400/30 [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-[0_16px_40px_rgba(255,85,0,0.08),0_4px_16px_rgba(0,0,0,0.04)]">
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
                href={getInstallerDownloadHref(primary.id)}
                className="inline-flex h-12 items-center justify-center gap-2.5 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-7 text-[14.5px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
              >
                {primary.id === "windows" ? <WindowsIcon size={16} /> : <AppleIcon size={16} />}
                Download for {primary.name}
              </a>
            </div>
          </div>
        </section>
      ) : null}
    </LandingScrollReveal>
  );
}
