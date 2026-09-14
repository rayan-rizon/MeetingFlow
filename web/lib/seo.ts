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

/* ────────────────────────────────────────────────────────────────────────────
   Keyword targeting

   One page owns one primary keyword. Volume/difficulty are US Google figures
   from Ubersuggest research (Sep 12, 2026); they are recorded here so the next
   person to touch a title tag can see what it was aimed at rather than guessing.

   The category head term ("ai meeting assistant", 4.4k/mo, difficulty 17) is
   the homepage target. "Invisible AI meeting assistant" currently has no
   measurable US volume, so invisibility is the click/conversion differentiator
   rather than a replacement for the category phrase.
   ──────────────────────────────────────────────────────────────────────────── */

export type KeywordTarget = {
  /** The single phrase this page is written to win. */
  primary: string;
  /** US monthly search volume. */
  volume?: number;
  /** Ubersuggest SEO difficulty, 0-100. */
  difficulty?: number;
  /** Supporting phrases to work into headings and body copy, not to stuff. */
  secondary: string[];
};

export const KEYWORDS = {
  home: {
    primary: "ai meeting assistant",
    volume: 4400,
    difficulty: 17,
    secondary: [
      "real time ai meeting assistant",
      "ai meeting assistant without bot",
      "invisible ai meeting assistant",
      "undetectable ai meeting assistant",
      "ai meeting assistant for zoom",
      "ai meeting assistant for teams",
      "ai meeting assistant for google meet",
      "ai copilot for meetings",
      "live meeting transcription",
      "bot free ai meeting assistant",
      "privacy first ai meeting assistant",
      "local ai meeting assistant",
      "cluely alternative",
      "ai interview copilot",
      "sales call ai assistant",
    ],
  },
  pricing: {
    primary: "ai meeting assistant pricing",
    secondary: [
      "free ai meeting assistant",
      "cheapest ai meeting assistant",
      "interview copilot free",
      "ai meeting assistant free plan",
      "ai meeting assistant cost",
    ],
  },
  download: {
    primary: "ai meeting assistant app download",
    secondary: [
      "macos meeting assistant",
      "windows meeting assistant",
      "ai meeting assistant desktop app",
      "meeting transcription app mac",
      "offline ai meeting assistant",
    ],
  },
  security: {
    primary: "private ai meeting assistant",
    secondary: [
      "on device meeting transcription",
      "meeting transcription without recording",
      "gdpr meeting transcription",
      "secure ai meeting notes",
      "self hosted ai meeting assistant",
    ],
  },
  help: {
    primary: "ai meeting assistant setup",
    secondary: [
      "meeting assistant not transcribing",
      "screen recording permission macos",
      "meeting assistant microphone permission",
    ],
  },
} as const satisfies Record<string, KeywordTarget>;

/** Meta keywords are ignored by Google, but Bing and several LLM crawlers still read them. */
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
  alt: "Meeting Flow — real-time AI meeting assistant, no bot, invisible on screen share",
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
