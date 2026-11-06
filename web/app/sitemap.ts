import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";
import { COMPARE_SLUGS } from "@/lib/compare-pages";
import { HELP_SLUGS } from "@/lib/help";
import { featureIllustrations } from "@/lib/feature-illustrations";

/** Public routes only — anything behind auth is excluded here and in robots.ts. */
const routes: {
  path: string;
  priority: number;
  changeFrequency: MetadataRoute.Sitemap[number]["changeFrequency"];
}[] = [
  { path: "", priority: 1, changeFrequency: "weekly" },
  { path: "/download", priority: 0.9, changeFrequency: "weekly" },
  { path: "/pricing", priority: 0.9, changeFrequency: "weekly" },
  { path: "/ai-interview-assistant", priority: 0.9, changeFrequency: "monthly" },
  { path: "/interview-copilot", priority: 0.9, changeFrequency: "monthly" },
  { path: "/freelance-client-calls", priority: 0.8, changeFrequency: "monthly" },
  { path: "/compare", priority: 0.8, changeFrequency: "monthly" },
  ...COMPARE_SLUGS.map((slug) => ({
    path: `/compare/${slug}`,
    priority: 0.7,
    changeFrequency: "monthly" as const,
  })),
  { path: "/changelog", priority: 0.6, changeFrequency: "weekly" },
  { path: "/help", priority: 0.7, changeFrequency: "monthly" },
  ...HELP_SLUGS.map((slug) => ({
    path: `/help/${slug}`,
    priority: 0.5,
    changeFrequency: "monthly" as const,
  })),
  { path: "/security", priority: 0.5, changeFrequency: "monthly" },
  { path: "/contact", priority: 0.5, changeFrequency: "monthly" },
  { path: "/privacy", priority: 0.3, changeFrequency: "yearly" },
  { path: "/terms", priority: 0.3, changeFrequency: "yearly" },
  { path: "/refunds", priority: 0.3, changeFrequency: "yearly" },
];

/**
 * Stamped once at module evaluation (build time), not per request.
 *
 * Calling `new Date()` inside the handler would advertise every page as
 * modified at the moment of each crawl. Crawlers that see a `lastmod` which is
 * always "now" but content that never changed learn to distrust the field, and
 * it stops earning recrawls when something genuinely does change.
 */
const buildDate = new Date();

export default function sitemap(): MetadataRoute.Sitemap {
  const lastModified = buildDate;
  return routes.map((route) => ({
    url: new URL(route.path || "/", appConfig.siteUrl).toString(),
    lastModified,
    changeFrequency: route.changeFrequency,
    priority: route.priority,
    ...(route.path === "" && {
      images: Object.values(featureIllustrations).map(({ src }) => new URL(src, appConfig.siteUrl).toString()),
    }),
  }));
}
