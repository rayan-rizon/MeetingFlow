import { CTASection } from "@/components/landing-primary/CTASection";
import type { LandingPageContent } from "@/lib/seo-pages";
import { breadcrumbJsonLd, faqJsonLd, webPageJsonLd, type Crumb } from "@/lib/seo";
import { JsonLd } from "./json-ld";
import {
  ChipRow,
  FaqSection,
  FeatureGrid,
  Heading,
  PageHero,
  PillLinks,
  SeamSection,
  StepGrid,
} from "./sections";

/** One template for every search-landing page, so the structure stays uniform. */
export function LandingPage({ page }: { page: LandingPageContent }) {
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: page.breadcrumbName, path: page.path },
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
        eyebrow={page.eyebrow}
        headline={page.headline}
        accent={page.accent}
        intro={page.intro}
        chips={page.chips}
      />

      <SeamSection id="features">
        <Heading heading={page.featuresHeading} />
        <FeatureGrid items={page.features} />
      </SeamSection>

      <SeamSection glow="left">
        <Heading heading={page.stepsHeading} />
        <StepGrid steps={page.steps} />
        <ChipRow label={page.usesLabel} items={page.uses} note={page.responsibleUse} />
      </SeamSection>

      <FaqSection faqs={page.faqs} />

      <PillLinks label="Keep exploring" links={page.related} />

      <CTASection
        badge="Try it on a real call"
        title={<>Try it on your next call.</>}
        description="The free plan covers a couple of full sessions. Judge it on your own call."
      />
    </>
  );
}
