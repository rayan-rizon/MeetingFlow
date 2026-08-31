import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";
import { seoIndexable } from "@/lib/seo";

/**
 * While `NEXT_PUBLIC_SEO_INDEXABLE` is unset, this serves a blanket disallow and
 * withholds the sitemap, so nothing is crawled and nothing is discovered.
 *
 * The disallow is a crawl instruction, not an index instruction — a URL linked
 * from elsewhere can still surface as a bare result. The `noindex` header and
 * the per-page robots meta are what actually keep pages out of the index, and
 * the two work together: blocked crawling alone would stop Google from ever
 * reading the `noindex`.
 */
export default function robots(): MetadataRoute.Robots {
  if (!seoIndexable) {
    return { rules: { userAgent: "*", disallow: "/" } };
  }

  return {
    rules: {
      userAgent: "*",
      allow: "/",
      disallow: [
        "/admin/",
        "/api/",
        "/auth/",
        "/dashboard/",
        "/monitoring",
        "/reset-password",
        "/sign-in",
      ],
    },
    sitemap: new URL("/sitemap.xml", appConfig.siteUrl).toString(),
  };
}
