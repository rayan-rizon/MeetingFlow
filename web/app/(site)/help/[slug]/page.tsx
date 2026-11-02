import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { ArrowLeft, ArrowUpRight, Mail } from "lucide-react";
import { JsonLd } from "@/components/seo/json-ld";
import { Breadcrumbs } from "@/components/seo/sections";
import { allHelpEntries, findHelpEntry, HELP_SLUGS } from "@/lib/help";
import { breadcrumbJsonLd, faqJsonLd, pageMetadata, webPageJsonLd, type Crumb } from "@/lib/seo";

type Params = { slug: string };

// Only listed fixes exist; anything else is a real 404.
export const dynamicParams = false;

export function generateStaticParams(): Params[] {
  return HELP_SLUGS.map((slug) => ({ slug }));
}

function clip(text: string, max: number): string {
  return text.length <= max ? text : `${text.slice(0, max - 1).replace(/\s+\S*$/, "")}…`;
}

export async function generateMetadata({ params }: { params: Promise<Params> }): Promise<Metadata> {
  const { slug } = await params;
  const entry = findHelpEntry(slug);
  if (!entry) return {};
  return pageMetadata({
    title: entry.symptom,
    description: clip(`${entry.cause} ${entry.steps[0] ?? ""}`, 155),
    path: `/help/${entry.slug}`,
    keywords: [entry.symptom, "meeting flow help", "meeting flow troubleshooting", ...(entry.aliases ?? [])],
  });
}

export default async function HelpFixPage({ params }: { params: Promise<Params> }) {
  const { slug } = await params;
  const entry = findHelpEntry(slug);
  if (!entry) notFound();

  const path = `/help/${entry.slug}`;
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Help center", path: "/help" },
    { name: entry.topic.title, path: `/help#${entry.topic.id}` },
  ];
  const related = allHelpEntries()
    .filter((other) => other.slug !== entry.slug)
    .sort((a, b) => Number(b.topic.id === entry.topic.id) - Number(a.topic.id === entry.topic.id))
    .slice(0, 3);

  return (
    <>
      <JsonLd
        graphs={[
          webPageJsonLd({
            path,
            name: entry.symptom,
            description: entry.cause,
            dateModified: "2026-11-03",
          }),
          breadcrumbJsonLd([...crumbs, { name: entry.symptom, path }]),
          faqJsonLd([{ q: entry.symptom, a: `${entry.cause} ${entry.steps.join(" ")}` }]),
        ]}
      />

      <article className="relative isolate overflow-hidden bg-grain px-4 pt-28 pb-20 sm:px-6 sm:pt-32 md:px-10">
        <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
          <div className="absolute -top-56 -left-24 h-[480px] w-[760px] rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.1),transparent_66%)]" />
        </div>

        <div className="mx-auto max-w-3xl">
          <Breadcrumbs crumbs={[...crumbs, { name: entry.symptom, path }]} align="left" />
          <h1 className="font-display text-[clamp(1.9rem,4.6vw,2.9rem)] leading-[1.1] font-extrabold tracking-[-0.035em] text-balance text-white">
            {entry.symptom}
          </h1>

          <section aria-labelledby="why" className="mt-7 rounded-2xl border border-white/[0.08] bg-white/[0.025] px-5 py-4">
            <h2 id="why" className="font-display text-[13.5px] font-bold text-ink-secondary">
              Why it happens
            </h2>
            <p className="mt-1.5 text-[15.5px] leading-[1.65] text-pretty text-ink-secondary">{entry.cause}</p>
          </section>

          <section aria-labelledby="fix" className="mt-10">
            <h2 id="fix" className="font-display text-[clamp(1.35rem,3vw,1.7rem)] font-extrabold tracking-[-0.03em] text-white">
              How to fix it
            </h2>
            <ol className="mt-5 space-y-3">
              {entry.steps.map((step, index) => (
                <li
                  key={step}
                  className="flex gap-4 rounded-2xl border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] px-5 py-4"
                >
                  <span
                    aria-hidden="true"
                    className="mt-0.5 flex size-7 shrink-0 items-center justify-center rounded-full border border-brand-400/30 bg-brand-400/10 font-display text-[13px] font-bold text-brand-300 tabular-nums"
                  >
                    {index + 1}
                  </span>
                  <p className="text-[15.5px] leading-[1.6] text-pretty text-white/90">{step}</p>
                </li>
              ))}
            </ol>
            {entry.link ? (
              <Link
                href={entry.link.href}
                className="mt-5 inline-flex min-h-11 items-center gap-1.5 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.1] to-white/[0.03] px-5 text-[14px] font-semibold text-white shadow-btn-3d-dark transition-[transform,border-color] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:-translate-y-0.5 [@media(hover:hover)]:hover:border-white/20"
              >
                {entry.link.label}
                <ArrowUpRight className="size-4 text-brand-300" aria-hidden="true" />
              </Link>
            ) : null}
          </section>

          <section aria-labelledby="related" className="mt-14">
            <h2 id="related" className="font-display text-[1.15rem] font-bold tracking-[-0.02em] text-white">
              Related fixes
            </h2>
            <ul className="mt-4 divide-y divide-white/[0.06] overflow-hidden rounded-[20px] border border-white/[0.08] bg-[#07070a]">
              {related.map((other) => (
                <li key={other.slug}>
                  <Link
                    href={`/help/${other.slug}`}
                    className="group flex min-h-14 items-center justify-between gap-4 px-5 py-3.5 transition-colors duration-150 ease-out [@media(hover:hover)]:hover:bg-white/[0.03]"
                  >
                    <span className="text-[14.5px] font-semibold text-white">{other.symptom}</span>
                    <ArrowUpRight
                      className="size-4 shrink-0 text-ink-tertiary transition-[color,transform] duration-150 ease-out group-hover:-translate-y-px group-hover:translate-x-px group-hover:text-brand-300"
                      aria-hidden="true"
                    />
                  </Link>
                </li>
              ))}
            </ul>
            <Link
              href="/help"
              className="mt-5 inline-flex min-h-11 items-center gap-2 text-[14px] font-semibold text-brand-300 transition-colors duration-150 hover:text-brand-200"
            >
              <ArrowLeft className="size-4" aria-hidden="true" />
              Search the help center
            </Link>
          </section>

          <aside className="mt-12 flex flex-col items-start gap-3 rounded-[22px] border border-brand-400/25 bg-gradient-to-b from-brand-500/[0.08] to-[#060608] p-6 sm:p-7">
            <h2 className="font-display text-[18px] font-bold tracking-[-0.015em] text-white">Still stuck?</h2>
            <p className="max-w-[52ch] text-[14.5px] leading-relaxed text-ink-secondary">
              Send your operating system, the app version from Settings → About & Support, and what you were doing. A person
              reads every message.
            </p>
            <Link
              href="/contact"
              className="mt-1 inline-flex min-h-11 items-center gap-2 rounded-full bg-brand-400 px-5 text-[14px] font-semibold text-white transition-[background-color,transform] duration-150 ease-out active:scale-[0.97] [@media(hover:hover)]:hover:bg-brand-hover"
            >
              <Mail className="size-4" aria-hidden="true" />
              Contact support
            </Link>
          </aside>
        </div>
      </article>
    </>
  );
}
