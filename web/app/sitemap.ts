import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";

/** Public routes only — anything behind auth is excluded here and in robots.ts. */
const routes: {
  path: string;
  priority: number;
  changeFrequency: MetadataRoute.Sitemap[number]["changeFrequency"];
}[] = [
  { path: "", priority: 1, changeFrequency: "weekly" },
  { path: "/download", priority: 0.9, changeFrequency: "weekly" },
  { path: "/pricing", priority: 0.9, changeFrequency: "weekly" },
  { path: "/changelog", priority: 0.6, changeFrequency: "weekly" },
  { path: "/help", priority: 0.7, changeFrequency: "monthly" },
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
  }));
}
