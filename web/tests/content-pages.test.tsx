import assert from "node:assert/strict";
import { test } from "node:test";
import { readFileSync, writeFileSync } from "node:fs";
import { renderToStaticMarkup } from "react-dom/server";
import ComparePage from "../app/(site)/compare/page";
import HelpFixPage, { generateMetadata, generateStaticParams } from "../app/(site)/help/[slug]/page";
import { comparePages, COMPARE_SLUGS, meetingFlowFacts, tally } from "../lib/compare-pages";
import { allHelpEntries, HELP_SLUGS } from "../lib/help";
import { contentContext } from "./support/content-context";
import type { PageContext } from "../lib/seo-pages";

const contexts: PageContext[] = [
  contentContext,
  { ...contentContext, startingPrice: "$21.37", platforms: "macOS and Windows", platformsShort: "macOS and Windows", plans: [
    { id: "free", name: "Free", cents: 0, dollars: "$0", credits: 500 },
    { id: "starter", name: "Starter", cents: 2137, dollars: "$21.37", credits: 4321 },
  ] },
  { ...contentContext, plans: [contentContext.plans[0]] },
];

test("comparison catalogue retains routes, live prices, citations and complete feature tallies", () => {
  for (const ctx of contexts) {
    const pages = comparePages(ctx);
    assert.deepEqual(pages.map(page => page.slug), [...COMPARE_SLUGS]);
    for (const page of pages) {
      assert.equal(page.path, `/compare/${page.slug}`);
      assert.ok(JSON.stringify(page).includes(ctx.startingPrice));
      assert.ok(page.sources.every(source => new URL(source.url).protocol === "https:"));
      const rows = page.groups.flatMap(group => group.rows);
      const counts = tally(page.groups);
      assert.equal(counts.total, rows.length);
      assert.equal(counts.us + counts.them + counts.level, rows.length);
    }
  }
  assert.equal(meetingFlowFacts(contexts[1]).fromMonthly, 21.37);
  assert.equal(meetingFlowFacts(contexts[2]).fromMonthly, null);
});

test("comparison hub renders every detail route and authoritative plan price", async () => {
  const html = renderToStaticMarkup(await ComparePage());
  for (const slug of COMPARE_SLUGS) assert.ok(html.includes(`/compare/${slug}`), slug);
  assert.ok(html.includes("$14.99"));
  assert.ok(html.includes('id="method"'));
  assert.ok(html.includes('id="matrix"'));
  assert.ok(html.includes('application/ld+json'));
});

test("every help fix renders its steps, related links and metadata; unknown routes stay 404", async () => {
  assert.deepEqual(generateStaticParams(), HELP_SLUGS.map(slug => ({ slug })));
  for (const entry of allHelpEntries()) {
    const params = Promise.resolve({ slug: entry.slug });
    const html = renderToStaticMarkup(await HelpFixPage({ params }));
    const metadata = await generateMetadata({ params });
    assert.ok(html.includes('id="fix"'), entry.slug);
    const fix = html.match(/<section aria-labelledby="fix"[\s\S]*?<\/section>/)?.[0] ?? "";
    assert.equal((fix.match(/<li\b/g) ?? []).length, entry.steps.length);
    assert.ok(html.includes('href="/contact"'));
    assert.ok(html.includes(`/help#${entry.topic.id}`));
    assert.ok(JSON.stringify(metadata).includes(entry.symptom));
  }
  await assert.rejects(HelpFixPage({ params: Promise.resolve({ slug: "unknown-fix" }) }), /NEXT_NOT_FOUND/);
  assert.deepEqual(await generateMetadata({ params: Promise.resolve({ slug: "unknown-fix" }) }), {});
});

test("optional full-content equivalence capture covers catalogue, rendered pages and metadata", async () => {
  const capture = process.env.MF_CONTENT_CAPTURE;
  const compare = process.env.MF_CONTENT_COMPARE;
  if (!capture && !compare) return;
  const value = {
    catalogue: contexts.map(ctx => comparePages(ctx)),
    hub: renderToStaticMarkup(await ComparePage()),
    fixes: await Promise.all(allHelpEntries().map(async entry => {
      const params = Promise.resolve({ slug: entry.slug });
      return { html: renderToStaticMarkup(await HelpFixPage({ params })), metadata: await generateMetadata({ params }) };
    })),
  };
  if (capture) writeFileSync(capture, JSON.stringify(value));
  if (compare) assert.deepEqual(value, JSON.parse(readFileSync(compare, "utf8")));
});
