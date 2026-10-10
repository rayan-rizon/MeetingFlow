import type { Metadata } from "next";
import { appConfig, absoluteUrl } from "@/lib/config";

/**
 * Search indexing is ON for production unless it is explicitly disabled.
 *
 * Canonicals, structured data, keyword targeting, and OG images are built for
 * the public production site. Preview and development builds stay closed so
 * they cannot compete with the canonical production domain. Set
 * NEXT_PUBLIC_SEO_INDEXABLE=false to close a production build deliberately
 * during maintenance or before launch.
 *
 * Static access (`process.env.NEXT_PUBLIC_X`) is required — Next inlines these
 * at build time, so they cannot be read through a dynamic key.
 */
const isVercelPreview =
  Boolean(process.env.VERCEL_ENV) && process.env.VERCEL_ENV !== "production";
export const seoIndexable =
  process.env.NEXT_PUBLIC_SEO_INDEXABLE !== "false" &&
  process.env.NODE_ENV === "production" &&
  !isVercelPreview;

/**
 * `noindex, nofollow` while closed. `nofollow` matters as much as `noindex`
 * here: it stops crawlers walking the public pages into the app shell and
 * discovering URLs we would rather they never queue in the first place.
 */
export const robotsMeta: Metadata["robots"] = seoIndexable
  ? {
      index: true,
      follow: true,
      googleBot: {
        index: true,
        follow: true,
        "max-image-preview": "large",
        "max-snippet": -1,
        "max-video-preview": -1,
      },
    }
  : {
      index: false,
      follow: false,
      nocache: true,
      googleBot: { index: false, follow: false },
    };

/**
 * Capability-led keyword map. Semrush US research, 2026-10-10.
 * Measured figures and intent decisions are recorded in docs/SEO-AUDIT.md.
 * Missing metrics mean unmeasured, never an easy/zero-competition keyword.
 * Live answers and document/screen context lead the positioning; bot-free
 * operation is a supporting implementation detail, not the primary benefit.
 */
export const HOME_SEO = {
  title: "Personal AI Assistant for Live Calls | Meeting Flow",
  description:
    "Get live AI answers for job interviews and freelance client calls, grounded in your documents and screen. Includes live transcription and post-call reports.",
} as const;

export type KeywordTarget = {
  /** The single phrase this page is written to win. */
  primary: string;
  /** US monthly search volume. */
  volume?: number;
  /** Semrush keyword difficulty, 0-100 (not personalized difficulty). */
  difficulty?: number;
  /** Supporting phrases to work into headings and body copy, not to stuff. */
  secondary: string[];
};

export const KEYWORDS = {
  home: {
    primary: "ai meeting assistant",
    volume: 2400,
    difficulty: 40,
    secondary: [
      "real time ai meeting assistant",
      "ai meeting copilot",
      "context aware ai assistant",
      "live ai answers",
      "live meeting transcription",
      "ai interview copilot",
      "ai interview assistant",
      "ai assistant for freelancers",
      "ai assistant for client calls",
      "personal ai assistant",
      "post meeting reports",
      "screen analysis",
    ],
  },
  pricing: {
    primary: "ai meeting assistant pricing",
    secondary: ["free ai meeting assistant", "ai meeting assistant cost", "meeting flow plans"],
  },
  download: {
    primary: "ai meeting assistant for mac",
    secondary: ["meeting flow download", "mac meeting transcription", "ai meeting assistant desktop app"],
  },
  security: {
    primary: "private ai meeting assistant",
    secondary: ["on device transcription", "local whisper transcription", "meeting audio privacy"],
  },
  help: {
    primary: "meeting flow setup",
    secondary: ["ai meeting assistant setup", "meeting flow microphone permissions", "meeting flow troubleshooting"],
  },
} as const satisfies Record<string, KeywordTarget>;

/** Editorial targeting only. Meta keywords do not help Google rankings. */
export function keywordsFor(page: keyof typeof KEYWORDS): string[] {
  const target = KEYWORDS[page];
  return [target.primary, ...target.secondary];
}

/* ────────────────────────────────────────────────────────────────────────────
   Per-page metadata
   ──────────────────────────────────────────────────────────────────────────── */

/**
 * The generated 1200x630 card from app/opengraph-image.tsx.
 *
 * Next only injects that file automatically into segments that do not declare
 * their own `openGraph` — declaring one replaces the resolved object and the
 * image silently disappears. Naming it explicitly here means a page can set its
 * own OG title without losing its social image, which is exactly how the
 * homepage came to have no card at all.
 */
const OG_IMAGE = {
  url: "/opengraph-image",
  width: 1200,
  height: 630,
  alt: "Meeting Flow — live AI answers, transcription and screen-aware guidance",
};

type PageMetaInput = {
  title: string;
  description: string;
  /** Route path, e.g. "/pricing". Used for both canonical and og:url. */
  path: string;
  keywords?: string[];
  /** Defaults to `title` when the social headline should differ from the tab title. */
  ogTitle?: string;
  ogDescription?: string;
};

/**
 * Builds page metadata with `canonical` and `og:url` derived from one path.
 *
 * These two drifting apart is the failure this exists to prevent: every page
 * previously inherited `og:url: "/"` from the root layout, so every share of
 * /pricing or /download told social crawlers the content lived at the homepage.
 */
export function pageMetadata({
  title,
  description,
  path,
  keywords,
  ogTitle,
  ogDescription,
}: PageMetaInput): Metadata {
  return {
    title,
    description,
    ...(keywords ? { keywords } : {}),
    alternates: { canonical: path },
    openGraph: {
      title: ogTitle ?? title,
      description: ogDescription ?? description,
      url: path,
      siteName: appConfig.name,
      type: "website",
      locale: "en_US",
      images: [OG_IMAGE],
    },
    twitter: {
      card: "summary_large_image",
      title: ogTitle ?? title,
      description: ogDescription ?? description,
      images: [OG_IMAGE.url],
    },
  };
}

/* ────────────────────────────────────────────────────────────────────────────
   Site-wide structured data
   ──────────────────────────────────────────────────────────────────────────── */

/**
 * Organization and WebSite are emitted once, site-wide, and both use a stable
 * `@id`. Page-level schema (SoftwareApplication, FAQPage) can then point at
 * that `@id` instead of re-declaring the publisher on every route, which is
 * what lets Google resolve one brand entity rather than ten unrelated ones.
 */
export const ORGANIZATION_ID = absoluteUrl("/#organization");
export const WEBSITE_ID = absoluteUrl("/#website");

export function organizationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "Organization",
    "@id": ORGANIZATION_ID,
    name: appConfig.name,
    url: appConfig.siteUrl,
    logo: {
      "@type": "ImageObject",
      url: absoluteUrl("/icon.png"),
      width: 735,
      height: 735,
    },
    contactPoint: {
      "@type": "ContactPoint",
      contactType: "customer support",
      email: appConfig.supportEmail,
      url: absoluteUrl("/contact"),
    },
  };
}

export function websiteJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "WebSite",
    "@id": WEBSITE_ID,
    name: appConfig.name,
    url: appConfig.siteUrl,
    publisher: { "@id": ORGANIZATION_ID },
    inLanguage: "en-US",
  };
}
