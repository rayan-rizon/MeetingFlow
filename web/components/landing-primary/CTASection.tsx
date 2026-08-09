import Link from "next/link";
import { ArrowRight } from "lucide-react";
import { AppleIcon, WindowsIcon } from "@/components/ui/platform-icons";
import { getReleases } from "@/lib/downloads";

export function CTASection() {
  const releases = getReleases().filter((release) => release.id !== "linux");

  return (
    <section className="relative isolate overflow-hidden bg-grain px-6 py-28 md:px-10">
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute left-1/2 top-1/2 h-[460px] w-[900px] -translate-x-1/2 -translate-y-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(246_165_13/0.16),transparent_68%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
      </div>

      <div className="mx-auto flex max-w-2xl flex-col items-center text-center">
        <h2 className="font-display text-[clamp(2rem,5vw,3.25rem)] leading-[1.06] font-extrabold tracking-tight text-ink">
          Your next meeting is
          <br />
          <span className="text-gradient-brand">already on the calendar.</span>
        </h2>
        <p className="mt-5 max-w-lg text-[15px] leading-relaxed text-ink-secondary">
          Install it, paste your resume, and let the free tier prove itself on a
          real call. No card, no trial timer.
        </p>

        <div className="mt-9 flex flex-col gap-3 sm:flex-row">
          {releases.map((release) => {
            const Icon = release.id === "mac" ? AppleIcon : WindowsIcon;
            const live = release.status === "live";

            return live ? (
              <a
                key={release.id}
                href={release.href}
                className="inline-flex h-12 items-center gap-2.5 rounded-full bg-brand-400 px-6 text-[14px] font-bold text-brand-fg transition-transform duration-300 hover:scale-[1.02] active:scale-[0.98]"
              >
                <Icon size={17} />
                Download for {release.name}
              </a>
            ) : (
              <span
                key={release.id}
                className="inline-flex h-12 cursor-default items-center gap-2.5 rounded-full border border-hairline bg-white/[0.03] px-6 text-[14px] font-semibold text-ink-faint"
              >
                <Icon size={17} />
                {release.name} soon
              </span>
            );
          })}
        </div>

        <Link
          href="/pricing"
          className="mt-7 inline-flex items-center gap-2 text-[13px] font-semibold text-ink-tertiary transition-colors hover:text-brand-300"
        >
          See what the paid plans add
          <ArrowRight className="size-3.5" />
        </Link>
      </div>
    </section>
  );
}
