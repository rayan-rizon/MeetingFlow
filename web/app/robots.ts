import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";

export default function robots(): MetadataRoute.Robots {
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
