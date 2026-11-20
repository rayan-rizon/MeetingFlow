import { withSentryConfig } from "@sentry/nextjs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { initOpenNextCloudflareForDev } from "@opennextjs/cloudflare";
import { contentSecurityPolicy } from "./csp.mjs";

if (process.env.NODE_ENV === "development") {
  await initOpenNextCloudflareForDev();
}

const webRoot = path.dirname(fileURLToPath(import.meta.url));

/** @type {import('next').NextConfig} */
const nextConfig = {
  devIndicators: false,
  outputFileTracingRoot: webRoot,
  transpilePackages: ["lucide-react", "framer-motion"],

  // No remote image sources are used anywhere in the app — every image is
  // either a local asset (logo, icon) or an inline SVG.
  images: {
    formats: ["image/webp", "image/avif"],
    deviceSizes: [640, 750, 828, 1080, 1200, 1920, 2048, 3840],
    imageSizes: [16, 32, 48, 64, 96, 128, 256, 384],
  },

  // Experimental features for performance
  experimental: {
    // Optimize package imports for better tree-shaking
    optimizePackageImports: ["lucide-react", "framer-motion"],
  },

  // Enable compression
  compress: true,

  // Power by header removal for security
  poweredByHeader: false,

  async redirects() {
    return [
      {
        source: "/opengraph-image",
        destination: "/og/meeting-flow-next-call.jpg",
        permanent: true,
      },
      // The Natively comparison was replaced by Parakeet AI; keep its old URL alive.
      {
        source: "/compare/natively-alternative",
        destination: "/compare",
        permanent: true,
      },
      // LockedIn AI was replaced by Interview Coder.
      {
        source: "/compare/lockedin-ai-alternative",
        destination: "/compare/interview-coder-alternative",
        permanent: true,
      },
    ];
  },

  // HTTP security headers
  async headers() {
    // Belt-and-braces on top of robots.txt and the per-page robots meta. A
    // header cannot be missed by a crawler that ignores robots.txt, and it
    // covers non-HTML responses (sitemap.xml, the manifest) that carry no meta
    // tag at all. Production is indexable by default; previews remain closed.
    const isVercelPreview =
      Boolean(process.env.VERCEL_ENV) && process.env.VERCEL_ENV !== "production";
    const seoIndexable =
      process.env.NEXT_PUBLIC_SEO_INDEXABLE !== "false" &&
      process.env.NODE_ENV === "production" &&
      !isVercelPreview;
    const indexingHeaders =
      seoIndexable
        ? []
        : [{ key: "X-Robots-Tag", value: "noindex, nofollow" }];

    return [
      {
        source: "/media/:path*",
        headers: [{ key: "Cache-Control", value: "public, max-age=31536000, immutable" }],
      },
      {
        source: "/(.*)",
        headers: [
          ...indexingHeaders,
          {
            key: "Content-Security-Policy",
            value: contentSecurityPolicy({
              supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL,
              sentryDsn: process.env.NEXT_PUBLIC_SENTRY_DSN,
              development: process.env.NODE_ENV === "development",
            }),
          },
          { key: "X-Frame-Options", value: "DENY" },
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          {
            key: "Permissions-Policy",
            value: "camera=(), microphone=(), geolocation=()",
          },
          {
            key: "Strict-Transport-Security",
            value: "max-age=63072000; includeSubDomains; preload",
          },
        ],
      },
    ];
  },
};

export default withSentryConfig(nextConfig, {
  silent: true,
  org: process.env.SENTRY_ORG,
  project: process.env.SENTRY_PROJECT,
  widenClientFileUpload: true,
  webpack: {
    treeshake: { removeDebugLogging: true },
  },
});
