import { withSentryConfig } from "@sentry/nextjs";
import path from "node:path";
import { fileURLToPath } from "node:url";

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
        source: "/(.*)",
        headers: [
          ...indexingHeaders,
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

export default withSentryConfig(
  nextConfig,
  {
    // For all available options, see:
    // https://github.com/getsentry/sentry-javascript/blob/master/packages/nextjs/src/config/types.ts

    // Suppresses source map uploading logs during bundling
    silent: true,
    org: process.env.SENTRY_ORG,
    project: process.env.SENTRY_PROJECT,
  },
  {
    // For all available options, see:
    // https://docs.sentry.io/platforms/javascript/guides/nextjs/manual-setup/

    // Upload a larger set of source maps directly to Sentry.
    widenClientFileUpload: true,

    // Transpiles SDK messages to set them to a lower level of standard JS.
    transpileClientSDK: true,

    // Routes browser requests to Sentry through a Next.js rewrite to circumvent ad-blockers.
    tunnelRoute: "/monitoring",

    // Hides source maps from generated client bundles
    hideSourceMaps: true,

    // Automatically tree-shake Sentry logger statements to reduce bundle size
    disableLogger: true,

    // Enables automatic instrumentation of Vercel Cron Monitors.
    // See the following for more information:
    // https://docs.sentry.io/product/crons/
    // https://vercel.com/docs/cron-jobs
    automaticVercelMonitors: true,
  },
);
