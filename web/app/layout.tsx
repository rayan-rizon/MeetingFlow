import type { Metadata, Viewport } from "next";
import { MotionProvider } from "@/components/ui/motion-provider";
import { SmoothScrollProvider } from "@/components/providers/smooth-scroll-provider";
import { ThemeProvider } from "@/components/theme-provider";
import "@/app/globals.css";
import { fontClassNames } from "@/lib/fonts";
import { appConfig } from "@/lib/config";
import {
  HOME_SEO,
  OG_IMAGE,
  keywordsFor,
  organizationJsonLd,
  robotsMeta,
  websiteJsonLd,
} from "@/lib/seo";

export const metadata: Metadata = {
  title: {
    default: HOME_SEO.title,
    template: "%s | Meeting Flow",
  },
  description: HOME_SEO.description,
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
  // Meta Business domain verification for meetingflowapp.com (Business Settings
  // > Brand safety > Domains). Public by design; Meta reads it from the page <head>.
  verification: {
    other: { "facebook-domain-verification": "jmslglo26q3s562m1dy4twtmpu6jzf" },
  },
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
    title: HOME_SEO.title,
    description: HOME_SEO.description,
    // Deliberately no `url` here. Anything set at the root is inherited by
    // every route that does not override it, so a hardcoded "/" made each page
    // announce itself to social crawlers as the homepage. Pages set their own
    // via pageMetadata(), which derives og:url and canonical from one path.
    siteName: appConfig.name,
    type: "website",
    locale: "en_US",
    images: [OG_IMAGE],
  },
  twitter: {
    card: "summary_large_image",
    title: HOME_SEO.title,
    description: HOME_SEO.description,
    images: [OG_IMAGE],
  },
};

export const viewport: Viewport = {
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#fff7ed" },
    { media: "(prefers-color-scheme: dark)", color: "#000000" },
  ],
  colorScheme: "light dark",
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
      <head>
        <script
          dangerouslySetInnerHTML={{
            __html: `
              (function() {
                try {
                  var stored = localStorage.getItem('meeting-flow-theme');
                  var isDark = false;
                  if (stored === 'dark') {
                    isDark = true;
                  } else if (stored === 'light') {
                    isDark = false;
                  } else {
                    // Default to system theme
                    isDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
                  }
                  var theme = isDark ? 'dark' : 'light';
                  document.documentElement.setAttribute('data-theme', theme);
                  if (theme === 'light') {
                    document.documentElement.classList.add('light');
                    document.documentElement.classList.remove('dark');
                  } else {
                    document.documentElement.classList.add('dark');
                    document.documentElement.classList.remove('light');
                  }
                } catch(e) {}
              })();
            `,
          }}
        />
      </head>
      <body className="min-h-screen overflow-x-clip bg-surface-base font-sans text-ink antialiased">
        <a
          href="#main"
          className="sr-only focus:not-sr-only focus:fixed focus:left-4 focus:top-4 focus:z-100 focus:rounded-lg focus:bg-brand-400 focus:px-4 focus:py-2 focus:text-sm focus:font-bold focus:text-brand-fg"
        >
          Skip to content
        </a>
        <ThemeProvider>
          <MotionProvider>
            <SmoothScrollProvider>{children}</SmoothScrollProvider>
          </MotionProvider>
        </ThemeProvider>
        {/* One brand entity for the whole site; page-level schema references
            these by @id rather than redeclaring the publisher per route. */}
        {[organizationJsonLd(), websiteJsonLd()].map((graph) => (
          <script
            key={graph["@id"]}
            type="application/ld+json"
            suppressHydrationWarning
            dangerouslySetInnerHTML={{ __html: JSON.stringify(graph).replace(/</g, "\\u003c") }}
          />
        ))}
      </body>
    </html>
  );
}
