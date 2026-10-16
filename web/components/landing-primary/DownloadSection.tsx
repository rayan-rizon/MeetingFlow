import Link from "next/link";
import { ArrowRight, Check, Clock, Download, ShieldCheck } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";

/**
 * The closing ask, built as a download block rather than a slogan.
 *
 * A visitor who has scrolled this far has decided; what they need now is the
 * thing every app landing page ends with and this one did not have — which
 * platform, what it runs on, and what happens after the click. Both platforms
 * are shown side by side here (unlike the header and hero, which resolve to
 * the visitor's own OS) because this is also where a Windows visitor finds
 * out where they stand instead of clicking a button that cannot help them.
 */

const PLATFORM_MARKS = {
  mac: AppleIcon,
  windows: WindowsIcon,
} as const;

const REASSURANCE = [
  { icon: Check, label: "Free plan, no card required" },
  { icon: ShieldCheck, label: "Signed & notarised build" },
  { icon: Download, label: "Installs in under a minute" },
];

export function DownloadSection() {
  const releases = getReleases();

  return (
    <section
      id="download"
      className="relative isolate scroll-mt-24 overflow-hidden bg-grain px-6 py-24 md:px-10"
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-32 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(255_85_0/0.14),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-30" />
      </div>

      <div className="mx-auto max-w-4xl text-center">
        <h2 className="mf-enter font-display text-[clamp(2rem,4.4vw,3rem)] font-extrabold leading-[1.05] tracking-tight text-ink">
          Download Meeting Flow{" "}
          <span className="text-gradient-brand">free</span>
        </h2>
        <p className="mf-enter mx-auto mt-4 max-w-xl text-[15px] leading-relaxed text-ink-secondary">
          Install it, paste your context once, and it is ready for the next
          thing on your calendar. Stealth overlay and live transcription are on
          from the first session.
        </p>

        {/* ── One card per platform ───────────────────────────────────────── */}
        <div className="mf-cascade mt-11 grid gap-4 sm:grid-cols-2">
          {releases.map((release) => {
            const Mark = PLATFORM_MARKS[release.id];
            const live = release.status === "live";

            return (
              <article
                key={release.id}
                className={`mf-lit relative flex flex-col items-center overflow-hidden rounded-2xl border p-6 text-center transition-colors duration-300 ${
                  live
                    ? "border-white/[0.12] bg-surface-raised"
                    : "border-hairline-subtle bg-surface-raised"
                }`}
              >
                <span
                  className={`flex size-12 items-center justify-center rounded-2xl border ${
                    live
                      ? "border-white/[0.12] bg-white/[0.04] text-white"
                      : "border-hairline-subtle bg-white/[0.03] text-ink-tertiary"
                  }`}
                >
                  <Mark size={22} />
                </span>

                <h3 className="mt-4 font-display text-[17px] font-bold text-ink">
                  {release.name}{release.beta ? " Beta" : ""}
                </h3>
                <p className="mt-1.5 min-h-[32px] text-[12px] leading-relaxed text-ink-tertiary">
                  {release.beta ? `${release.version} · ` : ""}{release.requirement}
                </p>

                {live ? (
                  <a
                    href={release.href}
                    className="group mt-5 inline-flex h-11 w-full items-center justify-center gap-2 rounded-full bg-gradient-to-b from-[#ff6b26] via-brand-400 to-[#e04500] px-6 text-[14px] font-bold text-brand-fg shadow-btn-3d transition-all duration-200 hover:from-[#ff7733] hover:via-[#ff5e0d] hover:to-[#eb4d00] hover:shadow-btn-3d-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-active"
                  >
                    <Download className="size-4" />
                    Download{release.beta ? " beta" : ""} for {release.name}{release.beta ? " Beta" : ""}
                  </a>
                ) : (
                  <span className="mt-5 inline-flex h-11 w-full items-center justify-center gap-2 rounded-full border border-hairline-subtle bg-gradient-to-b from-white/[0.04] to-white/[0.01] px-6 text-[13px] font-semibold text-ink-tertiary shadow-[inset_0_1px_0_0_rgba(255,255,255,0.05)]">
                    <Clock className="size-3.5" />
                    In build — not yet available
                  </span>
                )}
              </article>
            );
          })}
        </div>

        <ul className="mf-enter mt-8 flex flex-wrap items-center justify-center gap-x-6 gap-y-2 text-[12.5px] text-ink-tertiary">
          {REASSURANCE.map(({ icon: Icon, label }) => (
            <li key={label} className="flex items-center gap-1.5">
              <Icon className="size-3.5 text-brand-400" />
              {label}
            </li>
          ))}
        </ul>

        <p className="mf-enter mt-7 text-[13px] text-ink-tertiary">
          Prefer to see the numbers first?{" "}
          <Link
            href="/pricing"
            className="inline-flex items-center gap-1 font-semibold text-brand-300 transition-colors hover:text-brand-200"
          >
            Compare all plans
            <ArrowRight className="size-3" />
          </Link>
        </p>
      </div>
    </section>
  );
}
