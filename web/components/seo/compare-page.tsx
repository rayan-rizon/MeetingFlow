import { Check } from "lucide-react";
import { CTASection } from "@/components/landing-primary/CTASection";
import {
  COMPARE_REVIEWED_LABEL,
  type ComparePageContent,
} from "@/lib/seo-pages";
import { breadcrumbJsonLd, faqJsonLd, webPageJsonLd, type Crumb } from "@/lib/seo";
import { cn } from "@/lib/utils";
import { JsonLd } from "./json-ld";
import { CARD, FaqSection, Heading, PageHero, PillLinks, SeamSection } from "./sections";

function ChoiceCard({
  title,
  items,
  featured,
}: {
  title: string;
  items: string[];
  featured?: boolean;
}) {
  return (
    <div
      className={cn(
        CARD,
        "px-5 py-5 sm:px-6 sm:py-6",
        featured && "border-brand-400/25 from-brand-500/[0.08] to-[#060608]",
      )}
    >
      <h3 className="font-display text-[17px] font-bold tracking-[-0.015em] text-white">{title}</h3>
      <ul className="mt-4 space-y-2.5">
        {items.map((item) => (
          <li key={item} className="flex gap-3 text-[14px] leading-snug text-ink-secondary">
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
}: {
  page: ComparePageContent;
  others: ComparePageContent[];
}) {
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Compare", path: "/compare" },
    { name: `${page.name} alternative`, path: page.path },
  ];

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

      <PageHero
        crumbs={crumbs}
        eyebrow={`Meeting Flow vs ${page.name}`}
        headline={page.headline}
        accent={page.accent}
        intro={page.intro}
        primaryLabel="Try Meeting Flow free"
      />

      <SeamSection id="comparison">
        <Heading
          heading={{
            badge: "Side by side",
            title: "Meeting Flow vs",
            accent: `${page.name}.`,
            description: `Checked ${COMPARE_REVIEWED_LABEL}.`,
          }}
        />

        <div
          className={cn(
            CARD,
            "mt-10 lg:mt-14",
          )}
        >
          {/* Stacked rows on phones, a real table from `sm` up. */}
          <table className="block w-full border-collapse text-left text-[14px] sm:table">
            <caption className="sr-only">
              Feature and pricing comparison between Meeting Flow and {page.name}
            </caption>
            <thead className="hidden sm:table-header-group">
              <tr className="border-b border-white/[0.08] font-mono text-[11.5px] uppercase tracking-[0.14em] text-ink-tertiary">
                <th scope="col" className="w-[26%] px-6 py-4 font-semibold">
                  Feature
                </th>
                <th scope="col" className="w-[37%] bg-brand-500/[0.05] px-6 py-4 font-semibold text-brand-300">
                  Meeting Flow
                </th>
                <th scope="col" className="w-[37%] px-6 py-4 font-semibold">
                  {page.name}
                </th>
              </tr>
            </thead>
            <tbody className="block divide-y divide-white/[0.06] sm:table-row-group">
              {page.rows.map((row) => (
                <tr key={row.feature} className="block px-5 py-4 sm:table-row sm:p-0">
                  <th scope="row" className="block pb-2 font-display text-[15px] font-bold text-white sm:table-cell sm:px-6 sm:py-4 sm:text-[14px] sm:font-semibold">
                    {row.feature}
                  </th>
                  <td className="block pb-1.5 font-medium text-white before:mb-0.5 before:block before:font-mono before:text-[10.5px] before:font-semibold before:uppercase before:tracking-[0.14em] before:text-brand-300 before:content-['Meeting_Flow'] sm:table-cell sm:bg-brand-500/[0.05] sm:px-6 sm:py-4 sm:before:hidden">
                    {row.us}
                  </td>
                  <td
                    className="block pt-1.5 text-ink-secondary before:mb-0.5 before:block before:font-mono before:text-[10.5px] before:font-semibold before:uppercase before:tracking-[0.14em] before:text-ink-tertiary before:content-[attr(data-label)] sm:table-cell sm:px-6 sm:py-4 sm:before:hidden"
                    data-label={page.name}
                  >
                    {row.them}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>

        <p className="mt-4 text-center text-[12.5px] leading-relaxed text-ink-tertiary">
          Source:{" "}
          <a
            href={page.sourceUrl}
            target="_blank"
            rel="noopener noreferrer nofollow"
            className="text-brand-300 underline decoration-brand-400/40 underline-offset-4 hover:decoration-brand-300"
          >
            {page.sourceLabel}
          </a>
          . Prices change; “Not stated” means we found nothing on their public pages.
        </p>
      </SeamSection>

      <SeamSection glow="left">
        <Heading
          heading={{
            badge: "Decide",
            title: "Which one is",
            accent: "right for you?",
            description: "Pick the one that fits how you work.",
          }}
        />
        <div className="mt-10 grid gap-4 md:grid-cols-2 lg:mt-14">
          <ChoiceCard title={`Choose ${page.name} if`} items={page.chooseThem} />
          <ChoiceCard title="Choose Meeting Flow if" items={page.chooseUs} featured />
        </div>
      </SeamSection>

      <FaqSection faqs={page.faqs} />

      <PillLinks
        label="More comparisons"
        links={others.slice(0, 4).map((other) => ({
          label: `${other.name} alternative`,
          path: other.path,
        }))}
      />

      <CTASection
        badge="Try it first"
        title={<>Judge it on your own call.</>}
        description="Start on the free plan and run a real session before you decide."
      />
    </>
  );
}
