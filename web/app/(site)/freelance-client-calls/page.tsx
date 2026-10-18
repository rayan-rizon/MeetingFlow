import type { Metadata } from "next";
import { LandingPage } from "@/components/seo/landing-page";
import { keywordsForLanding, pageMetadata } from "@/lib/seo";
import { clientCallsPage } from "@/lib/seo-pages";
import { getPageContext } from "@/lib/seo-context";

export async function generateMetadata(): Promise<Metadata> {
  const page = clientCallsPage(await getPageContext());
  return pageMetadata({
    title: page.metaTitle,
    description: page.metaDescription,
    path: page.path,
    keywords: keywordsForLanding(page),
  });
}

export default async function Page() {
  return <LandingPage page={clientCallsPage(await getPageContext())} />;
}
