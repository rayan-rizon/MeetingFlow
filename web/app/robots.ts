import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      {
        userAgent: "*",
        allow: ["/", "/pricing"],
        disallow: ["/dashboard", "/auth", "/reset-password", "/api"],
      },
    ],
    sitemap: `${appConfig.siteUrl}/sitemap.xml`,
  };
}
