import type { Metadata } from "next";
import { HelpCenter } from "@/components/help/help-center";
import { JsonLd } from "@/components/seo/json-ld";
import { allHelpEntries, HELP_TOPICS } from "@/lib/help";
import { breadcrumbJsonLd, itemListJsonLd, keywordsFor, pageMetadata, webPageJsonLd, type Crumb } from "@/lib/seo";

const PATH = "/help";
const TITLE = "Help Center: Setup and Troubleshooting";
const DESCRIPTION =
  "Search the Meeting Flow help center: fix microphone permissions, missing transcripts, slow answers, credits and auto top-up, meeting reports, Phone Companion and audio privacy.";

export const metadata: Metadata = pageMetadata({
  title: TITLE,
  description: DESCRIPTION,
  path: PATH,
  keywords: keywordsFor("help"),
});

/**
 * The self-serve half of support. Each fix names the symptom in the words
 * someone would actually search, then gives the steps, and has its own page
 * at /help/<slug> so it can be found, linked and shared on its own.
 */
export default function HelpPage() {
  const crumbs: Crumb[] = [
    { name: "Home", path: "/" },
    { name: "Help center", path: PATH },
  ];
  const topics = HELP_TOPICS.map((topic) => ({
    id: topic.id,
    title: topic.title,
    eyebrow: topic.eyebrow,
    blurb: topic.blurb,
    icon: topic.icon,
    items: topic.items.map(({ slug, symptom, cause, steps, aliases }) => ({
      slug,
      symptom,
      cause,
      steps,
      aliases,
    })),
  }));

  return (
    <>
      <JsonLd
        graphs={[
          webPageJsonLd({
            path: PATH,
            name: TITLE,
            description: DESCRIPTION,
            dateModified: "2026-11-03",
          }),
          breadcrumbJsonLd(crumbs),
          itemListJsonLd(allHelpEntries().map((entry) => ({ name: entry.symptom, path: `/help/${entry.slug}` }))),
        ]}
      />
      <HelpCenter topics={topics} />
    </>
  );
}
