import type { Metadata } from "next";
import { pageMetadata } from "@/lib/seo";
import Link from "next/link";
import { ArrowRight, Plus, Sparkles, Wrench } from "lucide-react";
import { StatusPill } from "@/components/ui/primitives";
import { RELEASES, type ChangeKind } from "@/lib/changelog";

export const metadata: Metadata = pageMetadata({
  title: "Changelog: AI Meeting Assistant Updates",
  description:
    "Explore Meeting Flow releases for new personal AI assistant features, live answer improvements and fixes. Check what changed before updating the app.",
  path: "/changelog",
});

const kindMeta: Record<
  ChangeKind,
  { label: string; icon: typeof Plus; className: string }
> = {
  added: { label: "New", icon: Plus, className: "text-brand-300" },
  improved: { label: "Better", icon: Sparkles, className: "text-info" },
  fixed: { label: "Fixed", icon: Wrench, className: "text-ok" },
};

function formatDate(iso: string) {
  return new Date(`${iso}T00:00:00`).toLocaleDateString("en-US", {
    day: "numeric",
    month: "long",
    year: "numeric",
  });
}

export default function ChangelogPage() {
  return (
    <>
      <header className="relative isolate overflow-hidden px-6 pt-32 pb-14 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-56 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.12),transparent_68%)]" />
          <div className="absolute inset-0 bg-lattice opacity-60" />
        </div>
        <div className="mx-auto max-w-content">
          <div className="max-w-3xl">
            <p className="mf-eyebrow">Releases</p>
            <h1 className="mt-4 font-display text-[clamp(2rem,5vw,3rem)] leading-[1.08] font-extrabold tracking-tight text-ink">
              Changelog
            </h1>
            <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
              Everything that shipped, newest first. The desktop app updates
              itself; the web account updates whenever you reload.
            </p>
          </div>
        </div>
      </header>

      <div className="mx-auto max-w-content px-6 pb-24 md:px-10">
        {/*
          The rail is the spine of the page: version marker on the left, notes on
          the right, so scanning down reads as a timeline rather than a stack.
        */}
        <ol className="relative border-l border-hairline-subtle pl-6 md:pl-10">
          {RELEASES.map((release, index) => (
            <li key={release.version} className="relative pb-14 last:pb-0">
              <span
                aria-hidden="true"
                className={`absolute -left-[1.65rem] top-1.5 size-2.5 rounded-full ring-4 ring-surface-base md:-left-[2.65rem] ${
                  index === 0 ? "bg-brand-400" : "bg-ink-faint"
                }`}
              />

              <div className="flex flex-wrap items-center gap-3">
                <h2 className="font-display text-xl font-bold text-ink">
                  {release.title}
                </h2>
                <span className="tabular rounded-md border border-hairline bg-white/[0.04] px-2 py-0.5 text-[11px] font-semibold text-ink-secondary">
                  v{release.version}
                </span>
                {index === 0 ? <StatusPill tone="brand">Latest</StatusPill> : null}
              </div>

              <time
                dateTime={release.date}
                className="mt-1.5 block font-mono text-[11px] uppercase tracking-[0.14em] text-ink-faint"
              >
                {formatDate(release.date)}
              </time>

              <p className="mt-4 max-w-2xl text-[14px] leading-relaxed text-ink-secondary">
                {release.summary}
              </p>

              <ul className="mt-6 space-y-3">
                {release.changes.map((change) => {
                  const meta = kindMeta[change.kind];
                  const Icon = meta.icon;
                  return (
                    <li key={change.text} className="flex gap-3">
                      <span
                        className={`mt-0.5 flex size-5 shrink-0 items-center justify-center rounded-md border border-hairline-subtle bg-white/[0.03] ${meta.className}`}
                        title={meta.label}
                      >
                        <Icon className="size-3" />
                      </span>
                      <span className="text-[13px] leading-relaxed text-ink-secondary">
                        <span className="sr-only">{meta.label}: </span>
                        {change.text}
                      </span>
                    </li>
                  );
                })}
              </ul>
            </li>
          ))}
        </ol>

        <div className="mt-12 flex flex-wrap items-center gap-4 rounded-2xl border border-hairline-subtle bg-white/[0.02] p-6">
          <p className="flex-1 text-[13px] text-ink-tertiary">
            Running an older build? The desktop app checks for updates on launch.
          </p>
          <Link
            href="/download"
            className="inline-flex h-10 items-center gap-2 rounded-full bg-brand-400 px-5 text-[13px] font-bold text-brand-fg transition-colors hover:bg-brand-300"
          >
            Get the latest
            <ArrowRight className="size-4" />
          </Link>
        </div>
      </div>
    </>
  );
}
