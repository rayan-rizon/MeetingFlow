import type { Metadata, Viewport } from "next";
import { MotionProvider } from "@/components/ui/motion-provider";
import { SmoothScrollProvider } from "@/components/providers/smooth-scroll-provider";
import "@/app/globals.css";
import { fontClassNames } from "@/lib/fonts";
import { appConfig } from "@/lib/config";
import {
  keywordsFor,
  organizationJsonLd,
  robotsMeta,
  websiteJsonLd,
} from "@/lib/seo";

export const metadata: Metadata = {
  title: {
    // Leads with the category term people actually search, then the two
    // qualifiers that separate this product from every other result: it runs
    // without a meeting bot, and it is hidden from screen share.
    default: "AI Meeting Assistant — Real-Time, No Bot, Invisible on Screen Share",
    template: "%s | Meeting Flow",
  },
  description:
    "Meeting Flow is a real-time AI meeting assistant for macOS and Windows. Live transcription and context-aware answers for Zoom, Teams and Google Meet — no meeting bot joins the call, and the overlay stays invisible on screen share. Free plan included.",
  keywords: keywordsFor("home"),
  applicationName: appConfig.name,
  authors: [{ name: appConfig.name, url: appConfig.siteUrl }],
  creator: appConfig.name,
  publisher: appConfig.name,
  category: "productivity",
  metadataBase: new URL(appConfig.siteUrl),
  alternates: {
    canonical: "/",
  },
  robots: robotsMeta,
  icons: {
    icon: [
      { url: "/favicon.ico" },
      { url: "/icon.png", sizes: "512x512", type: "image/png" },
    ],
    shortcut: "/favicon.ico",
    apple: [
      { url: "/apple-touch-icon.png", sizes: "180x180", type: "image/png" },
    ],
  },
  manifest: "/site.webmanifest",
  openGraph: {
    title: "Meeting Flow — Real-Time AI Meeting Assistant, No Bot Required",
    description:
      "Live transcription and AI answers in an overlay nobody else can see. No bot joins your Zoom, Teams or Meet call. Free plan, paid from $9.99/mo.",
    // Deliberately no `url` here. Anything set at the root is inherited by
    // every route that does not override it, so a hardcoded "/" made each page
    // announce itself to social crawlers as the homepage. Pages set their own
    // via pageMetadata(), which derives og:url and canonical from one path.
    siteName: appConfig.name,
    type: "website",
    locale: "en_US",
  },
  twitter: {
    card: "summary_large_image",
    title: "Meeting Flow — Real-Time AI Meeting Assistant, No Bot Required",
    description:
      "Live AI transcription and answer suggestions for every meeting, hidden from screen share on every plan. Free to start.",
  },
};

export const viewport: Viewport = {
  themeColor: "#000000",
  colorScheme: "dark",
};

export default function RootLayout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html
      lang="en"
      className={fontClassNames}
      data-scroll-behavior="smooth"
      suppressHydrationWarning
    >
      <body className="min-h-screen overflow-x-hidden bg-surface-base font-sans text-ink antialiased">
        <a
          href="#main"
          className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-100 focus:rounded-lg focus:bg-brand-400 focus:px-4 focus:py-2 focus:text-sm focus:font-bold focus:text-brand-fg"
        >
          Skip to content
        </a>
        <MotionProvider>
          <SmoothScrollProvider>{children}</SmoothScrollProvider>
        </MotionProvider>
        {/* One brand entity for the whole site; page-level schema references
            these by @id rather than redeclaring the publisher per route. */}
        {[organizationJsonLd(), websiteJsonLd()].map((graph) => (
          <script
            key={graph["@id"]}
            type="application/ld+json"
            suppressHydrationWarning
            dangerouslySetInnerHTML={{ __html: JSON.stringify(graph) }}
          />
        ))}
      </body>
    </html>
  );
}
