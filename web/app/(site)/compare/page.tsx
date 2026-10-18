import type { Metadata } from "next";
import Link from "next/link";
import { ArrowRight } from "lucide-react";
import { CTASection } from "@/components/landing-primary/CTASection";
import { JsonLd } from "@/components/seo/json-ld";
import { SectionHeading } from "@/components/landing-primary/SectionHeading";
import { CARD, PageHero, PillLinks, SeamSection } from "@/components/seo/sections";
import {
  breadcrumbJsonLd,
  itemListJsonLd,
  pageMetadata,
  webPageJsonLd,
  type Crumb,
} from "@/lib/seo";
import { COMPARE_REVIEWED, COMPARE_REVIEWED_LABEL, comparePages } from "@/lib/seo-pages";
import { getPageContext } from "@/lib/seo-context";

const PATH = "/compare";
const TITLE = "AI Interview Assistant Alternatives Compared";
const DESCRIPTION =
  "Meeting Flow compared with Final Round AI, Cluely, LockedIn AI, Interview Copilot and Natively: pricing, screen-share stealth, free plans and platforms.";

export const metadata: Metadata = pageMetadata({
  title: TITLE,
  description: DESCRIPTION,
  path: PATH,
  keywords: [
    "ai interview assistant alternatives",
    "interview copilot comparison",
    "best ai interview assistant",
    "final round ai alternative",
    "cluely alternative",
  ],
});

export default async function ComparePage() {
  const pages = comparePages(await getPageContext());
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Compare", path: PATH },
  ];

  return (
    <>
      <JsonLd
        graphs={[
          webPageJsonLd({
            path: PATH,
            name: TITLE,
            description: DESCRIPTION,
            dateModified: COMPARE_REVIEWED,
          }),
          breadcrumbJsonLd(crumbs),
          itemListJsonLd(
            pages.map((page) => ({ name: `${page.name} alternative`, path: page.path })),
          ),
        ]}
      />

      <PageHero
        crumbs={crumbs}
        eyebrow="Compare"
        headline="Meeting Flow next to"
        accent="the alternatives."
        intro="Side-by-side comparisons from each product's own public pages, sourced and dated."
        primaryLabel="Try Meeting Flow free"
      />

      <SeamSection>
        <SectionHeading
          badge="Alternatives"
          title="Pick a"
          accent="comparison."
          description={`Competitor details last checked ${COMPARE_REVIEWED_LABEL}.`}
        />
        <ul className="mt-10 grid gap-3 sm:grid-cols-2 sm:gap-4 lg:mt-14 lg:grid-cols-3">
          {pages.map((page) => (
            <li key={page.slug}>
              <Link href={page.path} className={`${CARD} flex h-full flex-col px-5 py-5 sm:px-6 sm:py-6`}>
                <span className="flex items-center justify-between gap-3 font-display text-[17px] font-bold tracking-[-0.015em] text-white">
                  {page.name}
                  <ArrowRight
                    className="size-4 shrink-0 text-brand-300 transition-transform duration-200 group-hover:translate-x-0.5"
                    aria-hidden="true"
                  />
                </span>
                <span className="mt-1.5 text-[14px] leading-snug text-ink-secondary">{page.blurb}</span>
              </Link>
            </li>
          ))}
        </ul>
      </SeamSection>

      <PillLinks
        label="Learn more"
        links={[
          { label: "AI interview assistant", path: "/ai-interview-assistant" },
          { label: "Interview copilot", path: "/interview-copilot" },
          { label: "Client calls", path: "/freelance-client-calls" },
        ]}
      />

      <CTASection
        badge="Try it first"
        title={<>Judge it on your own call.</>}
        description="Start on the free plan and run a real session before you decide."
      />
    </>
  );
}
