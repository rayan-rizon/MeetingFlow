import type { Metadata } from "next";
import Link from "next/link";
import { headers } from "next/headers";
import {
  ArrowRight,
  Check,
  Cpu,
  Download,
  HardDrive,
  KeyRound,
  Lock,
  MemoryStick,
  Mic,
  MonitorCheck,
  ShieldCheck,
} from "lucide-react";
import { keywordsFor, pageMetadata } from "@/lib/seo";
import {
  Card,
  Panel,
  SectionHeader,
  StatusPill,
} from "@/components/ui/primitives";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { detectPlatform, getReleases, type PlatformId } from "@/lib/downloads";

export const metadata: Metadata = pageMetadata({
  title: "Download the AI Meeting Assistant for Mac & Windows",
  description:
    "Download Meeting Flow for macOS and Windows. Real-time meeting transcription and AI answer suggestions running natively on your machine — no browser extension, no meeting bot.",
  path: "/download",
  keywords: keywordsFor("download"),
});

const platformIcon: Record<PlatformId, typeof AppleIcon> = {
  mac: AppleIcon,
  windows: WindowsIcon,
};

const requirements = [
  {
    icon: Cpu,
    label: "Processor",
    value: "Apple silicon (M1+) or a 64-bit x86 CPU with AVX2",
  },
  { icon: MemoryStick, label: "Memory", value: "8 GB RAM minimum, 16 GB recommended" },
  {
    icon: HardDrive,
    label: "Disk",
    value: "~1.5 GB, including the on-device speech model",
  },
  {
    icon: Mic,
    label: "Audio",
    value: "Microphone plus system-audio capture permission",
  },
  {
    icon: KeyRound,
    label: "Account",
    value: "A free Meeting Flow account to sync plan and usage",
  },
  {
    icon: Lock,
    label: "Network",
    value: "Only needed for AI answers — transcription runs offline",
  },
];

const steps = [
  {
    title: "Install and open",
    body: "Drag to Applications on macOS, or run the signed installer on Windows.",
  },
  {
    title: "Grant audio permission",
    body: "The app asks for microphone and system-audio access so it can hear both sides of the call.",
  },
  {
    title: "Sign in",
    body: "Your plan limits and usage sync automatically. Sensitive context profiles stay encrypted on this device.",
  },
  {
    title: "Press Start Meeting",
    body: "Toggle the overlay with ⌥Space. It stays hidden from screen shares and recordings.",
  },
];

export default async function DownloadPage() {
  const headerList = await headers();
  const userAgent = headerList.get("user-agent") ?? "";
  const detected = detectPlatform(userAgent);
  const releases = getReleases();

  // Lead with the visitor's own platform; the rest keep their canonical order.
  const ordered = [...releases].sort((a, b) => {
    if (a.id === detected) return -1;
    if (b.id === detected) return 1;
    return 0;
  });

  return (
    <>
      {/* ── Hero ────────────────────────────────────────────────────────── */}
      <section className="relative isolate overflow-hidden bg-grain px-6 pt-32 pb-20 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-52 left-1/2 h-[560px] w-[1000px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.15),transparent_66%)]" />
          <div className="absolute inset-0 bg-lattice-brand opacity-45" />
          <div className="absolute inset-x-0 bottom-0 h-56 bg-gradient-to-t from-surface-base to-transparent" />
        </div>

        <div className="mx-auto max-w-content text-center">
          <p className="mf-eyebrow">Desktop app</p>
          <h1 className="mx-auto mt-5 max-w-3xl font-display text-[clamp(2.4rem,6vw,4rem)] leading-[1.05] font-extrabold tracking-tight text-ink">
            Runs on your machine.
            <br />
            <span className="text-gradient-brand">Not in a browser tab.</span>
          </h1>
          <p className="mx-auto mt-6 max-w-2xl text-[15px] leading-relaxed text-ink-secondary md:text-base">
            Meeting Flow captures system audio directly, transcribes it locally
            on your device, and floats an overlay that screen-share and recording
            software cannot see.
          </p>
        </div>

        {/* Platform cards */}
        <div className="mx-auto mt-14 grid max-w-4xl gap-4 md:grid-cols-3">
          {ordered.map((release) => {
            const Icon = platformIcon[release.id];
            const live = release.status === "live";
            const isYours = release.id === detected;

            return (
              <article
                key={release.id}
                id={release.id}
                className={`relative flex scroll-mt-28 flex-col rounded-2xl border p-6 transition-colors ${
                  isYours && live
                    ? "border-brand-400/40 bg-brand-400/[0.06]"
                    : "border-hairline-subtle bg-white/[0.02]"
                }`}
              >
                <div className="flex items-start justify-between gap-3">
                  <span
                    className={`flex size-11 items-center justify-center rounded-xl border ${
                      live
                        ? "border-hairline bg-white/[0.05] text-ink"
                        : "border-hairline-subtle bg-white/[0.02] text-ink-faint"
                    }`}
                  >
                    <Icon size={20} />
                  </span>
                  <StatusPill tone={live ? "ok" : "neutral"}>
                    {live ? "Live" : "Coming soon"}
                  </StatusPill>
                </div>

                <h2 className="mt-5 font-display text-xl font-bold text-ink">
                  {release.name}
                </h2>
                <p className="mt-1.5 min-h-10 text-[13px] leading-relaxed text-ink-tertiary">
                  {release.requirement}
                </p>

                {live ? (
                  <a
                    href={release.href}
                    className="mt-6 inline-flex h-11 items-center justify-center gap-2 rounded-xl bg-brand-400 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
                  >
                    <Download className="size-4" />
                    Download for {release.name}
                  </a>
                ) : (
                  <span className="mt-6 inline-flex h-11 cursor-not-allowed items-center justify-center gap-2 rounded-xl border border-hairline-subtle bg-white/[0.02] text-[13px] font-semibold text-ink-faint">
                    Not available yet
                  </span>
                )}

                {isYours && live ? (
                  <p className="mt-3 text-center text-[11px] text-brand-300">
                    Detected as your platform
                  </p>
                ) : null}
              </article>
            );
          })}
        </div>

        <p className="mx-auto mt-8 max-w-xl text-center text-[13px] text-ink-tertiary">
          Free to install. A{" "}
          <Link href="/sign-in" className="text-brand-300 underline-offset-4 hover:underline">
            free account
          </Link>{" "}
          gives you enough credits to run a couple of real meetings before
          deciding on a plan.
        </p>
      </section>

      {/* ── First run ───────────────────────────────────────────────────── */}
      <section className="px-6 py-20 md:px-10">
        <div className="mx-auto max-w-content">
          <SectionHeader
            eyebrow="First run"
            title="Four steps to your first session"
            description="Nothing to configure in a dashboard first — the app walks you through it."
          />

          <ol className="mt-10 grid gap-4 md:grid-cols-2 lg:grid-cols-4">
            {steps.map((step, i) => (
              <li key={step.title}>
                <Card className="h-full p-5">
                  <span className="tabular text-2xl font-bold text-brand-400/70">
                    {String(i + 1).padStart(2, "0")}
                  </span>
                  <h3 className="mt-3 font-display text-[15px] font-bold text-ink">
                    {step.title}
                  </h3>
                  <p className="mt-1.5 text-[13px] leading-relaxed text-ink-tertiary">
                    {step.body}
                  </p>
                </Card>
              </li>
            ))}
          </ol>
        </div>
      </section>

      {/* ── Requirements ────────────────────────────────────────────────── */}
      <section id="requirements" className="scroll-mt-28 px-6 pb-20 md:px-10">
        <div className="mx-auto max-w-content">
          <div className="grid gap-6 lg:grid-cols-[minmax(0,1fr)_360px]">
            <Panel className="p-8">
              <SectionHeader
                eyebrow="System requirements"
                title="What it needs"
              />
              <dl className="mt-8 grid gap-6 sm:grid-cols-2">
                {requirements.map(({ icon: Icon, label, value }) => (
                  <div key={label} className="flex gap-3">
                    <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-lg border border-hairline-subtle bg-white/[0.03] text-ink-tertiary">
                      <Icon className="size-4" />
                    </span>
                    <div>
                      <dt className="mf-eyebrow">{label}</dt>
                      <dd className="mt-1 text-[13px] leading-relaxed text-ink-secondary">
                        {value}
                      </dd>
                    </div>
                  </div>
                ))}
              </dl>
            </Panel>

            <Panel className="p-8">
              <span className="flex size-10 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300">
                <ShieldCheck className="size-5" />
              </span>
              <h2 className="mt-5 font-display text-lg font-bold text-ink">
                What leaves your machine
              </h2>
              <ul className="mt-5 space-y-3 text-[13px] leading-relaxed">
                {[
                  "Transcription runs on your device — raw audio never uploads by default.",
                  "Only the transcript text and your context profile go to the answer model.",
                  "Switching to a cloud transcription model is an explicit, per-session choice.",
                  "The overlay is excluded from screen capture, so it stays out of recordings.",
                ].map((line) => (
                  <li key={line} className="flex gap-2.5">
                    <Check className="mt-0.5 size-3.5 shrink-0 text-brand-400" />
                    <span className="text-ink-secondary">{line}</span>
                  </li>
                ))}
              </ul>
              <Link
                href="/security"
                className="mt-6 inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
              >
                Read the security overview
                <ArrowRight className="size-3.5" />
              </Link>
            </Panel>
          </div>
        </div>
      </section>

      {/* ── Closing CTA ─────────────────────────────────────────────────── */}
      <section className="px-6 pb-24 md:px-10">
        <div className="mx-auto flex max-w-content flex-col items-center gap-5 rounded-4xl border border-hairline bg-white/[0.02] px-8 py-14 text-center">
          <span className="flex size-11 items-center justify-center rounded-xl border border-hairline bg-white/[0.04] text-ink-secondary">
            <MonitorCheck className="size-5" />
          </span>
          <h2 className="font-display text-2xl font-bold text-ink">
            Set up an account before your next call
          </h2>
          <p className="max-w-md text-[13px] leading-relaxed text-ink-tertiary">
            Add your resume and target role once; every session after that starts
            already knowing your background.
          </p>
          <div className="mt-2 flex flex-wrap justify-center gap-3">
            <Link
              href="/sign-in"
              className="inline-flex h-11 items-center gap-2 rounded-full bg-brand-400 px-6 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
            >
              Create a free account
            </Link>
            <Link
              href="/pricing"
              className="inline-flex h-11 items-center gap-2 rounded-full border border-hairline bg-white/[0.04] px-6 text-[13px] font-semibold text-ink transition-colors hover:bg-white/[0.08]"
            >
              Compare plans
            </Link>
          </div>
        </div>
      </section>
    </>
  );
}
