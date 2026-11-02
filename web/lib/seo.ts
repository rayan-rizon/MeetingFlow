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
    "Real-time AI assistant for job interviews, sales calls and client calls. Live answers grounded in your documents and screen, live transcription and post-call reports.",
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
      "job interview ai assistant real time",
      "sales call ai assistant",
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
 * Optimized static social preview, shared by root and per-page metadata.
 * Pages declare their own openGraph object, so each must include the image.
 */
export const OG_IMAGE = {
  url: "/og/meeting-flow-next-call.jpg",
  width: 1200,
  height: 630,
  type: "image/jpeg",
  alt: "Meeting Flow — Your next call. A clearer answer. Live AI answers alongside a video call.",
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

/** How people type the brand into a search box; lets Google tie them to one entity. */
const BRAND_ALTERNATE_NAMES = ["MeetingFlow", "Meeting Flow App"];

export function organizationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "Organization",
    "@id": ORGANIZATION_ID,
    name: appConfig.name,
    alternateName: BRAND_ALTERNATE_NAMES,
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
    alternateName: BRAND_ALTERNATE_NAMES,
    url: appConfig.siteUrl,
    publisher: { "@id": ORGANIZATION_ID },
    inLanguage: "en-US",
  };
}

/* ────────────────────────────────────────────────────────────────────────────
   Page-level structured data
   ──────────────────────────────────────────────────────────────────────────── */

/**
 * The product entity. The homepage declares the full SoftwareApplication
 * (features, offers) under this `@id`; every other page points at it instead
 * of repeating the offer list, so there is one product record to keep correct.
 */
export const PRODUCT_ID = absoluteUrl("/#software");

export type Crumb = { name: string; path: string };

export function breadcrumbJsonLd(crumbs: Crumb[]) {
  return {
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    itemListElement: crumbs.map((crumb, index) => ({
      "@type": "ListItem",
      position: index + 1,
      name: crumb.name,
      item: absoluteUrl(crumb.path),
    })),
  };
}

export function faqJsonLd(items: readonly { q: string; a: string }[]) {
  return {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    isPartOf: { "@id": WEBSITE_ID },
    mainEntity: items.map((item) => ({
      "@type": "Question",
      name: item.q,
      acceptedAnswer: { "@type": "Answer", text: item.a },
    })),
  };
}

/**
 * A marketing page that is *about* the product. `dateModified` is the date the
 * copy was last reviewed, not the build date, so it only moves when the page
 * content does.
 */
export function webPageJsonLd({
  path,
  name,
  description,
  dateModified,
}: {
  path: string;
  name: string;
  description: string;
  dateModified: string;
}) {
  return {
    "@context": "https://schema.org",
    "@type": "WebPage",
    "@id": absoluteUrl(`${path}#webpage`),
    url: absoluteUrl(path),
    name,
    description,
    inLanguage: "en-US",
    dateModified,
    isPartOf: { "@id": WEBSITE_ID },
    publisher: { "@id": ORGANIZATION_ID },
    about: { "@id": PRODUCT_ID },
  };
}

export function itemListJsonLd(items: readonly { name: string; path: string }[]) {
  return {
    "@context": "https://schema.org",
    "@type": "ItemList",
    itemListElement: items.map((item, index) => ({
      "@type": "ListItem",
      position: index + 1,
      name: item.name,
      url: absoluteUrl(item.path),
    })),
  };
}

/** Editorial targeting for the search-landing pages (meta keywords do not rank). */
export function keywordsForLanding(page: {
  primaryKeyword: string;
  secondaryKeywords: string[];
}): string[] {
  return [page.primaryKeyword, ...page.secondaryKeywords];
}
