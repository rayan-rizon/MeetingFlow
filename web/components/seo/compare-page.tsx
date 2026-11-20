import Link from "next/link";
import { Check, ShieldCheck } from "lucide-react";
import { RivalLogo } from "@/components/seo/rival-logo";
import { CTASection } from "@/components/landing-primary/CTASection";
import {
  meetingFlowFacts,
  meetingFlowPlans,
  type ComparePageContent,
} from "@/lib/compare-pages";
import { breadcrumbJsonLd, faqJsonLd, webPageJsonLd, type Crumb } from "@/lib/seo";
import { COMPARE_REVIEWED_LABEL, type PageContext } from "@/lib/seo-pages";
import { cn } from "@/lib/utils";
import {
  CompareTable,
  ComparisonLink,
  EdgeTally,
  HeroActions,
  HeroGlance,
  HeroShell,
  PriceLadders,
  SourceList,
} from "./compare-parts";
import { JsonLd } from "./json-ld";
import { Breadcrumbs, FaqSection, SeamSection } from "./sections";

function SectionTitle({
  id,
  title,
  children,
}: {
  id?: string;
  title: string;
  children?: React.ReactNode;
}) {
  return (
    <div className="hub-rise max-w-2xl">
      <h2
        id={id}
        className="font-display text-[clamp(1.75rem,4vw,2.5rem)] leading-[1.1] font-extrabold tracking-[-0.03em] text-balance text-ink"
      >
        {title}
      </h2>
      {children ? (
        <p className="mt-3 max-w-[60ch] text-[15px] leading-relaxed text-pretty text-ink-secondary sm:text-base">
          {children}
        </p>
      ) : null}
    </div>
  );
}

function ChoiceList({
  title,
  items,
  featured,
  logo,
}: {
  title: string;
  items: string[];
  featured?: boolean;
  logo: string;
}) {
  return (
    <div
      className={cn(
        "hub-surface hub-rise rounded-[22px] px-5 py-6 sm:px-7",
        featured && "!border-brand-400/40 [html[data-theme=light]_&]:!bg-brand-50",
      )}
    >
      <h3 className="flex items-center gap-2.5 font-display text-[18px] font-bold tracking-[-0.015em] text-ink"><RivalLogo name={logo} size={24} />
        {title}
      </h3>
      <ul className="mt-5 space-y-3.5">
        {items.map((item) => (
          <li key={item} className="flex gap-3 text-[14.5px] leading-snug text-ink-secondary">
            <Check
              className={cn("mt-0.5 size-4 shrink-0", featured ? "text-brand-300" : "text-ink-tertiary")}
              strokeWidth={2.5}
              aria-hidden="true"
            />
            <span>{item}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}

export function ComparePage({
  page,
  others,
  ctx,
}: {
  page: ComparePageContent;
  others: ComparePageContent[];
  ctx: PageContext;
}) {
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Compare", path: "/compare" },
    { name: `${page.name} alternative`, path: page.path },
  ];
  const us = meetingFlowFacts(ctx);
  const ourPlans = meetingFlowPlans(ctx);

  return (
    <>
      <JsonLd
        graphs={[
          webPageJsonLd({
            path: page.path,
            name: page.metaTitle,
            description: page.metaDescription,
            dateModified: page.reviewed,
          }),
          breadcrumbJsonLd(crumbs),
          faqJsonLd(page.faqs),
        ]}
      />

      <HeroShell>
        <div className="grid items-center gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,0.95fr)] lg:gap-14">
          <div>
            <Breadcrumbs crumbs={crumbs} align="left" />
            <div data-enter style={{ "--d": 0 } as React.CSSProperties} className="mb-5 flex items-center gap-3" aria-hidden="true">
              <RivalLogo name="Meeting Flow" size={44} className="shadow-lg" />
              <span className="text-[13px] font-semibold text-ink-tertiary">vs</span>
              <RivalLogo name={page.name} size={44} className="shadow-lg" />
            </div>
            <h1
              data-enter
              style={{ "--d": 1 } as React.CSSProperties}
              className="font-display text-[clamp(2.1rem,4.6vw,3.6rem)] leading-[1.06] font-extrabold tracking-[-0.04em] text-balance text-ink"
            >
              Meeting Flow vs {page.name}
            </h1>
            <p
              data-enter
              style={{ "--d": 2 } as React.CSSProperties}
              className="mt-4 max-w-md font-display text-[clamp(1rem,1.7vw,1.2rem)] leading-snug font-semibold tracking-[-0.015em] text-pretty text-ink-secondary"
            >
              {page.headline}
            </p>
            <div data-enter style={{ "--d": 3 } as React.CSSProperties}>
              <HeroActions />
            </div>
            <a
              href="#sources"
              data-enter
              style={{ "--d": 4 } as React.CSSProperties}
              className="mt-6 inline-flex items-center gap-2 text-[13px] text-ink-tertiary transition-colors duration-150 hover:text-ink"
            >
              <ShieldCheck className="size-4 text-ink-secondary" aria-hidden="true" />
              Checked {COMPARE_REVIEWED_LABEL}
            </a>
          </div>
          <HeroGlance us={us} them={page.facts} name={page.name} />
        </div>
      </HeroShell>

      <SeamSection glow="left">
        <div className="grid gap-10 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,0.85fr)] lg:items-start lg:gap-16">
          <div>
            <SectionTitle title="The short answer" />
            <p className="mt-5 max-w-[60ch] text-[16.5px] leading-[1.65] text-pretty text-ink-secondary sm:text-[17.5px]">
              {page.verdict}
            </p>
          </div>
          <div className="hub-surface hub-rise rounded-[22px] px-5 py-6 sm:px-7">
            <h3 className="font-display text-[15px] font-bold tracking-[-0.01em] text-ink">
              Where each one leads
            </h3>
            <p className="mt-1 mb-5 text-[13px] text-ink-tertiary">
              Across {page.groups.flatMap((g) => g.rows).length} rows below.
            </p>
            <EdgeTally groups={page.groups} name={page.name} />
          </div>
        </div>
      </SeamSection>

      <SeamSection id="comparison">
        <SectionTitle title="Row by row">
          Orange marks rows Meeting Flow leads on. A pale rule marks rows {page.name} leads on.
        </SectionTitle>
        <div className="mt-9 lg:mt-12">
          <CompareTable groups={page.groups} name={page.name} />
        </div>
      </SeamSection>

      <SeamSection id="pricing" glow="left">
        <SectionTitle title="What each plan costs">
          Both sides share one scale, so price gaps look as big as they are.
        </SectionTitle>
        <div className="mt-9 lg:mt-12">
          <PriceLadders us={ourPlans} them={page.plans} name={page.name} />
        </div>
        <p className="mt-5 max-w-[70ch] text-[13px] leading-relaxed text-ink-tertiary">
          US dollars per month. Prices that are yearly, one-time or unpublished have no bar.
        </p>
      </SeamSection>

      <SeamSection>
        <SectionTitle title="Which one fits you?" />
        <div className="mt-9 grid gap-4 md:grid-cols-2 lg:mt-12">
          <ChoiceList title={`Choose ${page.name} if`} items={page.chooseThem} logo={page.name} />
          <ChoiceList title="Choose Meeting Flow if" items={page.chooseUs} featured logo="Meeting Flow" />
        </div>
      </SeamSection>

      <SeamSection id="sources" glow="left">
        <div className="grid gap-9 lg:grid-cols-[minmax(0,0.9fr)_minmax(0,1.1fr)] lg:gap-16">
          <div>
            <SectionTitle title="How we checked">
              We make Meeting Flow. Every {page.name} fact comes from the pages below, read on {COMPARE_REVIEWED_LABEL}.
            </SectionTitle>
            <ul className="mt-6 max-w-[60ch] space-y-2.5 text-[14px] leading-snug text-ink-secondary">
              <li className="flex gap-3">
                <Check className="mt-0.5 size-4 shrink-0 text-ink-tertiary" strokeWidth={2.5} aria-hidden="true" />
                <span>Figures that come from a review, not the vendor, are labelled as reported.</span>
              </li>
              <li className="flex gap-3">
                <Check className="mt-0.5 size-4 shrink-0 text-ink-tertiary" strokeWidth={2.5} aria-hidden="true" />
                <span>We only mark a row as ahead when both sides publish an answer.</span>
              </li>
              <li className="flex gap-3">
                <Check className="mt-0.5 size-4 shrink-0 text-ink-tertiary" strokeWidth={2.5} aria-hidden="true" />
                <span>Prices change often. Confirm on the vendor&rsquo;s page before you buy.</span>
              </li>
            </ul>
          </div>
          <SourceList sources={page.sources} />
        </div>
      </SeamSection>

      <FaqSection faqs={page.faqs} />

      <SeamSection>
        <SectionTitle title="Other comparisons" />
        <ul className="mt-9 grid gap-3 sm:grid-cols-2 lg:mt-12 lg:grid-cols-4">
          {others.slice(0, 4).map((other) => (
            <li key={other.slug}>
              <ComparisonLink
                href={other.path}
                name={other.name}
                blurb={other.blurb}
                from={other.facts.from}
              />
            </li>
          ))}
        </ul>
        <p className="mt-6 text-[14px]">
          <Link
            href="/compare"
            className="font-semibold text-brand-300 underline decoration-brand-400/40 underline-offset-4 transition-colors duration-150 hover:decoration-brand-300"
          >
            See all five side by side
          </Link>
        </p>
      </SeamSection>

      <CTASection
        badge="Try it first"
        title={<>Judge it on your own call.</>}
        description="Start on the free plan and run a real session before you decide."
      />
    </>
  );
}
