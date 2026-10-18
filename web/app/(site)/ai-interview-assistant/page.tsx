import type { Metadata } from "next";
import { LandingPage } from "@/components/seo/landing-page";
import { keywordsForLanding, pageMetadata } from "@/lib/seo";
import { interviewAssistantPage } from "@/lib/seo-pages";
import { getPageContext } from "@/lib/seo-context";

export async function generateMetadata(): Promise<Metadata> {
  const page = interviewAssistantPage(await getPageContext());
  return pageMetadata({
    title: page.metaTitle,
    description: page.metaDescription,
    path: page.path,
    keywords: keywordsForLanding(page),
  });
}

export default async function Page() {
  return <LandingPage page={interviewAssistantPage(await getPageContext())} />;
}
