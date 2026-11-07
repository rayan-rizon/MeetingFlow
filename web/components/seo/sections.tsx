import Link from "next/link";
import {
  ArrowRight,
  Briefcase,
  EyeOff,
  FileText,
  ListChecks,
  Mic,
  Monitor,
  Plus,
  ShieldCheck,
  TrendingUp,
  UserRound,
  type LucideIcon,
} from "lucide-react";
import { SectionBadge } from "@/components/landing-primary/SectionBadge";
import { SectionHeading } from "@/components/landing-primary/SectionHeading";
import { downloadButtonClassName } from "@/components/site/download-button-styles";
import type { IconKey } from "@/lib/seo-pages";
import type { Crumb } from "@/lib/seo";
import { cn } from "@/lib/utils";

/**
 * Building blocks for the search-landing and comparison pages. They reuse the
 * homepage's section shell, headings, card surface and accordion so these
 * pages read as part of the same site. Server components only, so every word
 * is in the initial HTML.
 */

const ICONS: Record<IconKey, LucideIcon> = {
  mic: Mic,
  user: UserRound,
  briefcase: Briefcase,
  monitor: Monitor,
  "eye-off": EyeOff,
  file: FileText,
  checks: ListChecks,
  shield: ShieldCheck,
  trend: TrendingUp,
};

/** Same card surface the homepage Features section uses. */
export const CARD =
  "group relative isolate min-w-0 overflow-hidden rounded-[22px] border border-white/[0.08] bg-gradient-to-b from-[#0b0b0f] to-[#060608] shadow-card transition-[border-color,transform] duration-300 hover:border-white/[0.16] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:shadow-panel [html[data-theme=light]_&]:hover:border-black/[0.12]";

export function Breadcrumbs({ crumbs, align = "center" }: { crumbs: Crumb[]; align?: "center" | "left" }) {
  const justify = align === "left" ? "justify-start" : "justify-center";
  return (
    <nav aria-label="Breadcrumb" className={cn("mb-6 flex", justify)}>
      <ol className={cn("flex flex-wrap items-center gap-x-2 gap-y-1 text-[12.5px] text-ink-tertiary", justify)}>
        {crumbs.map((crumb, index) => {
          const last = index === crumbs.length - 1;
          return (
            <li key={crumb.path} className="flex items-center gap-2">
              {last ? (
                <span aria-current="page" className="text-ink-secondary">
                  {crumb.name}
                </span>
              ) : (
                <Link href={crumb.path} className="transition-colors hover:text-white [html[data-theme=light]_&]:hover:text-[#171717]">
                  {crumb.name}
                </Link>
              )}
              {last ? null : <span aria-hidden="true">/</span>}
            </li>
          );
        })}
      </ol>
    </nav>
  );
}

/** The hero shell the pricing page uses, with trust chips like the homepage CTA. */
export function PageHero({
  crumbs,
  eyebrow,
  headline,
  accent,
  intro,
  chips,
  primaryLabel = "Download free",
}: {
  crumbs: Crumb[];
  eyebrow: string;
  headline: string;
  accent: string;
  intro: string;
  chips?: string[];
  primaryLabel?: string;
}) {
  return (
    <section className="relative isolate overflow-hidden bg-grain pt-28 pb-14 sm:pt-32 sm:pb-20 [html[data-theme=light]_&]:bg-[#FFF7ED]">
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10">
        <div className="absolute -top-52 left-1/2 h-[520px] w-[960px] -translate-x-1/2 rounded-full bg-[radial-gradient(ellipse_at_center,rgb(var(--brand-rgb)/0.14),transparent_66%)]" />
        <div className="absolute inset-0 bg-lattice-brand opacity-40" />
        <div className="absolute inset-x-0 bottom-0 h-48 bg-gradient-to-t from-surface-base to-transparent [html[data-theme=light]_&]:from-[#FFF7ED]" />
      </div>

      <div className="mx-auto max-w-content px-4 text-center sm:px-6 md:px-10">
        <Breadcrumbs crumbs={crumbs} />
        <div className="flex justify-center">
          <SectionBadge>{eyebrow}</SectionBadge>
        </div>
        <h1 className="mx-auto mt-4 max-w-3xl font-display text-[clamp(2.55rem,7.5vw,4.5rem)] leading-[1.06] font-extrabold tracking-[-0.035em] text-balance text-ink sm:mt-5 sm:leading-[1.08]">
          {headline} <span className="text-gradient-brand">{accent}</span>
        </h1>
        <p className="mx-auto mt-3.5 max-w-xl text-[15px] leading-relaxed text-pretty text-ink-secondary sm:mt-5 md:text-base">
          {intro}
        </p>
        <div className="mt-7 flex flex-wrap items-center justify-center gap-3">
          <Link
            href="/download"
            className={`${downloadButtonClassName} min-h-11 gap-2 px-6 py-2.5 text-[14px] sm:min-h-12 sm:text-[15px]`}
          >
            <span className="relative">{primaryLabel}</span>
            <ArrowRight className="relative size-4 shrink-0" aria-hidden="true" />
          </Link>
          <Link
            href="/pricing"
            className="inline-flex min-h-11 items-center justify-center rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-6 text-[14px] font-semibold text-white shadow-btn-3d-dark transition-[transform,border-color] duration-150 hover:-translate-y-0.5 hover:border-white/15 sm:min-h-12 sm:text-[15px] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm"
          >
            See pricing
          </Link>
        </div>
        {chips?.length ? (
          <ul className="mt-7 flex flex-wrap justify-center gap-2 text-[13px] text-ink-secondary">
            {chips.map((chip) => (
              <li
                key={chip}
                className="rounded-full border border-white/[0.08] bg-white/[0.03] px-3 py-1.5 [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-ink-secondary"
              >
                {chip}
              </li>
            ))}
          </ul>
        ) : null}
      </div>
    </section>
  );
}

/** The homepage section shell: seam, grain, soft glow and dot lattice. */
export function SeamSection({
  id,
  glow = "right",
  className,
  children,
}: {
  id?: string;
  glow?: "left" | "right";
  className?: string;
  children: React.ReactNode;
}) {
  return (
    <section
      id={id}
      className={cn(
        "mf-seam relative isolate scroll-mt-24 border-b border-white/[0.04] bg-[#030305] bg-grain px-4 py-16 sm:px-6 md:px-10 lg:py-24 [html[data-theme=light]_&]:border-black/[0.05] [html[data-theme=light]_&]:bg-[#FFF7ED]",
        className,
      )}
    >
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
        <div
          className={cn(
            "absolute top-1/4 h-[560px] w-[560px] rounded-full bg-[radial-gradient(circle,rgba(255,85,0,0.06),transparent_70%)] blur-3xl",
            glow === "right" ? "-right-20" : "-left-20",
          )}
        />
        <div className="absolute inset-0 bg-lattice opacity-20 [mask-image:radial-gradient(ellipse_at_center,black_40%,transparent_75%)]" />
      </div>
      <div className="mx-auto max-w-content">{children}</div>
    </section>
  );
}

type Heading = { badge: string; title: string; accent: string; description: string };

export function Heading({ heading }: { heading: Heading }) {
  return (
    <SectionHeading
      badge={heading.badge}
      title={heading.title}
      accent={heading.accent}
      description={heading.description}
    />
  );
}

export function FeatureGrid({ items }: { items: { icon: IconKey; title: string; body: string }[] }) {
  return (
    <ul className="mt-10 grid gap-3 sm:grid-cols-2 sm:gap-4 lg:mt-14 lg:grid-cols-3">
      {items.map((item) => {
        const Icon = ICONS[item.icon];
        return (
          <li key={item.title} className={`${CARD} flex gap-4 px-5 py-5 sm:flex-col sm:gap-0`}>
            <span className="flex size-10 shrink-0 items-center justify-center rounded-xl border border-brand-400/25 bg-brand-400/10 text-brand-300">
              <Icon className="size-[18px]" aria-hidden="true" />
            </span>
            <div className="min-w-0">
              <h3 className="font-display text-[16px] leading-snug font-bold tracking-[-0.015em] text-white sm:mt-5 sm:text-[17px] [html[data-theme=light]_&]:text-[#171717]">
                {item.title}
              </h3>
              <p className="mt-1 text-[13.5px] leading-snug text-ink-secondary sm:text-[14px]">{item.body}</p>
            </div>
          </li>
        );
      })}
    </ul>
  );
}

export function StepGrid({ steps }: { steps: { title: string; body: string }[] }) {
  return (
    <ol className="mt-10 grid gap-3 sm:grid-cols-2 sm:gap-4 lg:mt-14 lg:grid-cols-4">
      {steps.map((step, index) => (
        <li key={step.title} className={`${CARD} px-5 py-5`}>
          <span className="font-mono text-[12px] font-semibold tracking-[0.14em] text-brand-300">
            {String(index + 1).padStart(2, "0")}
          </span>
          <h3 className="mt-3 font-display text-[16px] leading-snug font-bold tracking-[-0.015em] text-white sm:text-[17px] [html[data-theme=light]_&]:text-[#171717]">
            {step.title}
          </h3>
          <p className="mt-1 text-[13.5px] leading-snug text-ink-secondary sm:text-[14px]">{step.body}</p>
        </li>
      ))}
    </ol>
  );
}

export function ChipRow({ label, items, note }: { label: string; items: string[]; note?: string }) {
  return (
    <div className="mt-10 flex flex-col items-center gap-4 text-center lg:mt-14">
      <p className="font-mono text-[11.5px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary">{label}</p>
      <ul className="flex flex-wrap justify-center gap-2">
        {items.map((item) => (
          <li
            key={item}
            className="rounded-full border border-white/[0.08] bg-gradient-to-b from-white/[0.06] to-white/[0.015] px-4 py-2 text-[13.5px] font-medium text-white [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm"
          >
            {item}
          </li>
        ))}
      </ul>
      {note ? <p className="max-w-md text-[12.5px] leading-relaxed text-ink-tertiary">{note}</p> : null}
    </div>
  );
}

/** Homepage FAQ layout: sticky heading left, native `<details>` accordion right. */
export function FaqSection({ faqs }: { faqs: readonly { q: string; a: string }[] }) {
  return (
    <SeamSection id="faq" glow="left">
      <div className="grid gap-8 lg:grid-cols-[minmax(0,20rem)_minmax(0,1fr)] lg:gap-14">
        <div className="flex flex-col items-center text-center lg:sticky lg:top-24 lg:items-start lg:self-start lg:text-left">
          <SectionHeading
            align="left"
            badge="FAQ"
            title="Frequently asked"
            accent="questions"
            description="Short answers before you install."
          />
        </div>
        <div className="space-y-3">
          {faqs.map((item) => (
            <details
              key={item.q}
              name="seo-faq"
              className="group rounded-2xl border border-white/[0.05] bg-[#09080e]/80 p-5 shadow-[0_2px_12px_rgba(0,0,0,0.25),inset_0_1px_0_rgba(255,255,255,0.025)] backdrop-blur-sm transition-[border-color,background-color] duration-200 hover:border-white/[0.06] hover:bg-[#121118] [html[data-theme=light]_&]:border-black/[0.06] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:shadow-sm [html[data-theme=light]_&]:hover:bg-white [html[data-theme=light]_&]:hover:border-black/[0.1]"
            >
              <summary className="flex min-h-11 cursor-pointer select-none list-none items-center justify-between gap-4 rounded-lg text-left [&::-webkit-details-marker]:hidden">
                <span className="font-display text-base font-bold tracking-[-0.015em] text-[#e6e6ec] transition-colors duration-200 group-hover:text-white group-open:text-white [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:group-hover:text-[#FF5500] [html[data-theme=light]_&]:group-open:text-[#FF5500]">
                  {item.q}
                </span>
                <span
                  aria-hidden="true"
                  className="flex size-7 shrink-0 items-center justify-center rounded-full border border-white/[0.05] bg-white/[0.02] text-ink-secondary transition-transform duration-300 group-open:rotate-45 [html[data-theme=light]_&]:border-black/[0.08] [html[data-theme=light]_&]:bg-black/[0.03] [html[data-theme=light]_&]:text-ink-secondary"
                >
                  <Plus className="size-3.5" />
                </span>
              </summary>
              <p className="max-w-[68ch] pt-3 text-[15px] leading-[1.65] text-ink-secondary text-pretty sm:pr-8">
                {item.a}
              </p>
            </details>
          ))}
        </div>
      </div>
    </SeamSection>
  );
}

/** Compact internal links: pills, not paragraphs. */
export function PillLinks({ label, links }: { label: string; links: { label: string; path: string }[] }) {
  return (
    <div className="mx-auto flex max-w-content flex-col items-center gap-4 px-4 py-10 text-center sm:px-6 md:px-10">
      <p className="font-mono text-[11.5px] font-semibold uppercase tracking-[0.14em] text-ink-tertiary">{label}</p>
      <ul className="flex flex-wrap justify-center gap-2.5">
        {links.map((link) => (
          <li key={link.path}>
            <Link
              href={link.path}
              className="group inline-flex min-h-11 items-center gap-2 rounded-full border border-white/10 bg-gradient-to-b from-white/[0.08] to-white/[0.02] px-4 text-[13.5px] font-semibold text-white shadow-btn-3d-dark transition-[transform,border-color] duration-150 hover:-translate-y-0.5 hover:border-white/15 sm:min-h-12 sm:text-[15px] [html[data-theme=light]_&]:border-black/[0.1] [html[data-theme=light]_&]:bg-white [html[data-theme=light]_&]:bg-none [html[data-theme=light]_&]:text-[#171717] [html[data-theme=light]_&]:shadow-sm"
            >
              {link.label}
              <ArrowRight className="size-3.5 text-brand-300 transition-transform duration-200 group-hover:translate-x-0.5" aria-hidden="true" />
            </Link>
          </li>
        ))}
      </ul>
    </div>
  );
}
