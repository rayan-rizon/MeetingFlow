import type { Metadata } from "next";
import Link from "next/link";
import { ArrowUpRight, Mail } from "lucide-react";
import { Card, Panel, SectionHeader } from "@/components/ui/primitives";
import { appConfig } from "@/lib/config";
import { HELP_TOPICS } from "@/lib/help";
import { keywordsFor, pageMetadata } from "@/lib/seo";

export const metadata: Metadata = pageMetadata({
  title: "AI Meeting Assistant Setup & Troubleshooting",
  description:
    "Set up Meeting Flow and fix microphone permissions, missing transcripts, screen capture and account access. Find step-by-step AI meeting assistant help.",
  path: "/help",
  keywords: keywordsFor("help"),
});

/**
 * The self-serve half of support.
 *
 * Everything here is a problem that generates real tickets and has a real
 * answer the person can apply in under a minute. A help page that only restates
 * the marketing copy sends everyone to the inbox anyway, so each entry names the
 * symptom in the words someone would actually use, then gives the fix.
 */
export default function HelpPage() {
  const email = appConfig.supportEmail;

  return (
    <>
      <header className="relative isolate overflow-hidden px-6 pt-32 pb-14 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-56 left-1/2 h-[420px] w-[820px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.12),transparent_68%)]" />
          <div className="absolute inset-0 bg-lattice opacity-60" />
        </div>
        <div className="mx-auto max-w-content">
          <div className="max-w-3xl">
            <p className="mf-eyebrow">Help</p>
            <h1 className="mt-4 font-display text-[clamp(2rem,5vw,3rem)] leading-[1.08] font-extrabold tracking-tight text-ink">
              Fix it in a minute
            </h1>
            <p className="mt-5 text-[15px] leading-relaxed text-ink-secondary">
              Nearly everything people write in about is one of the problems below,
              and all of them have a fix you can apply right now. If yours is not
              here, <Link href="/contact">write to us</Link> — a real person reads it.
            </p>
          </div>
        </div>
      </header>

      <div className="mx-auto max-w-content px-6 pb-24 md:px-10">
        {/* Jump list — the page is long enough that scanning beats scrolling. */}
        <nav aria-label="Help topics" className="flex flex-wrap gap-2">
          {HELP_TOPICS.map((topic) => (
            <a
              key={topic.id}
              href={`#${topic.id}`}
              className="inline-flex h-8 items-center rounded-full border border-hairline bg-white/[0.03] px-3.5 text-[12.5px] font-semibold text-ink-secondary transition-colors hover:bg-white/[0.07] hover:text-ink"
            >
              {topic.title}
            </a>
          ))}
        </nav>

        <div className="mt-10 space-y-14">
          {HELP_TOPICS.map((topic) => (
            <section key={topic.id} id={topic.id} className="scroll-mt-28">
              <SectionHeader eyebrow={topic.eyebrow} title={topic.title} />
              <div className="mt-6 grid gap-4 md:grid-cols-2">
                {topic.items.map((item) => (
                  <Card key={item.symptom} className="flex flex-col p-6">
                    <h3 className="font-display text-[15px] font-bold text-ink">
                      {item.symptom}
                    </h3>
                    <p className="mt-2 text-[13px] leading-relaxed text-ink-tertiary">
                      {item.cause}
                    </p>
                    <ol className="mt-4 flex-1 space-y-2">
                      {item.steps.map((step, index) => (
                        <li
                          key={step}
                          className="grid grid-cols-[18px_minmax(0,1fr)] gap-2 text-[13px] leading-relaxed text-ink-secondary"
                        >
                          <span className="font-mono text-[11px] font-bold text-brand-300 tabular-nums">
                            {String(index + 1).padStart(2, "0")}
                          </span>
                          <span>{step}</span>
                        </li>
                      ))}
                    </ol>
                    {item.link ? (
                      <Link
                        href={item.link.href}
                        className="mt-5 inline-flex items-center gap-1.5 text-[13px] font-semibold text-brand-300 transition-colors hover:text-brand-200"
                      >
                        {item.link.label}
                        <ArrowUpRight className="size-3.5" />
                      </Link>
                    ) : null}
                  </Card>
                ))}
              </div>
            </section>
          ))}
        </div>

        <Panel className="mt-16 flex flex-col items-center gap-3 p-8 text-center">
          <p className="mf-eyebrow">Still stuck</p>
          <p className="max-w-lg text-[14px] leading-relaxed text-ink-secondary">
            Send us your operating system, the app version from{" "}
            <strong className="text-ink">Settings → About</strong>, and what you
            were doing when it happened. That is usually enough to answer on the
            first reply instead of the third.
          </p>
          {email ? (
            <a
              href={`mailto:${email}?subject=${encodeURIComponent("[Support] ")}`}
              className="mt-1 inline-flex h-10 items-center gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-5 text-[13px] font-semibold text-ink shadow-btn-3d-dark transition-all duration-200 hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active"
            >
              <Mail className="size-3.5" />
              Email support
            </a>
          ) : (
            <Link
              href="/contact"
              className="mt-1 inline-flex h-10 items-center gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-5 text-[13px] font-semibold text-ink shadow-btn-3d-dark transition-all duration-200 hover:border-white/15 hover:from-white/[0.12] hover:to-white/[0.04] hover:shadow-btn-3d-dark-hover hover:-translate-y-0.5 active:translate-y-0.5 active:shadow-btn-3d-dark-active"
            >
              Contact us
              <ArrowUpRight className="size-3.5" />
            </Link>
          )}
        </Panel>
      </div>
    </>
  );
}
