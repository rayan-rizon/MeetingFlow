import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";

export default function robots(): MetadataRoute.Robots {
  return {
    rules: [
      {
        userAgent: "*",
        allow: "/",
        // Everything behind auth, plus the admin panel and API surface.
        disallow: [
          "/dashboard",
          "/admin",
          "/api",
          "/auth",
          "/sign-in",
          "/reset-password",
        ],
      },
    ],
    sitemap: `${appConfig.siteUrl}/sitemap.xml`,
  };
}
