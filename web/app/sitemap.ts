import type { MetadataRoute } from "next";
import { appConfig } from "@/lib/config";

export default function sitemap(): MetadataRoute.Sitemap {
  const updatedAt = new Date();

  return [
    {
      url: appConfig.siteUrl,
      lastModified: updatedAt,
      changeFrequency: "weekly",
      priority: 1,
    },
    {
      url: `${appConfig.siteUrl}/pricing`,
      lastModified: updatedAt,
      changeFrequency: "weekly",
      priority: 0.8,
    },
  ];
}
