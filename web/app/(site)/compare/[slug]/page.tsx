import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ComparePage } from "@/components/seo/compare-page";
import { pageMetadata } from "@/lib/seo";
import { COMPARE_SLUGS, comparePages } from "@/lib/compare-pages";
import { getPageContext } from "@/lib/seo-context";

type Params = { slug: string };

// Only the listed competitors exist; anything else is a real 404, not a soft one.
export const dynamicParams = false;

export function generateStaticParams(): Params[] {
  return COMPARE_SLUGS.map((slug) => ({ slug }));
}

export async function generateMetadata({
  params,
}: {
  params: Promise<Params>;
}): Promise<Metadata> {
  const { slug } = await params;
  const page = comparePages(await getPageContext()).find((p) => p.slug === slug);
  if (!page) return {};
  return pageMetadata({
    title: page.metaTitle,
    description: page.metaDescription,
    path: page.path,
    keywords: page.secondaryKeywords,
  });
}

export default async function Page({ params }: { params: Promise<Params> }) {
  const { slug } = await params;
  const ctx = await getPageContext();
  const pages = comparePages(ctx);
  const page = pages.find((p) => p.slug === slug);
  if (!page) notFound();
  return <ComparePage page={page} others={pages.filter((p) => p.slug !== slug)} ctx={ctx} />;
}
